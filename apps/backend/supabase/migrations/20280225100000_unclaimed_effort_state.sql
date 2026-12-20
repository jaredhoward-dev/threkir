-- A park course time counts on a board only for a run that chose the course
-- (issue #1661, decisions § 3095; reverses the server half of the adoption
-- rule issue #1446 shipped).
--
-- Being near a start line is not choosing a course. segment-match still times
-- every uploaded run against every course, so a plain run that covered one
-- keeps its time, but the time is the runner's own until they add it to the
-- board.
--
-- 1. global_segment_efforts.state gains `unclaimed`: a time on a park course
--    the run did not choose. It carries no reason (it is nobody's decision),
--    so the decision CHECK accepts a null reason for it as it does for `ok`.
--    Every existing row keeps its state: nothing is backfilled, and a
--    re-score never turns an `ok` effort `unclaimed`.
--
-- 2. private.run_chose_global_segment(run, segment, started_at) is the rule,
--    in one place. A run chose a park course when
--      * its route_id is the course's route (Run this course, the pre-run
--        chip and the watches all follow that route), or
--      * its event_id is an event that names the course
--        (events.park_course_id, issue #1627), or
--      * its runner is going to an occurrence of such an event and the
--        effort started in that occurrence's window. A posted group run
--        carries no run link: event_course_times (20280223100300) reads
--        "this attendee's effort in the window" as the run of the group run,
--        and this arm reads the same window from the same two functions, so
--        a time the group run's page lists is one that counts.
--    A catalogue segment that is no park course has nothing to choose and
--    reads true, as before. For an attempt, which has no start of its own,
--    the run's start stands in for the effort's.
--
-- 3. record_segment_match writes each new effort `ok` or `unclaimed` by that
--    rule. A re-score keeps a stored state, except that an `unclaimed` effort
--    becomes `ok` when the run has chosen the course by then. Linking the
--    route afterwards queues no re-score of its own, so until the next pass
--    the owner's Add to board is the way onto the board. It removes a stored
--    `unclaimed` effort the track no longer times, as it does an `ok` one.
--    Otherwise 20280111100100's body.
--
-- 4. record_park_course_attempts keeps an attempt (why a run got no time)
--    only for a course the run chose. A plain run that passed a start box is
--    not told it missed a checkpoint. The pass's stamp is unchanged.
--    Otherwise 20280131130000's body.
--
-- 5. public.claim_park_course_effort(effort): the owner's Add to board. It
--    moves the caller's own effort from `unclaimed` to `ok` and nothing else:
--    another runner's effort, an effort in any other state and an unknown id
--    are refused. It returns the state the effort is left in, which is `ok`
--    unless a check below held it.
--
-- 6. What a fresh `ok` effort gets, a claimed one gets. The row triggers that
--    act on a new `ok` effort (the decision tombstone, the rewritten-track
--    hold, the outlier check) are attached a second time for the move from
--    `unclaimed` to `ok`, with the same functions, so the claim and the
--    re-score in 3 run them. The award trigger for an effort returning to
--    `ok` (20280108163636) already fires on that move. An `unclaimed` effort
--    counts nowhere: private.effort_counts_on_boards answers `ok` only, and
--    every board, record, badge, notice and challenge reads through it.
--
-- 7. The state log stays a log of decisions. An `unclaimed` insert and a
--    claim are not decisions, so neither is logged: the readers that take
--    "a log row exists" or "a row moved it to ok" as "a person decided"
--    (the rewritten-track hold, the signal-quality hold, flags, appeals)
--    keep their meaning. The decision tombstone is kept only for an excluded
--    or held effort, the two states its table accepts.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- The two CHECKs are dropped and re-added NOT VALID (ACCESS EXCLUSIVE for a
-- catalog change, no scan) and validated by 20280225100001 in its own
-- transaction; both only widen, so every existing row passes. DROP / CREATE
-- TRIGGER take SHARE ROW EXCLUSIVE on global_segment_efforts, no scan, held
-- to this file's commit. The two replaced functions keep their signatures,
-- so `create or replace` keeps their grants.

-- ─── 1. the state ─────────────────────────────────────────────────────────

alter table public.global_segment_efforts
  drop constraint global_segment_efforts_state_check;

alter table public.global_segment_efforts
  add constraint global_segment_efforts_state_check
    check (state in ('ok', 'excluded', 'under_review', 'unclaimed')) not valid;

alter table public.global_segment_efforts
  drop constraint global_segment_efforts_state_decision_check;

alter table public.global_segment_efforts
  add constraint global_segment_efforts_state_decision_check
    check (
      (state_reason is null or length(btrim(state_reason)) between 1 and 500)
      and (state = 'ok' or state = 'unclaimed' or state_reason is not null)
    ) not valid;

comment on column public.global_segment_efforts.state is
  'ok | excluded | under_review | unclaimed. Boards, records, badges, notices and challenges count only ok (private.effort_counts_on_boards); any other state is visible to its owner only. unclaimed is a time on a park course the run did not choose, until the owner adds it with claim_park_course_effort. Decisions § 2626, § 3095.';
comment on column public.global_segment_efforts.state_reason is
  'The plain sentence the runner is shown for an excluded or under_review effort. Required unless state is ok or unclaimed.';

-- ─── 2. the chosen-course rule ────────────────────────────────────────────

create function private.run_chose_global_segment(
  p_run_id uuid,
  p_global_segment_id uuid,
  p_started_at timestamptz default null
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select not exists (
           select 1 from public.park_courses pc
            where pc.global_segment_id = p_global_segment_id
         )
      or exists (
           select 1
             from public.runs r
             join public.park_courses pc on pc.global_segment_id = p_global_segment_id
            where r.id = p_run_id
              and (
                (r.route_id is not null and r.route_id = pc.route_id)
                or exists (
                  select 1 from public.events ev
                   where ev.id = r.event_id
                     and ev.park_course_id = pc.id
                )
                or exists (
                  select 1
                    from public.events ev
                    join public.event_attendees a
                      on a.event_id = ev.id
                     and a.user_id = r.user_id
                     and a.status = 'going'
                   where ev.park_course_id = pc.id
                     and coalesce(p_started_at, r.started_at)
                           >= a.instance_start - private.event_course_times_before()
                     and coalesce(p_started_at, r.started_at)
                           <  a.instance_start + private.event_course_times_after()
                )
              )
         );
$$;

revoke execute on function private.run_chose_global_segment(uuid, uuid, timestamptz) from public, anon, authenticated;
grant execute on function private.run_chose_global_segment(uuid, uuid, timestamptz) to service_role;

comment on function private.run_chose_global_segment(uuid, uuid, timestamptz) is
  'Whether a run chose the park course on a catalogue segment: its route_id is the course''s route, its event_id is an event that names the course, or its runner is going to an occurrence of such an event and p_started_at (the effort''s start; the run''s when null) is in event_course_times'' window of it. True for a segment that is no park course. Decisions § 3095.';

-- ─── 3. the matcher writes ok or unclaimed ────────────────────────────────

create or replace function public.record_segment_match(
  p_run_id uuid,
  p_track_version text,
  p_min_lat double precision,
  p_min_lng double precision,
  p_max_lat double precision,
  p_max_lng double precision,
  p_candidates uuid[],
  p_efforts jsonb
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
  v_effort_id uuid;
begin
  if p_efforts is null or jsonb_typeof(p_efforts) <> 'array' then
    raise exception 'record_segment_match: p_efforts must be an array' using errcode = '22023';
  end if;

  select r.user_id, r.track_url into v_user_id, v_track_url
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

  insert into public.run_track_extents (run_id, track_version, min_lat, min_lng, max_lat, max_lng, scored_at)
  values (p_run_id, p_track_version, p_min_lat, p_min_lng, p_max_lat, p_max_lng, now())
  on conflict (run_id) do update
     set track_version = excluded.track_version,
         min_lat = excluded.min_lat,
         min_lng = excluded.min_lng,
         max_lat = excluded.max_lat,
         max_lng = excluded.max_lng,
         scored_at = excluded.scored_at;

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

-- ─── 4. attempts only for a course the run chose ──────────────────────────

create or replace function public.record_park_course_attempts(
  p_run_id uuid,
  p_track_version text,
  p_matcher_version integer,
  p_attempts jsonb
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
begin
  if p_attempts is null or jsonb_typeof(p_attempts) <> 'array' then
    raise exception 'record_park_course_attempts: p_attempts must be an array' using errcode = '22023';
  end if;
  if p_matcher_version is null or p_matcher_version < 1 or p_matcher_version > 32767 then
    raise exception 'record_park_course_attempts: p_matcher_version must be 1..32767' using errcode = '22023';
  end if;

  select r.user_id, r.track_url into v_user_id, v_track_url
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

-- ─── 5. Add to board ──────────────────────────────────────────────────────

create function public.claim_park_course_effort(p_effort_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state text;
  v_segment_id uuid;
begin
  if v_uid is null then
    raise exception 'claim_park_course_effort: not signed in' using errcode = '42501';
  end if;

  select e.state, e.global_segment_id into v_state, v_segment_id
    from public.global_segment_efforts e
   where e.id = p_effort_id
     and e.user_id = v_uid
   for update;
  -- One answer for another runner's effort, a state that is not unclaimed
  -- and an id that does not exist, so the call tells a caller nothing about
  -- an effort that is not theirs.
  if not found or v_state <> 'unclaimed' then
    raise exception 'claim_park_course_effort: no unclaimed effort of yours with that id' using errcode = 'P0002';
  end if;
  -- A closed course's board is frozen: no writer adds a time to it
  -- (20271219001313).
  if private.global_segment_course_closed(v_segment_id) then
    raise exception 'claim_park_course_effort: the course is closed' using errcode = '55000';
  end if;

  update public.global_segment_efforts e
     set state = 'ok'
   where e.id = p_effort_id;

  perform private.refresh_park_month_notices_for_effort(p_effort_id);

  select e.state into v_state
    from public.global_segment_efforts e
   where e.id = p_effort_id;
  return v_state;
end;
$$;

revoke execute on function public.claim_park_course_effort(uuid) from public, anon;
grant execute on function public.claim_park_course_effort(uuid) to authenticated, service_role;

comment on function public.claim_park_course_effort(uuid) is
  'Add to board: moves the caller''s own unclaimed park course effort to ok and returns the state it is left in (ok, or under_review or excluded when a check held it). Refuses any other effort with P0002 and a closed course with 55000. Decisions § 3095.';

-- ─── 6. a claimed effort gets what a new ok effort gets ───────────────────
-- The probe in private.set_segment_effort_state flips a non-ok effort to ok
-- and back to read what it would earn; that is no claim.

drop trigger if exists global_segment_efforts_claim_apply_decision_tombstone on public.global_segment_efforts;
create trigger global_segment_efforts_claim_apply_decision_tombstone
  after update of state on public.global_segment_efforts
  for each row
  when (old.state = 'unclaimed' and new.state = 'ok'
        and coalesce(current_setting('threkir.effort_state_probe', true), '') <> 'on')
  execute function private.global_segment_efforts_apply_decision_tombstone();

drop trigger if exists global_segment_efforts_claim_hold_rewritten on public.global_segment_efforts;
create trigger global_segment_efforts_claim_hold_rewritten
  after update of state on public.global_segment_efforts
  for each row
  when (old.state = 'unclaimed' and new.state = 'ok'
        and coalesce(current_setting('threkir.effort_state_probe', true), '') <> 'on')
  execute function private.global_segment_efforts_hold_rewritten();

drop trigger if exists global_segment_efforts_claim_outlier_check on public.global_segment_efforts;
create trigger global_segment_efforts_claim_outlier_check
  after update of state on public.global_segment_efforts
  for each row
  when (old.state = 'unclaimed' and new.state = 'ok'
        and coalesce(current_setting('threkir.effort_state_probe', true), '') <> 'on')
  execute function private.global_segment_efforts_outlier_check();

-- ─── 7. unclaimed is no decision ──────────────────────────────────────────

drop trigger if exists global_segment_efforts_log_state_insert on public.global_segment_efforts;
create trigger global_segment_efforts_log_state_insert
  after insert on public.global_segment_efforts
  for each row
  when (new.state <> 'ok' and new.state <> 'unclaimed')
  execute function private.log_segment_effort_state();

drop trigger if exists global_segment_efforts_log_state_update on public.global_segment_efforts;
create trigger global_segment_efforts_log_state_update
  after update of state, state_reason on public.global_segment_efforts
  for each row
  when ((old.state is distinct from new.state or old.state_reason is distinct from new.state_reason)
        and not (old.state = 'unclaimed' and new.state = 'ok'))
  execute function private.log_segment_effort_state();

drop trigger if exists global_segment_efforts_keep_decision on public.global_segment_efforts;
create trigger global_segment_efforts_keep_decision
  before delete on public.global_segment_efforts
  for each row
  when (old.state = 'excluded' or old.state = 'under_review')
  execute function private.global_segment_efforts_keep_decision();
