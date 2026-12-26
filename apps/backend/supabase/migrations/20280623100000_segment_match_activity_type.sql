-- A scoring pass says which activity type it scored under (decisions § 3381).
--
-- `segment-match` reads runs.activity_type for its physics check, then writes
-- through record_segment_match in a later transaction. The owner can change
-- the type in between, which queues a second job (20280108081455), so:
--
--   * a pass that read the old type wrote its efforts and their
--     server_matched_at after the save, and run detail, which watches those
--     stamps, took it for the re-score;
--   * with two workers the queued job could finish first, and the older pass
--     then put the efforts of the old type's rule back for good.
--
-- 1. record_segment_match takes p_activity_type and refuses ('stale', which
--    the function answers with a retry) when the run's type, read under its
--    FOR SHARE lock, is another one. Null means the pass timed nothing and so
--    read no type, or a caller older than this parameter; neither is refused.
--    Otherwise 20280225100000's body.
-- 2. run_track_extents.scored_activity_type keeps it.
-- 3. run_park_courses_scored is false while the recorded type is not the
--    run's, which covers a pass that committed just before the save. Null, a
--    row scored before this column included, is answered as before.
--
-- Locks: ADD COLUMN of a nullable column with no default is catalogue-only,
-- under a brief ACCESS EXCLUSIVE on run_track_extents. The function is dropped
-- and created because its argument list grows; both are in this transaction,
-- so no caller sees it missing, and a call with the old eight names still
-- resolves through the default.
set search_path = public, extensions;

alter table public.run_track_extents
  add column scored_activity_type text;

comment on column public.run_track_extents.scored_activity_type is
  'runs.activity_type as the pass that wrote scored_at read it for the physics check. Null when that pass timed '
  'nothing, or ran before 20280623100000. Read through run_park_courses_scored.';

drop function public.record_segment_match(
  uuid, text, double precision, double precision, double precision, double precision, uuid[], jsonb);

create function public.record_segment_match(
  p_run_id uuid,
  p_track_version text,
  p_min_lat double precision,
  p_min_lng double precision,
  p_max_lat double precision,
  p_max_lng double precision,
  p_candidates uuid[],
  p_efforts jsonb,
  p_activity_type text default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
  v_activity_type text;
  v_effort_id uuid;
begin
  if p_efforts is null or jsonb_typeof(p_efforts) <> 'array' then
    raise exception 'record_segment_match: p_efforts must be an array' using errcode = '22023';
  end if;

  select r.user_id, r.track_url, r.activity_type into v_user_id, v_track_url, v_activity_type
    from public.runs r
   where r.id = p_run_id
   for share;
  if not found then
    return 'missing';
  end if;

  if v_track_url is null
     or p_track_version is null
     or public.runs_track_object_version(v_track_url) is distinct from p_track_version then
    return 'stale';
  end if;

  -- The physics check read another type than the run has now.
  if p_activity_type is not null and p_activity_type <> v_activity_type then
    return 'stale';
  end if;

  insert into public.run_track_extents (run_id, track_version, min_lat, min_lng, max_lat, max_lng, scored_at, scored_activity_type)
  values (p_run_id, p_track_version, p_min_lat, p_min_lng, p_max_lat, p_max_lng, now(), p_activity_type)
  on conflict (run_id) do update
     set track_version = excluded.track_version,
         min_lat = excluded.min_lat,
         min_lng = excluded.min_lng,
         max_lat = excluded.max_lat,
         max_lng = excluded.max_lng,
         scored_at = excluded.scored_at,
         scored_activity_type = excluded.scored_activity_type;

  delete from public.global_segment_efforts e
   where e.run_id = p_run_id
     and e.global_segment_id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not exists (
       select 1 from jsonb_array_elements(p_efforts) m
        where m ->> 'global_segment_id' = e.global_segment_id::text
     )
     and not private.global_segment_course_closed(e.global_segment_id)
     and (e.state = 'ok' or e.state = 'unclaimed');

  insert into public.global_segment_efforts
    (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by, server_matched_at, state)
  select gs.id, p_run_id, v_user_id, (m ->> 'time_seconds')::numeric, (m ->> 'started_at')::timestamptz,
         coalesce(m ->> 'matched_by', 'zone'), now(),
         case when private.run_chose_global_segment(p_run_id, gs.id, (m ->> 'started_at')::timestamptz)
              then 'ok' else 'unclaimed' end
    from jsonb_array_elements(p_efforts) m
    join public.global_segments gs
      on gs.id = (m ->> 'global_segment_id')::uuid
     and gs.is_active = true
   where gs.id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not private.global_segment_course_closed(gs.id)
  on conflict (global_segment_id, run_id) do update
     set time_seconds = excluded.time_seconds,
         started_at = excluded.started_at,
         matched_by = excluded.matched_by,
         server_matched_at = excluded.server_matched_at,
         -- Only ever towards ok: a stored ok, excluded or held effort keeps
         -- its state whatever the run chose.
         state = case when global_segment_efforts.state = 'unclaimed' then excluded.state
                      else global_segment_efforts.state end;

  -- A rewritten run: an ok effort nobody has decided on takes the hold (a
  -- conflicting row keeps its state above, so a hold the review missed would
  -- otherwise publish the rewritten time). A restored effort has a log row.
  if exists (
    select 1 from private.run_track_scored_hash h
     where h.run_id = p_run_id
       and h.rewritten_after_scoring_at is not null
  ) then
    perform set_config('threkir.effort_state_system', 'on', true);
    for v_effort_id in
      select e.id
        from public.global_segment_efforts e
       where e.run_id = p_run_id
         and e.state = 'ok'
         and not exists (
           select 1 from private.segment_effort_state_log l where l.effort_id = e.id
         )
       order by e.id
    loop
      perform private.hold_rewritten_effort(
        v_effort_id,
        'This time is off the board while it is checked, because the run''s track was changed after the time was scored.');
    end loop;
    perform set_config('threkir.effort_state_system', '', true);
  end if;

  return 'recorded';
end;
$$;

revoke execute on function public.record_segment_match(
  uuid, text, double precision, double precision, double precision, double precision, uuid[], jsonb, text)
  from public, anon, authenticated;
grant execute on function public.record_segment_match(
  uuid, text, double precision, double precision, double precision, double precision, uuid[], jsonb, text)
  to service_role;

create or replace function public.run_park_courses_scored(p_run_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
      from public.runs r
      join public.run_track_extents x on x.run_id = r.id
     where r.id = p_run_id
       and r.user_id = (select auth.uid())
       and r.track_url is not null
       and x.track_version = public.runs_track_object_version(r.track_url)
       and (x.scored_activity_type is null or x.scored_activity_type = r.activity_type)
       and (x.courses_scored_at >= x.scored_at
            or x.scored_at <= now() - interval '5 minutes')
  );
$$;
