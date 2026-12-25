-- The hold moves each misfiled Strava activity in one statement (issue #1638,
-- decisions § 3274).
--
-- private.hold_misfiled_strava_activities (20280520100000, § 3241) copied its
-- batch into private.held_strava_activities and then deleted it from `runs`,
-- two statements with nothing held between them. Under READ COMMITTED a run
-- its owner deleted in that window was already copied, the function's delete
-- skipped it, and private.restore_held_strava_activities would have brought a
-- deleted run back. The copy now reads from the delete's own RETURNING, so a
-- row is held only if this call removed it, `held` counts exactly those rows,
-- and of two calls at once only one can hold a given run. A run someone else
-- removed first stays in that call's `remaining` until the next call counts
-- again.
--
-- Same signature, defaults, dry run, limit and result keys, so the committed
-- dry-run task and the grants are unchanged. Still no row lock ahead of the
-- write: `runs` takes each owner's advisory lock in its triggers, and a
-- SELECT ... FOR UPDATE first would take the row before that lock, the other
-- order from a signed-in save (§ 3197). The triggers of `runs` fire as for
-- the plain DELETE this replaces, at the end of the one statement.
--
-- private.restore_held_strava_activities and
-- private.mark_stored_strava_runs_indoor are unchanged: the restore deletes
-- from the held table only the ids its own insert returned, and the indoor
-- repair is one UPDATE.
--
-- Locks (docs/backend/migration_locks.md): CREATE OR REPLACE FUNCTION takes no
-- table lock. A live call writes at most p_limit runs in its transaction.

create or replace function private.hold_misfiled_strava_activities(
  p_apply boolean default false,
  p_limit integer default 500
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_result jsonb;
  v_user uuid;
  v_held integer;
  v_badges integer := 0;
begin
  create temporary table if not exists pg_temp.misfiled_strava (
    run_id uuid primary key, user_id uuid, kind text, distance_m numeric, attached boolean
  ) on commit drop;
  truncate pg_temp.misfiled_strava;

  insert into pg_temp.misfiled_strava
  select r.id, r.user_id, k.kind, r.distance_m,
         exists (select 1 from run_photos x where x.run_id = r.id)
         or exists (select 1 from run_comments x where x.run_id = r.id)
         or exists (select 1 from run_kudos x where x.run_id = r.id)
         or exists (select 1 from run_reactions x where x.run_id = r.id)
         or exists (select 1 from run_shares x where x.run_id = r.id)
         or exists (select 1 from fundraisers x where x.run_id = r.id)
         or exists (select 1 from event_results x where x.run_id = r.id)
         or exists (select 1 from private.withheld_run_hr x where x.run_id = r.id)
         or exists (
           select 1 from plan_workouts x
            where x.completed_run_id = r.id
              and not exists (select 1 from private.plan_workout_auto_links a where a.workout_id = x.id)
         )
    from runs r
    cross join lateral (select private.strava_sport_kind(r.metadata ->> 'strava_activity_type') as kind) k
   where r.source = 'strava'
     and r.metadata ->> 'imported_from' = 'strava'
     and r.activity_type in ('run', 'walk', 'hike')
     and k.kind not in ('run', 'walk', 'hike');

  select jsonb_build_object(
    'dry_run', not p_apply,
    'activities', count(*) filter (where not attached),
    'runners', count(distinct user_id) filter (where not attached),
    'km', coalesce(round(sum(distance_m) filter (where not attached) / 1000), 0),
    'by_kind', (
      select coalesce(jsonb_object_agg(b.kind, b.n), '{}'::jsonb)
        from (select kind, count(*) as n from pg_temp.misfiled_strava where not attached group by kind) b
    ),
    'left_with_something_attached', count(*) filter (where attached),
    'left_with_an_unknown_sport', (
      select count(*) from runs r
       where r.source = 'strava'
         and r.metadata ->> 'imported_from' = 'strava'
         and r.metadata ? 'strava_activity_type'
         and private.strava_sport_kind(r.metadata ->> 'strava_activity_type') is null
    )
  ) into v_result
  from pg_temp.misfiled_strava;

  if not p_apply then
    return v_result;
  end if;

  -- Whole runners first, so a runner's bests and badges settle in as few
  -- calls as the limit allows.
  delete from pg_temp.misfiled_strava m
   where m.attached
      or m.run_id not in (
        select b.run_id
          from (
            select s.run_id
              from pg_temp.misfiled_strava s
             where not s.attached
             order by s.user_id, s.run_id
             limit greatest(coalesce(p_limit, 0), 0)
          ) b
      );

  -- One statement: what is held is what this delete removed. The delete reads
  -- the row again, so one that stopped being misfiled since the pick stays.
  with moved as (
    delete from runs r
     using pg_temp.misfiled_strava m
     where r.id = m.run_id
       and r.source = 'strava'
       and r.metadata ->> 'imported_from' = 'strava'
       and r.activity_type in ('run', 'walk', 'hike')
       and private.strava_sport_kind(r.metadata ->> 'strava_activity_type') not in ('run', 'walk', 'hike')
    returning r.id, r.user_id, m.kind, to_jsonb(r) as run
  )
  insert into private.held_strava_activities (run_id, user_id, kind, run, gear_ids)
  select d.id, d.user_id, d.kind, d.run,
         coalesce((select array_agg(g.gear_id) from run_gear g where g.run_id = d.id), '{}')
    from moved d;
  get diagnostics v_held = row_count;

  for v_user in
    select distinct user_id from pg_temp.misfiled_strava order by user_id
  loop
    v_badges := v_badges + revoke_unmet_distance_achievements(v_user);
  end loop;

  return v_result || jsonb_build_object(
    'held', v_held,
    'remaining', (v_result ->> 'activities')::integer - v_held,
    'distance_badges_taken_back', v_badges
  );
end;
$$;
revoke execute on function private.hold_misfiled_strava_activities(boolean, integer) from public, anon, authenticated;
