-- A person decides a runner's "Ask for a review", the runner is told, and the
-- card shows where the appeal stands (issue #1455, decisions § 2669; amends
-- § 2635 / 20280110120000).
--
-- 1. appeal_segment_effort: the note is optional (0 to 500 characters after
--    trimming); the time's own reason is already in front of the admin. A
--    second call while an appeal is pending returns that appeal's id instead
--    of an error, so a double tap or a retry after a lost response files one
--    row. A time whose last appeal was decided and that has seen no decision
--    since answers 22023 (hint 'appeal_reviewed'): the runner asks once per
--    decision, not until the answer changes. Owner only, signed in, the
--    shared 'create_report' rate limit, as before.
--
-- 2. public.admin_decide_segment_effort_appeal(effort, restore, reason) is the
--    admin's answer. Restore puts the time back on the boards through
--    private.set_segment_effort_state (which logs it against the admin and
--    sends 'effort_back_on_board'). Keep leaves it off: an under-review time
--    becomes excluded and an excluded one takes the new reason, through the
--    same writer, and the runner gets 'effort_off_board' again, whose copy
--    sends them to the run, where the card now says the time was reviewed and
--    why. Either way the pending appeal is closed ('reviewed' for a restore,
--    'dismissed' for a keep), with the reason as its resolution. Admin only.
--
--    Restore is accepted on a time already back on the board (a system path
--    put it back while the appeal waited) and only closes the appeal.
--
-- 2b. No other admin path closes or bypasses a pending appeal, so the runner
--    is always told. resolve_target_reports leaves 'appeal' reports alone, as
--    it leaves organiser disputes (body otherwise 20271202000003's), and
--    admin_set_segment_effort_state refuses while the effort's owner has an
--    appeal pending (22023, hint 'appeal_pending'): the admin answers it with
--    the decision above. The system writers (flag threshold, outlier check,
--    track rewrite hold) call private.set_segment_effort_state directly and
--    are unaffected; a decision of theirs is newer than the appeal, which the
--    admin then still answers.
--
-- 3. public.admin_segment_effort_appeal(effort): the pending appeal's id, note
--    and date, for the admin effort panel. Admin only.
--
-- 4. run_park_course_times returns `appeal_status`: 'pending' while the
--    owner's appeal waits, 'reviewed' once it was decided and no decision on
--    the time has been made since (the card then reads the time's current
--    reason as the "because"), else null. It is read by
--    private.segment_effort_appeal_status, which answers only for the
--    caller's own time (the state log it compares against is private); the
--    function stays security invoker and owner-only, so nobody else ever sees
--    an appeal. The return type changes, so it is dropped and re-created with
--    its grants. Otherwise 20280111100000's body unchanged.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only: no table lock, no scan.

-- ─── shared: the caller's last appeal on their time, and whether it stands ─

create or replace function private.segment_effort_appeal_status(p_effort_id uuid)
returns text
language sql
stable
security definer
set search_path = public, private
as $$
  select case
           when a.status = 'pending' then 'pending'
           when not exists (
             select 1 from private.segment_effort_state_log l
              where l.effort_id = p_effort_id
                and l.decided_at > coalesce(a.reviewed_at, a.created_at)
           ) then 'reviewed'
         end
    from (
      select r.status, r.reviewed_at, r.created_at
        from reports r
       where r.target_kind = 'segment_effort'
         and r.target_id = p_effort_id
         and r.reason = 'appeal'
         and r.reporter_id = (select auth.uid())
         and exists (select 1 from global_segment_efforts e
                      where e.id = p_effort_id and e.user_id = (select auth.uid()))
       order by (r.status = 'pending') desc, r.created_at desc
       limit 1
    ) a;
$$;

-- Granted to authenticated because run_park_course_times (security invoker)
-- calls it; it answers only about the caller's own time and their own appeal,
-- and null for anyone else's.
revoke execute on function private.segment_effort_appeal_status(uuid) from public, anon;
grant execute on function private.segment_effort_appeal_status(uuid) to authenticated, service_role;

comment on function private.segment_effort_appeal_status(uuid) is
  'The caller''s appeal on their own catalogue effort: pending, reviewed (decided, and no state decision since), or null. Decisions § 2669.';

-- ─── 1. filing an appeal ──────────────────────────────────────────────────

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

  if length(v_notes) > 500 then
    raise exception 'appeal_segment_effort: the note is at most 500 characters'
      using errcode = '22023';
  end if;

  -- The row lock serializes two appeals on one time, so the pending check
  -- below sees the other's row.
  select * into v_effort
    from global_segment_efforts
   where id = p_effort_id
   for update;

  if not found or v_effort.user_id is distinct from v_owner then
    raise exception 'appeal_segment_effort: time not found'
      using errcode = 'P0002';
  end if;

  if v_effort.state not in ('excluded', 'under_review') then
    raise exception 'appeal_segment_effort: only a time off the board can be appealed'
      using errcode = '22023';
  end if;

  select r.id into v_report_id
    from reports r
   where r.reporter_id = v_owner
     and r.target_kind = 'segment_effort'
     and r.target_id = p_effort_id
     and r.status = 'pending';
  if found then
    return v_report_id;
  end if;

  if private.segment_effort_appeal_status(p_effort_id) = 'reviewed' then
    raise exception 'appeal_segment_effort: this time was already reviewed'
      using errcode = '22023', hint = 'appeal_reviewed';
  end if;

  perform enforce_create_rate_limit('create_report', v_owner, 10, 3600);

  insert into reports (reporter_id, target_kind, target_id, reason, notes)
  values (v_owner, 'segment_effort', p_effort_id, 'appeal', nullif(v_notes, ''))
  returning id into v_report_id;

  return v_report_id;
end;
$$;

revoke execute on function public.appeal_segment_effort(uuid, text) from public, anon;
grant execute on function public.appeal_segment_effort(uuid, text) to authenticated;

-- ─── 2. the admin's decision ─────────────────────────────────────────────

create or replace function public.admin_decide_segment_effort_appeal(
  p_effort_id uuid,
  p_restore   boolean,
  p_reason    text
)
returns text
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_admin   uuid := (select auth.uid());
  v_reason  text := regexp_replace(coalesce(p_reason, ''), '^\s+|\s+$', '', 'g');
  v_effort  global_segment_efforts%rowtype;
  v_appeal  uuid;
begin
  if not private.is_admin(v_admin) then
    raise exception 'admin_decide_segment_effort_appeal: not authorized'
      using errcode = '42501';
  end if;
  if p_restore is null then
    raise exception 'admin_decide_segment_effort_appeal: restore or keep is required'
      using errcode = '22023';
  end if;
  if char_length(v_reason) not between 1 and 500 then
    raise exception 'admin_decide_segment_effort_appeal: a reason of 1 to 500 characters is required'
      using errcode = '22023';
  end if;

  select * into v_effort
    from global_segment_efforts
   where id = p_effort_id
   for update;
  if not found then
    raise exception 'admin_decide_segment_effort_appeal: no effort %', p_effort_id
      using errcode = 'P0002';
  end if;

  select r.id into v_appeal
    from reports r
   where r.target_kind = 'segment_effort'
     and r.target_id = p_effort_id
     and r.reason = 'appeal'
     and r.reporter_id = v_effort.user_id
     and r.status = 'pending'
   for update;
  if not found then
    raise exception 'admin_decide_segment_effort_appeal: no pending appeal on this time'
      using errcode = 'P0002';
  end if;

  -- A time a system path put back while the appeal waited can still be
  -- answered with a restore (the runner was told by that path); keeping off a
  -- time that is on the board is not a decision this can make.
  if v_effort.state = 'ok' and not p_restore then
    raise exception 'admin_decide_segment_effort_appeal: the time is already on the board'
      using errcode = '22023';
  end if;

  if p_restore then
    if v_effort.state <> 'ok' then
      perform private.set_segment_effort_state(p_effort_id, 'ok', v_reason);
    end if;
  else
    perform private.set_segment_effort_state(p_effort_id, 'excluded', v_reason);
    insert into notifications (user_id, kind, run_id)
    values (v_effort.user_id, 'effort_off_board', v_effort.run_id);
  end if;

  update reports
     set status = case when p_restore then 'reviewed' else 'dismissed' end,
         reviewed_at = now(),
         reviewed_by = v_admin,
         resolution = v_reason
   where id = v_appeal;

  return case when p_restore then 'ok' else 'excluded' end;
end;
$$;

revoke execute on function public.admin_decide_segment_effort_appeal(uuid, boolean, text) from public, anon;
grant execute on function public.admin_decide_segment_effort_appeal(uuid, boolean, text) to authenticated;

-- ─── 2b. no silent close: the generic paths leave an appeal to its decision ─

create or replace function resolve_target_reports(
  p_target_kind text,
  p_target_id   uuid,
  p_status      text,
  p_resolution  text default null
)
returns integer
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_admin uuid := auth.uid();
  v_count integer;
begin
  if not private.is_admin(v_admin) then
    raise exception 'resolve_target_reports: not authorized'
      using errcode = '42501';
  end if;

  if p_status not in ('reviewed', 'dismissed') then
    raise exception 'resolve_target_reports: invalid status %', p_status
      using errcode = '22023';
  end if;

  -- An appeal is closed only by admin_decide_segment_effort_appeal, which
  -- decides the time and tells the runner (decisions § 2669).
  update reports
    set status      = p_status,
        resolution  = p_resolution,
        reviewed_by = v_admin,
        reviewed_at = now()
  where target_kind = p_target_kind
    and target_id = p_target_id
    and status = 'pending'
    and reason not in ('organiser_dispute', 'appeal');

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function resolve_target_reports(text, uuid, text, text) from public, anon;
grant execute on function resolve_target_reports(text, uuid, text, text) to authenticated;

create or replace function public.admin_set_segment_effort_state(
  p_effort_id uuid,
  p_state     text,
  p_reason    text
)
returns text
language plpgsql
security definer
set search_path = public, private
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_set_segment_effort_state: not authorized'
      using errcode = '42501';
  end if;
  if exists (
    select 1
      from reports r
      join global_segment_efforts e on e.id = r.target_id
     where r.target_kind = 'segment_effort'
       and r.target_id = p_effort_id
       and r.reason = 'appeal'
       and r.reporter_id = e.user_id
       and r.status = 'pending'
  ) then
    raise exception 'admin_set_segment_effort_state: the runner''s appeal is pending; answer it instead'
      using errcode = '22023', hint = 'appeal_pending';
  end if;
  return private.set_segment_effort_state(p_effort_id, p_state, p_reason);
end;
$$;

revoke execute on function public.admin_set_segment_effort_state(uuid, text, text) from public, anon;
grant execute on function public.admin_set_segment_effort_state(uuid, text, text) to authenticated;

-- ─── 3. the admin panel's read ───────────────────────────────────────────

create or replace function public.admin_segment_effort_appeal(p_effort_id uuid)
returns table (
  report_id  uuid,
  notes      text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_segment_effort_appeal: not authorized'
      using errcode = '42501';
  end if;

  return query
    select r.id, r.notes, r.created_at
      from reports r
      join global_segment_efforts e on e.id = r.target_id
     where r.target_kind = 'segment_effort'
       and r.target_id = p_effort_id
       and r.reason = 'appeal'
       and r.reporter_id = e.user_id
       and r.status = 'pending';
end;
$$;

revoke execute on function public.admin_segment_effort_appeal(uuid) from public, anon;
grant execute on function public.admin_segment_effort_appeal(uuid) to authenticated;

-- ─── 4. the runner's card reads the appeal's state ───────────────────────

drop function public.run_park_course_times(uuid);

create function public.run_park_course_times(p_run_id uuid)
returns table (
  effort_id uuid,
  global_segment_id uuid,
  course_name text,
  course_slug text,
  park_name text,
  park_slug text,
  region_code text,
  time_seconds integer,
  started_at timestamptz,
  season integer,
  season_rank integer,
  month integer,
  month_rank integer,
  state text,
  state_reason text,
  counts_on_boards boolean,
  appeal_status text
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    e.id,
    e.global_segment_id,
    gs.name,
    pc.slug,
    pk.name,
    pk.slug,
    pk.region_code,
    round(e.time_seconds)::integer,
    e.started_at,
    s.season,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, verified, ord)
      where l.effort_id = e.id
    ),
    s.month,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season, s.month)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, verified, ord)
      where l.effort_id = e.id
    ),
    e.state,
    e.state_reason,
    private.effort_counts_on_boards(e.run_id, e.state),
    case when e.state <> 'ok' then private.segment_effort_appeal_status(e.id) end
  from public.global_segment_efforts e
  join public.park_courses pc on pc.global_segment_id = e.global_segment_id
  join public.parks pk on pk.id = pc.park_id
  join public.global_segments gs on gs.id = e.global_segment_id
  cross join lateral (
    select
      extract(year from (e.started_at at time zone pk.timezone))::integer as season,
      extract(month from (e.started_at at time zone pk.timezone))::integer as month
  ) s
  where e.run_id = p_run_id
    and e.user_id = (select auth.uid())
  order by e.started_at, gs.name;
$$;

revoke execute on function public.run_park_course_times(uuid) from public, anon;
grant execute on function public.run_park_course_times(uuid) to authenticated, service_role;
