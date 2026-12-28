-- The repair for misfiled Strava activities leaves a run the link imported alone
-- (decisions § 3532).
--
-- An activity that becomes a ride on Strava now becomes one here, and its
-- metadata.strava_activity_type says so. A runner who then sets the run back to
-- Run has chosen that type, but the repair read it as a ride the old archive
-- import had saved as a run, and would have moved it out of their history. The
-- link has never imported a ride, so no run the server wrote is misfiled.
--
-- The body is the one from 20280528100000 with that line in both reads.
--
-- Locks (docs/backend/migration_locks.md): function DDL only.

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
     and r.metadata ->> 'import_provenance_by' is distinct from 'server'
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
       and r.metadata ->> 'import_provenance_by' is distinct from 'server'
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
