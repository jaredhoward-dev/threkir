-- recompute_challenge_completion: the admin exemption is limited to the
-- restore path (decisions § 2632, amending § 2630 / 20280108170100).
--
-- 20280108170100 let any admin caller recompute another user's challenge
-- completion, so the restore trigger's challenge award (fired inside the
-- admin's session by private.set_segment_effort_state) was not refused. That
-- also let an admin call the RPC directly for any user, outside the audited
-- decision path, with no log row and no reason.
--
-- 1. private.set_segment_effort_state sets the transaction-local
--    threkir.effort_state_restore to the effort's user id just before the
--    state update of a restore, and clears it after its own recompute loop.
--    Body otherwise as 20280108200000.
--
-- 2. recompute_challenge_completion lets an authenticated caller act for
--    another user only when that flag names the user AND the caller is an
--    admin. A direct call for another user, admin or not, is refused (42501)
--    as before 20280108170100. Body otherwise as 20280108170100.
--
-- A client cannot set the flag: it reaches the database only through
-- PostgREST, which exposes no set_config, and the admin check still applies
-- if it could.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only; both signatures are unchanged, so `create or replace`
-- keeps their grants and the triggers attached by earlier migrations.

-- ─── 2. the recompute honours an admin only on the restore path ──────────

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
  -- an admin is restoring that user's effort through
  -- private.set_segment_effort_state, which sets the flag to the runner's id
  -- for the span of its recompute (decisions § 2630, § 2632).
  if auth.uid() is not null and auth.uid() <> p_user_id
     -- coalesce: an unset flag reads NULL, and `not (NULL and true)` is NULL,
     -- which an IF treats as false and would let an admin through.
     and not coalesce(
       current_setting('threkir.effort_state_restore', true) = p_user_id::text
       and private.is_admin(auth.uid()),
       false
     ) then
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

-- ─── 1. the one writer of a decision sets the flag around a restore ──────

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
  v_reason      text := regexp_replace(coalesce(p_reason, ''), '^\s+|\s+$', '', 'g');
  v_effort      global_segment_efforts%rowtype;
  v_run_start   timestamptz;
  v_leaves_ok   boolean;
  v_returns_ok  boolean;
  v_revokes     boolean;
  v_tiers_before text[] := '{}';
  v_challenges  jsonb := '[]'::jsonb;
  v_ch          jsonb;
  v_challenge   uuid;
begin
  if p_state is null or p_state not in ('ok', 'excluded', 'under_review') then
    raise exception 'set_segment_effort_state: invalid state %', p_state
      using errcode = '22023';
  end if;
  if char_length(v_reason) not between 1 and 500 then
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
  v_revokes := p_state <> 'ok' and v_effort.state is distinct from p_state;
  select r.started_at into v_run_start from runs r where r.id = v_effort.run_id;

  if v_revokes then
    perform pg_advisory_xact_lock(hashtext('achievements:' || v_effort.user_id::text));

    -- An effort already off ok is counted as ok for the "before" reading.
    if v_effort.state <> 'ok' then
      perform set_config('threkir.effort_state_probe', 'on', true);
      update global_segment_efforts set state = 'ok' where id = p_effort_id;
    end if;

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

    if v_effort.state <> 'ok' then
      update global_segment_efforts
         set state = v_effort.state, state_reason = v_effort.state_reason
       where id = p_effort_id;
      perform set_config('threkir.effort_state_probe', '', true);
    end if;
  end if;

  -- A restore re-awards through recompute_challenge_completion, in the loop
  -- below and in the restore trigger this update fires. The flag lets those
  -- calls act for this runner under an admin's session, and only until the
  -- loop ends (decisions § 2632).
  if v_returns_ok then
    perform set_config('threkir.effort_state_restore', v_effort.user_id::text, true);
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

  if v_revokes then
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
    perform set_config('threkir.effort_state_restore', '', true);
  end if;

  if v_revokes or v_returns_ok then
    perform private.refresh_park_month_notices_for_effort(p_effort_id);
  end if;

  if v_leaves_ok or v_returns_ok then
    insert into notifications (user_id, kind, run_id)
    select v_effort.user_id,
           case when v_leaves_ok then 'effort_off_board' else 'effort_back_on_board' end,
           v_effort.run_id
     where not exists (
       select 1 from notifications n
        where n.user_id = v_effort.user_id
          and n.run_id = v_effort.run_id
          and n.kind = case when v_leaves_ok then 'effort_off_board' else 'effort_back_on_board' end
          and n.created_at = now()
     );
  end if;

  return p_state;
end;
$$;

revoke execute on function private.set_segment_effort_state(uuid, text, text) from public, anon, authenticated;
