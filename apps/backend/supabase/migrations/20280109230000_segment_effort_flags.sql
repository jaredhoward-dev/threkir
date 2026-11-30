-- "Flag this time" on park course board entries (issue #1455 Phase 2,
-- decisions § 2634; builds on § 2626 and § 2630).
--
-- 1. reports takes a new target kind, 'segment_effort' (target_id is a
--    global_segment_efforts id), and a new reason, 'questionable_data'.
--    reports_segment_effort_check ties them: a flagged time carries that
--    reason and nothing else does, so the general report dialogs can never
--    file it and a flag can never carry a general reason.
--
-- 2. public.flag_segment_effort(effort, notes) is the only way to file one.
--    submit_report keeps refusing the kind. The caller must be signed in;
--    the effort must be one the board shows the caller (ok, counting on
--    boards, and on a run private.is_run_visible_to admits for them:
--    anything else answers "not found" (P0002), as the board does not show
--    it); a runner cannot flag their own time; the note (what looks wrong)
--    is required, 1 to 500 characters after trimming. It shares the
--    'create_report' rate limit with every other report (10 an hour), and
--    the reports_no_duplicate_pending index refuses a second pending flag
--    from the same runner.
--
-- 3. When private.segment_effort_flag_threshold() distinct runners (3) hold a
--    pending flag on the effort, filed after its latest return to ok, the
--    effort moves to under_review through private.set_segment_effort_state
--    with threkir.effort_state_system on: the log records a null decider, so
--    no flagger is named anywhere the runner or an admin's history reads,
--    the hold revokes what the effort alone earned, and the runner gets the
--    'effort_off_board' notice. An admin restores it from the effort panel.
--    Only flags filed since the latest restore count, so a restored time is
--    not held again by the flags an admin already looked at.
--    Flags on one effort are serialized by a row lock on the effort, so two
--    flags filed at once cannot both miss the threshold.
--
-- 4. private.report_target_page_id learns segment_effort (the effort id), so
--    the admin queue links the row to the effort panel (?effort=<id>).
--
-- Flagger identities: reports stays self-read only (20260908_001), the
-- notice carries no actor, and the state reason is a fixed sentence.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Both constraints are added NOT VALID (an instant catalog change under
-- ACCESS EXCLUSIVE on reports); 20280109230001 validates them in its own
-- transaction. Everything else is function DDL.

-- ─── 1. the kind and the reason ───────────────────────────────────────────

alter table reports drop constraint reports_target_kind_check;
alter table reports
  add constraint reports_target_kind_check
  check (target_kind in (
    'user', 'club', 'route', 'comment', 'club_post', 'run', 'route_review', 'direct_message',
    'training_plan', 'gym_routine', 'challenge', 'race_listing',
    'park_course', 'group_invite', 'segment_effort'
  ))
  not valid;

alter table reports drop constraint reports_reason_check;
alter table reports
  add constraint reports_reason_check
  check (reason in (
    'spam', 'harassment', 'inappropriate', 'impersonation', 'other', 'organiser_dispute',
    'course_hazard', 'course_closure', 'course_off_trail', 'land_manager_request',
    'rights_holder_request', 'questionable_data'
  ))
  not valid;

alter table reports
  add constraint reports_segment_effort_check
  check ((target_kind = 'segment_effort') = (reason = 'questionable_data'))
  not valid;

-- ─── 3. the threshold, in one place ───────────────────────────────────────

create or replace function private.segment_effort_flag_threshold()
returns integer
language sql
immutable
set search_path = ''
as $$
  -- Distinct runners whose pending flags put a board time under review.
  -- Decisions § 2634.
  select 3;
$$;

revoke execute on function private.segment_effort_flag_threshold() from public, anon, authenticated;

-- ─── 2, 3. filing a flag ──────────────────────────────────────────────────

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
  -- reporter has since deleted their account still counts once.
  select count(distinct r.reporter_id) + count(*) filter (where r.reporter_id is null)
    into v_flaggers
    from reports r
   where r.target_kind = 'segment_effort'
     and r.target_id = p_effort_id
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

-- ─── 4. the queue links a flagged time to its panel ───────────────────────
-- Body from 20271213000003 plus segment_effort.

create or replace function private.report_target_page_id(p_kind text, p_id uuid)
returns uuid
language sql
stable
set search_path = public, pg_temp
as $$
  select case p_kind
    when 'user'           then (select up.id       from user_profiles up          where up.id = p_id)
    when 'club'           then (select c.id        from clubs c                   where c.id = p_id)
    when 'route'          then (select rt.id       from routes rt                 where rt.id = p_id)
    when 'run'            then (select ru.id       from runs ru                   where ru.id = p_id)
    when 'comment'        then (select rc.run_id   from run_comments rc           where rc.id = p_id)
    when 'club_post'      then (select cp.club_id  from club_posts cp             where cp.id = p_id)
    when 'route_review'   then (select rr.route_id from route_reviews rr          where rr.id = p_id)
    when 'training_plan'  then (select tp.id       from training_plans tp         where tp.id = p_id)
    when 'gym_routine'    then (select g.id        from gym_routines g            where g.id = p_id)
    when 'challenge'      then (select ch.id       from challenges ch             where ch.id = p_id)
    when 'race_listing'   then (select l.id        from race_listings l           where l.id = p_id)
    when 'park_course'    then (select pc.id       from park_courses pc           where pc.id = p_id)
    when 'segment_effort' then (select e.id        from global_segment_efforts e  where e.id = p_id)
    else null
  end;
$$;
revoke execute on function private.report_target_page_id(text, uuid) from public, anon, authenticated;
