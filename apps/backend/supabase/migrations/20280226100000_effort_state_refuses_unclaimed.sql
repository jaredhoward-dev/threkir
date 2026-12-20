-- Moderation refuses an unclaimed time (decisions § 3103).
--
-- 20280225100000 added `unclaimed`: a time on a park course the run did not
-- choose, visible to its owner only and counted nowhere until the owner adds
-- it with claim_park_course_effort. private.set_segment_effort_state, the one
-- writer of an effort decision, still took one. Its "before" reading counts an
-- effort that is off `ok` as `ok`, so it moved the unclaimed time to `ok` and
-- back, and the state log trigger recorded the way back as a decision on a
-- time nobody had decided anything about. A later restore to `ok` then
-- rewrote the reason on the newest log row of that effort, which was that
-- stray row or an unrelated earlier one.
--
-- The writer now refuses an unclaimed effort with 55000 (hint `unclaimed`)
-- straight after it locks the row: before the probe, before any write, so the
-- state, the reason and the log are untouched. An `ok` target is refused too,
-- which keeps claim_park_course_effort the only way onto the board.
-- admin_set_segment_effort_state reaches the effort only through this
-- function, so it refuses the same way and is not redefined. Every automated
-- caller (the rewritten-track hold, the signal-quality hold, the decision
-- tombstone, the flag threshold) already acts on an `ok` effort only. Body
-- otherwise as 20280130120000.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only; the signature is unchanged, so `create or replace` keeps
-- the grants, and the revoke below restates the live ones.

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

  if v_effort.state = 'unclaimed' then
    raise exception 'set_segment_effort_state: effort % is unclaimed; there is nothing to decide until its runner adds it to the board', p_effort_id
      using errcode = '55000', hint = 'unclaimed';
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
     where c.metric in ('park_courses', 'parks')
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
  -- loop ends (decisions § 2633).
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
       where c.metric in ('park_courses', 'parks')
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
