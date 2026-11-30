-- flag_segment_effort counts only vetted flaggers, and restores the
-- effort_state_system flag it found (issue #1455, decisions § 2634 as
-- amended; follows 20280110120000).
--
-- 1. A flag counts towards private.segment_effort_flag_threshold() only when
--    its reporter is vetted by the rule auto_hide_target already uses for
--    reports on users, clubs and routes (20271202000003): at least 5 public
--    runs. Before, any 3 distinct accounts could hold a time, including
--    accounts made for the purpose, and a flag whose reporter had deleted
--    their account (null reporter_id, kept by the reports retention rule)
--    still counted once. Now a null reporter never counts. An unvetted
--    runner can still flag: the report lands in /admin/reports like any
--    other, it just does not hold the time by itself.
--
-- 2. The hold sets threkir.effort_state_system to 'on' around
--    private.set_segment_effort_state and then puts back the value it found,
--    instead of clearing it, as the rewrite-hold and tombstone triggers do,
--    so a caller further up the same transaction that had it on keeps it.
--
-- Otherwise 20280110120000's body unchanged: the visibility check, P0002,
-- the `>=` restore cut-off and the questionable_data-only count.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only.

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
  v_prev      text := coalesce(current_setting('threkir.effort_state_system', true), '');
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

  -- One pending row per (reporter, target) is unique-indexed. Only vetted
  -- reporters count, by auto_hide_target's rule (at least 5 public runs), so
  -- three fresh accounts cannot take a time off the board; a flag whose
  -- reporter has since deleted their account (null reporter) cannot be
  -- vetted and never counts. The owner's appeal (decisions § 2635) is not a
  -- flag and never counts.
  select count(distinct r.reporter_id)
    into v_flaggers
    from reports r
   where r.target_kind = 'segment_effort'
     and r.target_id = p_effort_id
     and r.reason = 'questionable_data'
     and r.status = 'pending'
     and (v_since is null or r.created_at >= v_since)
     and r.reporter_id is not null
     and (
       select count(*) from runs run
        where run.user_id = r.reporter_id
          and run.is_public = true
     ) >= 5;

  if v_flaggers >= private.segment_effort_flag_threshold() then
    perform set_config('threkir.effort_state_system', 'on', true);
    perform private.set_segment_effort_state(
      p_effort_id,
      'under_review',
      'This time is off the board while it is checked, because other runners questioned it.');
    perform set_config('threkir.effort_state_system', v_prev, true);
  end if;

  return v_report_id;
end;
$$;

revoke execute on function public.flag_segment_effort(uuid, text) from public, anon;
grant execute on function public.flag_segment_effort(uuid, text) to authenticated;
