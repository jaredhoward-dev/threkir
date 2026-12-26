-- A park course time follows a choice its runner makes later, and a time that
-- reaches the board late gets the signal-quality review (decisions § 3419).
--
-- `unclaimed` (20280225100000) is a time on a park course the run did not
-- choose. private.run_chose_global_segment is the rule, and until now only a
-- scoring pass asked it. This file holds everything but the trigger on runs,
-- which 20280629100001 attaches alone.
--
-- 1. private.run_scoring_is_current(run): the stored times were timed from the
--    track the run has now, under the activity type it has now. The test
--    run_park_courses_scored makes, without its caller check.
--
-- 2. private.runs_choice_adds_course_times(): the runner links their run to a
--    route or an event after it was scored. Each `unclaimed` time of that run
--    on a course the run now chooses moves to `ok`, which is what the next
--    scoring pass would write. It is the claim's own move, so every check a
--    claim gets runs on it: the triggers below fire on `unclaimed` to `ok`.
--      * It reads `unclaimed` rows only. A held or excluded time keeps its
--        state, and a time a pass removed has no row to move; nothing is
--        inserted.
--      * Only the runner's own session counts as choosing. The job worker
--        links a run to a route by itself, and an app connected to the
--        account links with a yes that was about the route, not a board.
--      * A run whose stored times are out of date is left for the pass its
--        change queued, which reads the same rule.
--      * A closed course's board takes no time.
--      * It writes no job and no run, so it cannot start a pass or fire
--        itself.
--      * A failure is a warning: the save of the run stands, the time stays
--        `unclaimed` and Add to board still works.
--    No claim row is written: the run's own link says why the time counts. If
--    the link goes later, the time stays, and record_segment_match writes the
--    dateless claim § 3404 describes before it would lose it.
--
-- 3. private.run_signal_quality.review_flags: the flags of the stored row that
--    its detector version's review set names. The set lives in segment-match,
--    so the database only learns it in review_run_signal_quality's call, and a
--    time claimed later had nothing to be reviewed against. The review writes
--    it whether or not its gate is on; record_run_signal_quality empties it
--    with each new row.
--
-- 4. private.hold_effort_for_signal_quality(effort, flags, version): the hold
--    the review made in its loop, lifted out so the claim makes the same one.
--    It still skips a time with a state log row, so one a person restored is
--    never held again.
--
-- 5. review_run_signal_quality calls it and answers 'missing' or 'stale'
--    before 'disabled', because it writes 3 first. record_run_signal_quality
--    empties 3. Both otherwise as 20280623100000.
--
-- 6. global_segment_efforts_claim_signal_quality: the review, on the move from
--    `unclaimed` to `ok`, after the tombstone, the rewritten-track hold and
--    the outlier check (triggers fire by name). Off with the gate, like the
--    review.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- ADD COLUMN with a constant default is catalogue-only, on a table only the
-- service role reaches. CREATE TRIGGER takes SHARE ROW EXCLUSIVE on
-- global_segment_efforts and scans nothing. No signature changes, so the
-- replaced functions keep their grants and no generated type moves. Nothing is
-- backfilled: a time linked before this file moves at its next pass or by Add
-- to board, as today.

-- ─── 1. are the stored times current ──────────────────────────────────────

create function private.run_scoring_is_current(p_run_id uuid)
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
       and r.track_url is not null
       and x.track_version = public.runs_track_object_version(r.track_url)
       and (x.scored_activity_type is null or x.scored_activity_type = r.activity_type)
  );
$$;

revoke execute on function private.run_scoring_is_current(uuid) from public, anon, authenticated;

comment on function private.run_scoring_is_current(uuid) is
  'Whether a run''s stored catalogue times come from the track and the activity type it has now. False while a '
  'pass for a change is still to come. Decisions § 3419.';

-- ─── 2. a choice made after the run was scored ────────────────────────────

create function private.runs_choice_adds_course_times()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_effort_id uuid;
begin
  if new.route_id is null and new.event_id is null then
    return null;
  end if;
  if current_setting('threkir.restoring_run', true) = 'on' then
    return null;
  end if;

  begin
    if (select auth.uid()) is distinct from new.user_id
       or coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '') = 'mcp_connector' then
      return null;
    end if;
    if not private.run_scoring_is_current(new.id) then
      return null;
    end if;

    for v_effort_id in
      select e.id
        from public.global_segment_efforts e
       where e.run_id = new.id
         and e.state = 'unclaimed'
         and not private.global_segment_course_closed(e.global_segment_id)
         and private.run_chose_global_segment(new.id, e.global_segment_id, e.started_at)
       order by e.id
         for update of e
    loop
      update public.global_segment_efforts e
         set state = 'ok'
       where e.id = v_effort_id
         and e.state = 'unclaimed';
      perform private.refresh_park_month_notices_for_effort(v_effort_id);
    end loop;
  exception when others then
    raise warning 'runs_choice_adds_course_times: run % keeps its times off the board: % (%)', new.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function private.runs_choice_adds_course_times() from public, anon, authenticated;

comment on function private.runs_choice_adds_course_times() is
  'Trigger on runs: when the runner links their own scored run to a route or an event, moves its unclaimed times on '
  'the courses it now chooses to ok, with every check a claim gets. Decisions § 3419.';

