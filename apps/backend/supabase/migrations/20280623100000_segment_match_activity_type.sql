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
--    FOR SHARE lock, is another one. Null means the run is near no segment, so
--    the pass read no type, or a caller older than this parameter; neither is
--    refused.
--    Otherwise 20280225100000's body.
-- 2. run_track_extents.scored_activity_type keeps it.
-- 3. run_park_courses_scored is false while the recorded type is not the
--    run's, which covers a pass that committed just before the save. Null, a
--    row scored before this column included, is answered as before.
-- 4. The pass's later writes take the same parameter and refuse the same way,
--    because the type can change after the first write commits:
--    record_park_course_attempts (the older pass stamped courses_scored_at,
--    so run_park_courses_scored answered true before the re-score's attempts
--    existed, and landing last it kept its own attempts), and
--    record_run_signal_quality and review_run_signal_quality (the cadence
--    check skips a ride, so its flags could replace the re-score's or hold
--    its times). Otherwise the bodies of 20280225100000, 20280111110000 and
--    20280118131500. The route coverage writes read no activity type.
--
-- Locks: ADD COLUMN of a nullable column with no default is catalogue-only,
-- under a brief ACCESS EXCLUSIVE on run_track_extents. Its CHECK is NOT VALID
-- here and validated by 20280623100001. No client role holds a grant on the
-- table (20271117002392), so only the service role writes it. Each function is dropped
-- and created because its argument list grows; both are in this transaction,
-- so no caller sees it missing, and a call with the old names still resolves
-- through the default.
set search_path = public, extensions;

alter table public.run_track_extents
  add column scored_activity_type text;

-- A length cap, not a second copy of runs_activity_type_check: the value is
-- read from that column, and a vocabulary here that missed a new type would
-- fail the pass and cost the run its times.
alter table public.run_track_extents
  add constraint run_track_extents_scored_activity_type_len_chk
  check (scored_activity_type is null or length(scored_activity_type) between 1 and 40) not valid;

comment on column public.run_track_extents.scored_activity_type is
  'runs.activity_type as the pass that wrote scored_at read it for the physics check. Null when the run was near '
  'no segment, or that pass ran before 20280623100000. Read through run_park_courses_scored.';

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

-- The pass's later writes, each its own transaction, under the same rule.

drop function public.record_park_course_attempts(uuid, text, integer, jsonb);

