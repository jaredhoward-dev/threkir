-- "Ask for a review" on a runner's own off-board park course time (issue
-- #1455, decisions § 2635; builds on § 2626 and § 2634).
--
-- 1. reports takes a new reason, 'appeal'. reports_segment_effort_check now
--    ties the segment_effort target to the two reasons only it carries:
--    'questionable_data' (another runner's flag) and 'appeal' (the owner's
--    request). The general report dialogs still cannot file either, and
--    neither reason can land on another target kind.
--
-- 2. public.appeal_segment_effort(effort, notes) is the only way to file one.
--    The caller must be signed in and own the effort; anyone else's effort,
--    or no effort, answers "not found" (P0002), as their run detail never
--    shows it. Only an excluded or under-review time can be appealed: an ok
--    time answers 22023. The note (why the time is right) is required, 1 to
--    500 characters after trimming. It shares the 'create_report' rate limit
--    with every report (10 an hour), and the reports_no_duplicate_pending
--    index refuses a second pending appeal on the same time (an owner can
--    never flag their own time, so their only pending row on it is an
--    appeal).
--
--    An appeal never changes the effort's state. It lands in /admin/reports
--    like a flag (the queue already links segment_effort to the effort
--    panel, 20280109230000 § 4), and the admin decides there.
--
-- 3. flag_segment_effort counts only questionable_data reports towards the
--    under-review threshold, so the owner's appeal is never a vote against
--    their own time. Otherwise 20280109230000's body unchanged.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Both constraints are added NOT VALID (an instant catalog change under
-- ACCESS EXCLUSIVE on reports); 20280110120001 validates them in its own
-- transaction. Everything else is function DDL.

-- ─── 1. the reason ────────────────────────────────────────────────────────

alter table reports drop constraint reports_reason_check;
alter table reports
  add constraint reports_reason_check
  check (reason in (
    'spam', 'harassment', 'inappropriate', 'impersonation', 'other', 'organiser_dispute',
    'course_hazard', 'course_closure', 'course_off_trail', 'land_manager_request',
    'rights_holder_request', 'questionable_data', 'appeal'
  ))
  not valid;

alter table reports drop constraint reports_segment_effort_check;
alter table reports
  add constraint reports_segment_effort_check
  check ((target_kind = 'segment_effort') = (reason in ('questionable_data', 'appeal')))
  not valid;

-- ─── 2. filing an appeal ──────────────────────────────────────────────────

create or replace function public.appeal_segment_effort(
  p_effort_id uuid,
  p_notes     text
)
returns uuid
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_owner     uuid := (select auth.uid());
  v_notes     text := regexp_replace(coalesce(p_notes, ''), '^\s+|\s+$', '', 'g');
  v_effort    global_segment_efforts%rowtype;
  v_report_id uuid;
begin
  if v_owner is null then
    raise exception 'appeal_segment_effort: not authorized' using errcode = '42501';
  end if;

  if length(v_notes) not between 1 and 500 then
    raise exception 'appeal_segment_effort: a note of 1 to 500 characters is required'
      using errcode = '22023';
  end if;

  select * into v_effort
    from global_segment_efforts
   where id = p_effort_id;

  if not found or v_effort.user_id is distinct from v_owner then
    raise exception 'appeal_segment_effort: time not found'
      using errcode = 'P0002';
  end if;

  if v_effort.state not in ('excluded', 'under_review') then
    raise exception 'appeal_segment_effort: only a time off the board can be appealed'
      using errcode = '22023';
  end if;

  perform enforce_create_rate_limit('create_report', v_owner, 10, 3600);

  begin
    insert into reports (reporter_id, target_kind, target_id, reason, notes)
    values (v_owner, 'segment_effort', p_effort_id, 'appeal', v_notes)
    returning id into v_report_id;
  exception when unique_violation then
    raise exception 'appeal_segment_effort: already appealed'
      using errcode = '23505',
            hint = 'You already asked for a review of this time.';
  end;

  return v_report_id;
end;
$$;

revoke execute on function public.appeal_segment_effort(uuid, text) from public, anon;
grant execute on function public.appeal_segment_effort(uuid, text) to authenticated;

-- ─── 3. flags alone count towards the hold ────────────────────────────────
-- Body from 20280109230000 with `r.reason = 'questionable_data'` in the count.

create or replace function public.flag_segment_effort(
  p_effort_id uuid,
  p_notes     text
)
returns uuid
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_reporter  uuid := (select auth.uid());
  v_notes     text := regexp_replace(coalesce(p_notes, ''), '^\s+|\s+$', '', 'g');
  v_effort    global_segment_efforts%rowtype;
  v_report_id uuid;
  v_since     timestamptz;
  v_flaggers  bigint;
begin
  if v_reporter is null then
    raise exception 'flag_segment_effort: not authorized' using errcode = '42501';
  end if;

  if length(v_notes) not between 1 and 500 then
    raise exception 'flag_segment_effort: a note of 1 to 500 characters is required'
      using errcode = '22023';
  end if;

  -- The row lock serializes every flag on this effort (and any decision,
  -- which takes the same lock), so the count below sees each earlier flag.
  select * into v_effort
    from global_segment_efforts
   where id = p_effort_id
   for update;

  if not found
     or not private.effort_counts_on_boards(v_effort.run_id, v_effort.state)
     or not private.is_run_visible_to(v_effort.run_id, v_reporter) then
    raise exception 'flag_segment_effort: time not found'
      using errcode = 'P0002';
  end if;

  if v_effort.user_id = v_reporter then
    raise exception 'flag_segment_effort: cannot flag your own time'
      using errcode = '22023';
  end if;

  perform enforce_create_rate_limit('create_report', v_reporter, 10, 3600);

  begin
    insert into reports (reporter_id, target_kind, target_id, reason, notes)
    values (v_reporter, 'segment_effort', p_effort_id, 'questionable_data', v_notes)
    returning id into v_report_id;
  exception when unique_violation then
    raise exception 'flag_segment_effort: already flagged'
      using errcode = '23505',
            hint = 'You already have a pending flag on this time.';
  end;

  select max(l.decided_at) into v_since
    from private.segment_effort_state_log l
   where l.effort_id = p_effort_id
     and l.new_state = 'ok'
     and l.old_state is distinct from 'ok';

  -- One pending row per (reporter, target) is unique-indexed; a flag whose
  -- reporter has since deleted their account still counts once. The owner's
  -- appeal (decisions § 2635) is not a flag and never counts.
  select count(distinct r.reporter_id) + count(*) filter (where r.reporter_id is null)
    into v_flaggers
    from reports r
   where r.target_kind = 'segment_effort'
     and r.target_id = p_effort_id
     and r.reason = 'questionable_data'
     and r.status = 'pending'
     and (v_since is null or r.created_at >= v_since);

  if v_flaggers >= private.segment_effort_flag_threshold() then
    perform set_config('threkir.effort_state_system', 'on', true);
    perform private.set_segment_effort_state(
      p_effort_id,
      'under_review',
      'This time is off the board while it is checked, because other runners questioned it.');
    perform set_config('threkir.effort_state_system', '', true);
  end if;

  return v_report_id;
end;
$$;

revoke execute on function public.flag_segment_effort(uuid, text) from public, anon;
grant execute on function public.flag_segment_effort(uuid, text) to authenticated;