-- ─── 3. the flags a later claim is reviewed on ────────────────────────────

alter table private.run_signal_quality
  add column review_flags text[] not null default '{}';

comment on column private.run_signal_quality.review_flags is
  'The flags of this row its detector version''s review set names, as review_run_signal_quality was given it. Read '
  'when an unclaimed time of the run reaches the board later. Decisions § 3419.';

-- ─── 4. the one signal-quality hold ───────────────────────────────────────

create function private.hold_effort_for_signal_quality(
  p_effort_id uuid,
  p_flags text[],
  p_detector_version integer
)
returns boolean
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_run_id uuid;
  v_state  text;
  v_prev   text := coalesce(current_setting('threkir.effort_state_system', true), '');
begin
  select e.run_id, e.state into v_run_id, v_state
    from public.global_segment_efforts e
   where e.id = p_effort_id
     for update;
  if not found or v_state <> 'ok' then
    return false;
  end if;
  if exists (select 1 from private.segment_effort_state_log l where l.effort_id = p_effort_id) then
    return false;
  end if;

  perform set_config('threkir.effort_state_system', 'on', true);
  if private.effort_counts_on_boards(v_run_id, v_state) then
    perform private.set_segment_effort_state(p_effort_id, 'under_review', private.signal_quality_hold_reason());
    if not exists (
      select 1 from reports r
       where r.target_kind = 'segment_effort'
         and r.target_id = p_effort_id
         and r.reason = 'signal_quality'
         and r.status = 'pending'
    ) then
      insert into reports (reporter_id, target_kind, target_id, reason, notes)
      values (null, 'segment_effort', p_effort_id, 'signal_quality',
              format('Automatic signal-quality check, detector version %s: %s. The findings are on /admin/signal-quality.',
                     p_detector_version, array_to_string(p_flags, ', ')));
    end if;
  else
    update public.global_segment_efforts
       set state = 'under_review',
           state_reason = private.signal_quality_hold_reason()
     where id = p_effort_id;
  end if;
  perform set_config('threkir.effort_state_system', v_prev, true);
  return true;
end;
$$;

revoke execute on function private.hold_effort_for_signal_quality(uuid, text[], integer) from public, anon, authenticated;

-- ─── 5. the pass's two writes ─────────────────────────────────────────────

create or replace function public.record_run_signal_quality(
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
        review_flags = '{}',
        computed_at = excluded.computed_at;

  return 'recorded';
end;
$$;

create or replace function public.review_run_signal_quality(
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
  v_held      integer := 0;
begin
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

  -- Kept with the gate off too: a time claimed after the gate is turned on is
  -- reviewed on it.
  update private.run_signal_quality q
     set review_flags = v_flags
   where q.run_id = p_run_id
     and q.review_flags is distinct from v_flags;

  if not private.signal_quality_review_enabled() then
    return 'disabled';
  end if;

  if coalesce(array_length(v_flags, 1), 0) = 0 then
    return 'none';
  end if;

  for v_effort_id in
    select e.id
      from public.global_segment_efforts e
     where e.run_id = p_run_id
       and e.state = 'ok'
     order by e.id
  loop
    if private.hold_effort_for_signal_quality(v_effort_id, v_flags, p_detector_version) then
      v_held := v_held + 1;
    end if;
  end loop;

  return case when v_held > 0 then 'held' else 'none' end;
end;
$$;

comment on function public.review_run_signal_quality(uuid, text, integer, text[], text) is
  'segment-match: stores the detector version''s review flags on the run''s signal-quality row and, while the park_course_signal_quality_review gate is on, holds every undecided ok effort of the run under_review when there is one, filing a system signal_quality report for each time that counts on a board. A time that is unclaimed then is held by the claim trigger instead. Service role only. Decisions § 2694, § 3419.';

-- ─── 6. the review of a time that reaches the board late ──────────────────

create function private.global_segment_efforts_review_signal_quality()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_flags   text[];
  v_version integer;
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return null;
  end if;
  if not private.signal_quality_review_enabled() then
    return null;
  end if;
  -- Findings about other bytes or another activity type say nothing about this
  -- time. The pass still to come reviews it, as it does any ok time.
  if not private.run_scoring_is_current(new.run_id) then
    return null;
  end if;

  select q.review_flags, q.detector_version into v_flags, v_version
    from private.run_signal_quality q
    join public.runs r on r.id = q.run_id
   where q.run_id = new.run_id
     and q.track_version = public.runs_track_object_version(r.track_url)
     and cardinality(q.review_flags) > 0;
  if found then
    perform private.hold_effort_for_signal_quality(new.id, v_flags, v_version);
  end if;
  return null;
end;
$$;

revoke execute on function private.global_segment_efforts_review_signal_quality() from public, anon, authenticated;

create trigger global_segment_efforts_claim_signal_quality
  after update of state on public.global_segment_efforts
  for each row
  when (old.state = 'unclaimed' and new.state = 'ok'
        and coalesce(current_setting('threkir.effort_state_probe', true), '') <> 'on')
  execute function private.global_segment_efforts_review_signal_quality();