create function public.record_park_course_attempts(
  p_run_id uuid,
  p_track_version text,
  p_matcher_version integer,
  p_attempts jsonb,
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
begin
  if p_attempts is null or jsonb_typeof(p_attempts) <> 'array' then
    raise exception 'record_park_course_attempts: p_attempts must be an array' using errcode = '22023';
  end if;
  if p_matcher_version is null or p_matcher_version < 1 or p_matcher_version > 32767 then
    raise exception 'record_park_course_attempts: p_matcher_version must be 1..32767' using errcode = '22023';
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

  if p_activity_type is not null and p_activity_type <> v_activity_type then
    return 'stale';
  end if;

  delete from public.park_course_attempts a where a.run_id = p_run_id;

  insert into public.park_course_attempts
    (run_id, user_id, park_course_id, outcome, progress_m, course_m, missed_checkpoint, checkpoint_count, matcher_version)
  select p_run_id, v_user_id, pc.id, m ->> 'outcome', (m ->> 'progress_m')::integer, (m ->> 'course_m')::integer,
         (m ->> 'missed_checkpoint')::smallint, (m ->> 'checkpoint_count')::smallint, p_matcher_version::smallint
    from jsonb_array_elements(p_attempts) m
    join public.park_courses pc on pc.id = (m ->> 'park_course_id')::uuid
   where private.run_chose_global_segment(p_run_id, pc.global_segment_id)
  on conflict (run_id, park_course_id) do nothing;

  -- Only the row record_segment_match wrote for these same bytes: attempts
  -- recorded with no times pass before them say nothing about the times.
  update public.run_track_extents x
     set courses_scored_at = clock_timestamp()
   where x.run_id = p_run_id
     and x.track_version = p_track_version;

  return 'recorded';
end;
$$;

revoke execute on function public.record_park_course_attempts(uuid, text, integer, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.record_park_course_attempts(uuid, text, integer, jsonb, text)
  to service_role;

drop function public.record_run_signal_quality(uuid, text, integer, jsonb, text[]);

create function public.record_run_signal_quality(
  p_run_id uuid,
  p_track_version text,
  p_detector_version integer,
  p_findings jsonb,
  p_flags text[],
  p_activity_type text default null
)
returns text
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_track_url text;
  v_activity_type text;
begin
  if p_findings is null or jsonb_typeof(p_findings) <> 'object' then
    raise exception 'record_run_signal_quality: p_findings must be an object' using errcode = '22023';
  end if;
  if p_detector_version is null or p_detector_version < 1 or p_detector_version > 32767 then
    raise exception 'record_run_signal_quality: p_detector_version must be 1..32767' using errcode = '22023';
  end if;

  select r.track_url, r.activity_type into v_track_url, v_activity_type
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

  if p_activity_type is not null and p_activity_type <> v_activity_type then
    return 'stale';
  end if;

  insert into private.run_signal_quality (run_id, track_version, detector_version, findings, flags, computed_at)
  values (p_run_id, p_track_version, p_detector_version::smallint, p_findings, coalesce(p_flags, '{}'), now())
  on conflict (run_id) do update
    set track_version = excluded.track_version,
        detector_version = excluded.detector_version,
        findings = excluded.findings,
        flags = excluded.flags,
        computed_at = excluded.computed_at;

  return 'recorded';
end;
$$;

revoke execute on function public.record_run_signal_quality(uuid, text, integer, jsonb, text[], text)
  from public, anon, authenticated;
grant execute on function public.record_run_signal_quality(uuid, text, integer, jsonb, text[], text)
  to service_role;

drop function public.review_run_signal_quality(uuid, text, integer, text[]);

create function public.review_run_signal_quality(
  p_run_id uuid,
  p_track_version text,
  p_detector_version integer,
  p_review_flags text[],
  p_activity_type text default null
)
returns text
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_track_url text;
  v_activity_type text;
  v_flags     text[];
  v_effort_id uuid;
  v_state     text;
  v_counts    boolean;
  v_prev      text := coalesce(current_setting('threkir.effort_state_system', true), '');
  v_held      integer := 0;
begin
  if not private.signal_quality_review_enabled() then
    return 'disabled';
  end if;

  select r.track_url, r.activity_type into v_track_url, v_activity_type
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

  if p_activity_type is not null and p_activity_type <> v_activity_type then
    return 'stale';
  end if;

  -- The stored row for these bytes and this version, never the caller's list
  -- alone. A row another pass replaced in between reads as stale.
  select array(
           select f from unnest(q.flags) f
            where f = any (coalesce(p_review_flags, '{}'::text[]))
            order by f)
    into v_flags
    from private.run_signal_quality q
   where q.run_id = p_run_id
     and q.track_version = p_track_version
     and q.detector_version = p_detector_version;
  if not found then
    return 'stale';
  end if;
  if coalesce(array_length(v_flags, 1), 0) = 0 then
    return 'none';
  end if;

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
    select e.state into v_state
      from public.global_segment_efforts e
     where e.id = v_effort_id
       for update;
    if not found or v_state <> 'ok' then
      continue;
    end if;

    v_counts := private.effort_counts_on_boards(p_run_id, v_state);
    if v_counts then
      perform private.set_segment_effort_state(v_effort_id, 'under_review', private.signal_quality_hold_reason());
      if not exists (
        select 1 from reports r
         where r.target_kind = 'segment_effort'
           and r.target_id = v_effort_id
           and r.reason = 'signal_quality'
           and r.status = 'pending'
      ) then
        insert into reports (reporter_id, target_kind, target_id, reason, notes)
        values (null, 'segment_effort', v_effort_id, 'signal_quality',
                format('Automatic signal-quality check, detector version %s: %s. The findings are on /admin/signal-quality.',
                       p_detector_version, array_to_string(v_flags, ', ')));
      end if;
    else
      update public.global_segment_efforts
         set state = 'under_review',
             state_reason = private.signal_quality_hold_reason()
       where id = v_effort_id;
    end if;
    v_held := v_held + 1;
  end loop;
  perform set_config('threkir.effort_state_system', v_prev, true);

  return case when v_held > 0 then 'held' else 'none' end;
end;
$$;

revoke execute on function public.review_run_signal_quality(uuid, text, integer, text[], text)
  from public, anon, authenticated;
grant execute on function public.review_run_signal_quality(uuid, text, integer, text[], text)
  to service_role;

comment on function public.review_run_signal_quality(uuid, text, integer, text[], text) is
  'segment-match: while the park_course_signal_quality_review gate is on, holds every undecided ok effort of a run under_review when its stored signal-quality row carries a flag in the detector version''s review set, filing a system signal_quality report for each time that counts on a board. Service role only. Decisions § 2694.';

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
