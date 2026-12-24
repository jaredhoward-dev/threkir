-- Make the two stored-row Strava repairs safe to run on a large table (issue
-- #1638, decisions § 3241). Neither has run live; both still count by default.
--
-- 1. private.hold_misfiled_strava_activities (20280217150000, § 3018) moved
--    every misfiled row in one statement, and each row it deletes recomputes
--    bests, plan matches, route counts and segment times by trigger. It now
--    moves at most p_limit rows a call, whole runners first, and its result
--    carries `held` and `remaining`, so the operator calls it again while
--    `remaining` is above zero, as with the indoor repair. A new argument is a
--    new signature, so the one-argument function is dropped, not replaced:
--    left beside the new one, a call with no arguments would match both.
--    Nothing else calls it; the committed dry-run task calls it with no
--    arguments and reads the same counts as before.
--
-- 2. private.mark_stored_strava_runs_indoor (20280421100000, § 3197) left a
--    marked run its `metadata.distance_map_matched_m`. The road-distance job
--    writes that figure only for a run that is not indoor and clears it only
--    when it matches the run again, which marking a run does not ask for, so
--    the run page went on showing a road distance for a treadmill run. The
--    repair now drops the figure and its track version in the same update,
--    and also from a stored Strava run already marked indoor that still
--    carries one (`indoor_with_road_distance` in the count), whoever marked
--    it. `remaining` covers both.
--
-- The write of either repair takes no row lock ahead of itself: `runs` takes
-- each owner's advisory lock in a trigger, and a row locked first would meet
-- that lock in the other order from a signed-in save (§ 3197). The indoor
-- update now re-reads `indoor` on the row it writes, so an answer saved
-- between the pick and the write is kept.
--
-- Locks (docs/backend/migration_locks.md): functions only. DROP FUNCTION and
-- CREATE FUNCTION take no table lock. A live call writes at most p_limit runs
-- in its transaction.

drop function private.hold_misfiled_strava_activities(boolean);

create function private.hold_misfiled_strava_activities(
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

  insert into private.held_strava_activities (run_id, user_id, kind, run, gear_ids)
  select r.id, r.user_id, m.kind, to_jsonb(r),
         coalesce((select array_agg(g.gear_id) from run_gear g where g.run_id = r.id), '{}')
    from pg_temp.misfiled_strava m
    join runs r on r.id = m.run_id;

  delete from runs r
   using pg_temp.misfiled_strava m
   where r.id = m.run_id;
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

create or replace function private.mark_stored_strava_runs_indoor(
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
  v_marked integer;
  v_cleared integer;
  v_written integer;
begin
  select jsonb_build_object(
    'dry_run', not p_apply,
    'runs', count(*) filter (where e.evidence is not null and not e.answered),
    'runners', count(distinct r.user_id) filter (where e.evidence is not null and not e.answered),
    'by_evidence', jsonb_build_object(
      'virtual_run', count(*) filter (where e.evidence = 'virtual_run' and not e.answered),
      'trainer', count(*) filter (where e.evidence = 'trainer' and not e.answered)
    ),
    'left_with_another_answer', count(*) filter (
      where e.evidence is not null and e.answered and e.meta -> 'indoor' is distinct from 'true'::jsonb
    ),
    'left_with_nothing_recorded', count(*) filter (
      where not e.answered
        and not e.meta ? 'strava_activity_type'
        and not e.meta ? 'import_provenance'
    ),
    'indoor_with_road_distance', count(*) filter (
      where e.meta -> 'indoor' = 'true'::jsonb and e.road
    )
  ) into v_result
  from runs r
  cross join lateral (
    select m.meta,
           m.meta ? 'indoor' as answered,
           m.meta ?| array['distance_map_matched_m', 'distance_map_matched_track_version'] as road,
           case
             when private.strava_virtual_run(m.meta ->> 'strava_activity_type') then 'virtual_run'
             when m.meta ->> 'import_provenance' = 'trainer' then 'trainer'
           end as evidence
      from (select coalesce(r.metadata, '{}'::jsonb) as meta) m
  ) e
  where r.source = 'strava';

  if not p_apply then
    return v_result;
  end if;

  with picked as (
    select r.id,
           not r.metadata ? 'indoor' as to_mark,
           r.metadata ?| array['distance_map_matched_m', 'distance_map_matched_track_version'] as road
      from runs r
     where r.source = 'strava'
       and (
         (
           not r.metadata ? 'indoor'
           and (
             private.strava_virtual_run(r.metadata ->> 'strava_activity_type')
             or r.metadata ->> 'import_provenance' = 'trainer'
           )
         )
         or (
           r.metadata -> 'indoor' = 'true'::jsonb
           and r.metadata ?| array['distance_map_matched_m', 'distance_map_matched_track_version']
         )
       )
     order by r.id
     limit greatest(coalesce(p_limit, 0), 0)
  ), written as (
    update runs r
       set metadata = (r.metadata - 'distance_map_matched_m' - 'distance_map_matched_track_version')
                      || '{"indoor": true}'::jsonb
      from picked p
     where r.id = p.id
       and (not r.metadata ? 'indoor' or r.metadata -> 'indoor' = 'true'::jsonb)
    returning p.to_mark, p.road
  )
  select count(*) filter (where to_mark), count(*) filter (where road), count(*)
    into v_marked, v_cleared, v_written
    from written;

  return v_result || jsonb_build_object(
    'marked', v_marked,
    'road_distances_cleared', v_cleared,
    'remaining',
      (v_result ->> 'runs')::integer + (v_result ->> 'indoor_with_road_distance')::integer - v_written
  );
end;
$$;
revoke execute on function private.mark_stored_strava_runs_indoor(boolean, integer) from public, anon, authenticated;
