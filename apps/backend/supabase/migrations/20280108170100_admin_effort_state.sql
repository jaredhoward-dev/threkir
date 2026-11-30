-- Admin exclude / restore of a catalogue effort, with a reason, an audit log,
-- revocation of what the effort alone earned, and a notice to the runner
-- (issue #1455 Phase 2, decisions § 2630; builds on § 2626).
--
-- 1. private.set_segment_effort_state(effort, state, reason) is the one writer
--    of a decision. It runs under the caller's session, so the existing log
--    trigger (private.log_segment_effort_state) records auth.uid() as
--    decided_by: the admin, through public.admin_set_segment_effort_state.
--    The reason is required for every decision. A restore writes the row's
--    state_reason as null (the runner's card reads it only for a non-ok
--    effort) and the reason goes on the log row the trigger just wrote.
--
-- 2. Awards follow the ok state. When an effort leaves ok (excluded or held
--    for review), the park badge tiers (park_courses, park_complete,
--    park_passport, park_months) and park_courses challenge badges it alone
--    earned are revoked: the tiers met and challenge values are read before
--    the state change (the effort still counts) and after it, and only an
--    award that was met before and is not met after is removed. An award the
--    remaining ok efforts still earn stays, and so does one that was no longer
--    met before (a course added to a park since): awards are durable
--    (20270719000002) and this revokes only what this one effort earned.
--    Challenges are scoped to those whose window holds the effort's run.
--    When an effort returns to ok, the restore trigger
--    (global_segment_efforts_award_restored) re-runs the insert path's award,
--    and this function also recomputes every park_courses challenge whose
--    window holds the run, ended ones included, so a revoked completion
--    comes back.
--
-- 3. Month notices: a sent 'park_course_month_closed' notice for the effort's
--    course and local month is set to the runner's best remaining ok time
--    that month, or deleted when no ok effort remains. The ledger row stays,
--    so the job never re-sends it. A restore updates an existing notice's
--    time; it does not re-create a deleted one (the runner gets the restore
--    notice instead).
--
-- 4. The runner's notice: 'effort_off_board' when the effort leaves ok,
--    'effort_back_on_board' when it returns (20280108170000). Moving between
--    excluded and under_review, or editing the reason, sends nothing.
--
-- 5. recompute_challenge_completion refused any authenticated caller who was
--    not the user, so the restore trigger's challenge award, firing inside an
--    admin's session, was refused and swallowed as a warning. An admin is now
--    allowed. Body otherwise byte-identical to 20280108154723.
--
-- 6. The admin reads: admin_segment_effort (the effort, its runner, course
--    and state) and admin_segment_effort_history (the log, with the
--    decider's name). Each hard-denies a non-admin, like the report RPCs.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only. recompute_challenge_completion keeps its signature, so
-- `create or replace` keeps its grants.

-- ─── 5. recompute_challenge_completion lets an admin drive another user ────

create or replace function recompute_challenge_completion(p_challenge_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_metric        text;
  v_activity_type text;
  v_goal          numeric;
  v_starts        timestamptz;
  v_ends          timestamptz;
  v_region        text;
  v_value         numeric;
begin
  -- auth.uid() is null for the cron sweep / service-role path. For an
  -- authenticated caller it must match the user whose completion is recomputed
  -- — no driving another user's badge / completed_at / notification — unless
  -- the caller is an admin deciding on an effort (decisions § 2630).
  if auth.uid() is not null and auth.uid() <> p_user_id
     and not private.is_admin(auth.uid()) then
    raise exception
      'recompute_challenge_completion: caller cannot recompute another user'
      using errcode = '42501';
  end if;

  select c.metric, c.activity_type, c.goal_value, c.starts_at, c.ends_at, c.park_region_code
    into v_metric, v_activity_type, v_goal, v_starts, v_ends, v_region
  from challenges c
  where c.id = p_challenge_id;

  if v_metric is null or v_goal is null then
    return;
  end if;

  if not exists (
    select 1 from challenge_participants pp
    where pp.challenge_id = p_challenge_id and pp.user_id = p_user_id
  ) then
    return;
  end if;

  -- Cheap pre-check: skips the aggregate for the already-awarded common case.
  -- NOT the dedupe — the badge insert below is.
  if exists (
    select 1 from challenge_badges b
    where b.challenge_id = p_challenge_id and b.user_id = p_user_id
  ) then
    return;
  end if;

  if v_metric = 'park_courses' then
    select count(distinct pc.id)::numeric
      into v_value
    from global_segment_efforts e
    join runs r
      on r.id = e.run_id
     and r.started_at >= v_starts
     and r.started_at < v_ends
     and r.is_dnf = false
     and (v_activity_type is null or r.activity_type = v_activity_type)
     and private.effort_counts_on_boards(e.run_id, e.state)
    join park_courses pc on pc.global_segment_id = e.global_segment_id and pc.status <> 'closed'
    join parks pk
      on pk.id = pc.park_id
     and pk.is_active
     and (v_region is null or pk.region_code = v_region)
    where e.user_id = p_user_id;
  else
    select coalesce(
      case v_metric
        when 'distance' then sum(r.distance_m)
        when 'duration' then sum(r.duration_s) filter (where private.run_duration_in_bound(r.duration_s))::numeric
        when 'vert' then sum(coalesce(r.elevation_gain_m, 0))
        when 'activity_count' then count(r.id)::numeric
        when 'streak_days' then count(distinct (r.started_at at time zone 'UTC')::date)::numeric
      end,
      0
    )
    into v_value
    from runs r
    where r.user_id = p_user_id
      and r.started_at >= v_starts
      and r.started_at < v_ends
      and r.is_dnf = false
      and (v_activity_type is null or r.activity_type = v_activity_type);
  end if;

  if v_value >= v_goal then
    insert into challenge_badges (user_id, challenge_id, metric, final_value)
    values (p_user_id, p_challenge_id, v_metric, v_value)
    on conflict (user_id, challenge_id) do nothing;

    -- The badge insert is the serialization point. On conflict it inserts no
    -- row and FOUND is false, so the caller that lost the race stops here
    -- rather than emitting a second `challenge_complete` for the same award.
    if not found then
      return;
    end if;

    update challenge_participants
    set completed_at = now()
    where challenge_id = p_challenge_id
      and user_id = p_user_id
      and completed_at is null;

    insert into notifications (user_id, kind, challenge_id)
    values (p_user_id, 'challenge_complete', p_challenge_id);
  end if;
end;
$$;

-- ─── the park_courses challenge value, the same count the awarder makes ────

create or replace function private.park_courses_challenge_value(p_challenge_id uuid, p_user_id uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select count(distinct pc.id)::numeric
  from challenges c
  join global_segment_efforts e on e.user_id = p_user_id
  join runs r
    on r.id = e.run_id
   and r.started_at >= c.starts_at
   and r.started_at < c.ends_at
   and r.is_dnf = false
   and (c.activity_type is null or r.activity_type = c.activity_type)
   and private.effort_counts_on_boards(e.run_id, e.state)
  join park_courses pc on pc.global_segment_id = e.global_segment_id and pc.status <> 'closed'
  join parks pk
    on pk.id = pc.park_id
   and pk.is_active
   and (c.park_region_code is null or pk.region_code = c.park_region_code)
  where c.id = p_challenge_id
    and c.metric = 'park_courses';
$$;

revoke execute on function private.park_courses_challenge_value(uuid, uuid) from public, anon, authenticated;

-- ─── 3. the month notice follows the remaining ok efforts ────────────────

create or replace function private.refresh_park_month_notices_for_effort(p_effort_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
begin
  for v_row in
    select n.id as notice_id,
           n.park_course_time_s as sent_s,
           -- greatest() skips a NULL, so the 1 s floor is applied only to a
           -- real minimum: with no ok effort left the answer must stay NULL.
           (select case when min(o.time_seconds) is null then null
                        else greatest(1, round(min(o.time_seconds)))::integer end
              from global_segment_efforts o
             where o.user_id = e.user_id
               and o.global_segment_id = e.global_segment_id
               and date_trunc('month', o.started_at at time zone p.timezone)::date = n.park_course_month
               and private.effort_counts_on_boards(o.run_id, o.state)) as best_s
      from global_segment_efforts e
      join park_courses pc on pc.global_segment_id = e.global_segment_id
      join parks p on p.id = pc.park_id
      join notifications n
        on n.user_id = e.user_id
       and n.kind = 'park_course_month_closed'
       and n.park_course_id = pc.id
       and n.park_course_month = date_trunc('month', e.started_at at time zone p.timezone)::date
     where e.id = p_effort_id
  loop
    if v_row.best_s is null then
      delete from notifications where id = v_row.notice_id;
    elsif v_row.best_s is distinct from v_row.sent_s then
      update notifications set park_course_time_s = v_row.best_s where id = v_row.notice_id;
    end if;
  end loop;
end;
$$;

revoke execute on function private.refresh_park_month_notices_for_effort(uuid) from public, anon, authenticated;

-- ─── 1, 2, 4. the one writer of a decision ───────────────────────────────

create or replace function private.set_segment_effort_state(
  p_effort_id uuid,
  p_state     text,
  p_reason    text
)
returns text
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_reason      text := btrim(coalesce(p_reason, ''));
  v_effort      global_segment_efforts%rowtype;
  v_run_start   timestamptz;
  v_leaves_ok   boolean;
  v_returns_ok  boolean;
  v_tiers_before text[] := '{}';
  v_challenges  jsonb := '[]'::jsonb;
  v_ch          jsonb;
  v_challenge   uuid;
begin
  if p_state is null or p_state not in ('ok', 'excluded', 'under_review') then
    raise exception 'set_segment_effort_state: invalid state %', p_state
      using errcode = '22023';
  end if;
  if length(v_reason) not between 1 and 500 then
    raise exception 'set_segment_effort_state: a reason of 1 to 500 characters is required'
      using errcode = '22023';
  end if;

  select * into v_effort
    from global_segment_efforts
   where id = p_effort_id
   for update;
  if not found then
    raise exception 'set_segment_effort_state: no effort %', p_effort_id
      using errcode = 'P0002';
  end if;

  if v_effort.state = p_state
     and (p_state = 'ok' or v_effort.state_reason is not distinct from v_reason) then
    return 'unchanged';
  end if;

  v_leaves_ok := v_effort.state = 'ok' and p_state <> 'ok';
  v_returns_ok := v_effort.state <> 'ok' and p_state = 'ok';
  select r.started_at into v_run_start from runs r where r.id = v_effort.run_id;

  if v_leaves_ok then
    perform pg_advisory_xact_lock(hashtext('achievements:' || v_effort.user_id::text));

    select coalesce(array_agg(m.badge_key || ':' || m.tier), '{}')
      into v_tiers_before
      from achievement_tiers_met(v_effort.user_id) m
     where m.badge_key in ('park_courses', 'park_complete', 'park_passport', 'park_months');

    select coalesce(jsonb_agg(jsonb_build_object(
             'id', c.id,
             'goal', c.goal_value,
             'value', private.park_courses_challenge_value(c.id, v_effort.user_id))), '[]'::jsonb)
      into v_challenges
      from challenges c
      join challenge_badges b on b.challenge_id = c.id and b.user_id = v_effort.user_id
     where c.metric = 'park_courses'
       and c.goal_value is not null
       and v_run_start >= c.starts_at
       and v_run_start < c.ends_at;
  end if;

  update global_segment_efforts
     set state = p_state,
         state_reason = case when p_state = 'ok' then null else v_reason end
   where id = p_effort_id;

  if p_state = 'ok' then
    update private.segment_effort_state_log
       set reason = v_reason
     where id = (select max(l.id) from private.segment_effort_state_log l where l.effort_id = p_effort_id);
  end if;

  if v_leaves_ok then
    delete from achievements a
     where a.user_id = v_effort.user_id
       and (a.badge_key || ':' || a.tier) = any (v_tiers_before)
       and not exists (
         select 1 from achievement_tiers_met(v_effort.user_id) m
          where m.badge_key = a.badge_key and m.tier = a.tier
       );

    for v_ch in select * from jsonb_array_elements(v_challenges)
    loop
      v_challenge := (v_ch ->> 'id')::uuid;
      if (v_ch ->> 'value')::numeric >= (v_ch ->> 'goal')::numeric
         and private.park_courses_challenge_value(v_challenge, v_effort.user_id) < (v_ch ->> 'goal')::numeric then
        delete from challenge_badges
         where challenge_id = v_challenge and user_id = v_effort.user_id;
        update challenge_participants
           set completed_at = null
         where challenge_id = v_challenge and user_id = v_effort.user_id;
      end if;
    end loop;
  end if;

  if v_returns_ok then
    for v_challenge in
      select c.id
        from challenges c
        join challenge_participants pp on pp.challenge_id = c.id and pp.user_id = v_effort.user_id
       where c.metric = 'park_courses'
         and c.goal_value is not null
         and v_run_start >= c.starts_at
         and v_run_start < c.ends_at
    loop
      perform recompute_challenge_completion(v_challenge, v_effort.user_id);
    end loop;
  end if;

  if v_leaves_ok or v_returns_ok then
    perform private.refresh_park_month_notices_for_effort(p_effort_id);

    insert into notifications (user_id, kind, run_id)
    values (
      v_effort.user_id,
      case when v_leaves_ok then 'effort_off_board' else 'effort_back_on_board' end,
      v_effort.run_id
    );
  end if;

  return p_state;
end;
$$;

revoke execute on function private.set_segment_effort_state(uuid, text, text) from public, anon, authenticated;

-- ─── the admin surface ───────────────────────────────────────────────────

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
  return private.set_segment_effort_state(p_effort_id, p_state, p_reason);
end;
$$;

revoke execute on function public.admin_set_segment_effort_state(uuid, text, text) from public, anon;
grant execute on function public.admin_set_segment_effort_state(uuid, text, text) to authenticated;

create or replace function public.admin_segment_effort(p_effort_id uuid)
returns table (
  effort_id         uuid,
  user_id           uuid,
  display_name      text,
  run_id            uuid,
  global_segment_id uuid,
  segment_name      text,
  time_seconds      double precision,
  started_at        timestamptz,
  state             text,
  state_reason      text
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_segment_effort: not authorized'
      using errcode = '42501';
  end if;

  return query
    select e.id, e.user_id, up.display_name, e.run_id, e.global_segment_id, gs.name,
           e.time_seconds::double precision, e.started_at, e.state, e.state_reason
      from global_segment_efforts e
      join global_segments gs on gs.id = e.global_segment_id
      left join user_profiles up on up.id = e.user_id
     where e.id = p_effort_id;
end;
$$;

revoke execute on function public.admin_segment_effort(uuid) from public, anon;
grant execute on function public.admin_segment_effort(uuid) to authenticated;

create or replace function public.admin_segment_effort_history(p_effort_id uuid)
returns table (
  id                bigint,
  old_state         text,
  new_state         text,
  reason            text,
  decided_by        uuid,
  decided_by_name   text,
  decided_at        timestamptz
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_segment_effort_history: not authorized'
      using errcode = '42501';
  end if;

  return query
    select l.id, l.old_state, l.new_state, l.reason, l.decided_by, up.display_name, l.decided_at
      from private.segment_effort_state_log l
      left join user_profiles up on up.id = l.decided_by
     where l.effort_id = p_effort_id
     order by l.decided_at desc, l.id desc;
end;
$$;

revoke execute on function public.admin_segment_effort_history(uuid) from public, anon;
grant execute on function public.admin_segment_effort_history(uuid) to authenticated;
