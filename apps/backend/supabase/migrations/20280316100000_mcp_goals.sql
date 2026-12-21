-- The Claude connector reads and sets the runner's goals (issue #1672, B5 and
-- C5, decisions § 3119).
--
-- Goals live on the account (decisions § 3112): the weekly distance goal is
-- `user_settings.prefs.weekly_mileage_goal_m` and every other goal is
-- `prefs.run_goals`, keyed by goal id. The `mcp_connector` role holds no grant
-- on the settings bag, because a grant on `prefs` would hand over the whole
-- bag, health values included, so both directions go through one function
-- each:
--
--   * public.mcp_get_goals() returns those two keys, the two the replies
--     need to count a week (week_start_day, time_zone), and the goal of each
--     active or paused training plan the runner owns (goal event, distance,
--     target time, end date, and who wrote the plan; a name that mentions heart
--     rate is withheld, as get_training_plan withholds it). The plan's goal race and target time are read here but
--     not written: they are the plan's own fields, and the generator derived
--     every pace in the plan from them, so changing the target time alone
--     would leave a plan that no longer matches its goal. A new goal race or
--     time is a new or changed plan, which goes through the plan tools.
--
--   * public.mcp_set_goals(payload) changes the weekly distance goal and run
--     goals through merge_my_settings, the one writer the web and the phone
--     use, so the bag is merged goal by goal exactly as theirs is. A weekly
--     figure is set with `new_weekly_goal` when the runner has none (the
--     server's rule, which also keeps a held `weekly` entry's extras), and
--     replaced only when `expected_weekly_goal_m` names the figure the server
--     holds: Claude read it, the runner may have changed it in the app since,
--     and a stale figure must not overwrite theirs. The settings row is locked
--     first, so the check and the write see the same row.
--
-- The write checks, before touching a row: a user and a live grant session,
-- the `mcp_goal_write` flag (no migration writes the row: every environment
-- starts closed, seed.sql opens it locally and in CI, prod_config.json keeps
-- it off), a request_id, `runner_agreed` true (the runner said yes in the
-- chat; Threkir cannot verify it, which the owner accepted for a change that
-- can be undone), the shape the goal editors write, and 30 saves a UTC day on
-- the shared rate_limits counter. A refusal raises and rolls its count back.
--
-- A repeated request_id returns the first reply (`repeated` true) and writes
-- nothing; the same id with a different payload is refused. Replies are kept
-- one day in private.mcp_goal_writes, which holds no goal the bag does not
-- already hold and goes with the account.
--
-- Every reply carries `undo`: the payload that puts back each value the call
-- changed, to send with a new request_id after the runner agrees.
--
-- SQLSTATEs as 20280221110000: MCPV1 invalid, MCPF1 off or the session gone,
-- MCPL1 the daily cap.
--
-- Lock: one new private table (no rows, no other table touched) and function
-- DDL (docs/backend/migration_locks.md).

-- ─────────────────────────── Flag ───────────────────────────

create or replace function private.mcp_goal_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'mcp_goal_write'),
    false
  );
$$;

revoke execute on function private.mcp_goal_write_enabled() from public, anon, authenticated;
grant execute on function private.mcp_goal_write_enabled() to service_role;

create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, coalesce(f.enabled, false))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('goal_write', 'mcp_goal_write'),
      ('gym_write', 'mcp_gym_write'),
      ('plan_write', 'mcp_plan_write'),
      ('training_write', 'mcp_training_write')
    ) as n(key, flag)
    left join private.feature_flags f on f.name = n.flag;
$$;

-- ─────────────────────────── Read ───────────────────────────

-- A run goal as the connector shows it: a title that mentions heart rate is
-- withheld whole, as every other free text the connector reads is.
create or replace function private.mcp_screen_run_goal(p_goal jsonb)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p_goal) = 'object'
         and jsonb_typeof(p_goal -> 'title') = 'string'
         and private.mcp_mentions_heart_rate(p_goal ->> 'title')
    then p_goal || '{"title": null, "title_withheld": true}'::jsonb
    else p_goal
  end;
$$;

revoke execute on function private.mcp_screen_run_goal(jsonb) from public, anon, authenticated;

create or replace function public.mcp_get_goals()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_prefs jsonb;
  v_plans jsonb;
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;

  select s.prefs into v_prefs from public.user_settings s where s.user_id = v_uid;
  v_prefs := coalesce(v_prefs, '{}'::jsonb);

  select coalesce(jsonb_agg(jsonb_build_object(
           'plan_id', p.id,
           'name', case when not private.mcp_mentions_heart_rate(p.name) then p.name end,
           'goal_event', p.goal_event,
           'goal_distance_m', p.goal_distance_m,
           'goal_time_seconds', p.goal_time_seconds,
           'start_date', p.start_date,
           'end_date', p.end_date,
           'paused', p.status = 'paused' or p.paused_at is not null,
           'written_by', case
             when p.assigned_by_coach_id <> p.user_id then 'coach'
             when p.source_author_id <> p.user_id then 'library'
             when t.user_id <> p.user_id and t.club_id is not null then 'club_template'
             when t.user_id <> p.user_id then 'library'
             else 'runner'
           end
         ) order by p.end_date, p.id), '[]'::jsonb)
    into v_plans
    from public.training_plans p
    left join public.training_plans t on t.id = p.parent_template_id
   where p.user_id = v_uid
     and p.status in ('active', 'paused')
     and not p.is_template;

  return jsonb_build_object(
    'weekly_goal_m',
      case when jsonb_typeof(v_prefs -> 'weekly_mileage_goal_m') = 'number'
                and (v_prefs ->> 'weekly_mileage_goal_m')::numeric > 0
           then round((v_prefs ->> 'weekly_mileage_goal_m')::numeric) end,
    'run_goals',
      case when jsonb_typeof(v_prefs -> 'run_goals') = 'object'
           then (select coalesce(jsonb_object_agg(g.key, private.mcp_screen_run_goal(g.value)), '{}'::jsonb)
                   from jsonb_each(v_prefs -> 'run_goals') g)
           else '{}'::jsonb end,
    'week_start_day', v_prefs ->> 'week_start_day',
    'time_zone', v_prefs ->> 'time_zone',
    'plans', v_plans
  );
end;
$$;

revoke execute on function public.mcp_get_goals() from public, anon, authenticated;
grant execute on function public.mcp_get_goals() to mcp_connector, service_role;

-- ─────────────────────────── Write ───────────────────────────

create table private.mcp_goal_writes (
  user_id uuid not null references auth.users (id) on delete cascade,
  request_id text not null,
  payload_md5 text not null,
  reply jsonb not null,
  created_at timestamptz not null default now(),
  primary key (user_id, request_id)
);

revoke all on table private.mcp_goal_writes from public, anon, authenticated;

-- One run goal as the editors write it (run_goals.ts goalToEntry): a period,
-- an optional title, at least one positive target, nothing else. `weekly`
-- never carries a distance, which lives in weekly_mileage_goal_m. Returns the
-- refusal, or null when the goal is well formed.
create or replace function private.mcp_run_goal_problem(p_id text, p_goal jsonb)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_key text;
  v_targets integer := 0;
begin
  if p_id !~ '^[A-Za-z0-9_-]{1,64}$' then
    return format('A goal id is 1 to 64 letters, digits, - or _; "%s" is not.', left(p_id, 80));
  end if;
  if jsonb_typeof(p_goal) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_goal) is distinct from 'object' then
    return format('Goal "%s" must be an object, or null to remove it.', p_id);
  end if;
  for v_key in select jsonb_object_keys(p_goal) loop
    if v_key not in ('period', 'title', 'distance_m', 'time_s', 'pace_s_per_km', 'run_count') then
      return format('A goal has no field "%s".', v_key);
    end if;
  end loop;
  if p_goal ->> 'period' is null or p_goal ->> 'period' not in ('week', 'month')
     or jsonb_typeof(p_goal -> 'period') <> 'string' then
    return format('Goal "%s" needs "period": "week" or "month".', p_id);
  end if;
  if p_goal ? 'title' and (jsonb_typeof(p_goal -> 'title') <> 'string'
                           or length(btrim(p_goal ->> 'title')) = 0
                           or length(p_goal ->> 'title') > 80) then
    return format('Goal "%s": a title is 1 to 80 characters.', p_id);
  end if;
  if p_goal ? 'title' and private.mcp_mentions_heart_rate(p_goal ->> 'title') then
    return format('Goal "%s": a title may not mention heart rate; write the goal without it.', p_id);
  end if;
  if p_id = 'weekly' and p_goal ? 'distance_m' then
    return 'The weekly goal''s distance is weekly_goal_m, not run_goals.weekly.distance_m.';
  end if;
  if p_id = 'weekly' and p_goal ->> 'period' <> 'week' then
    return 'run_goals.weekly is a week goal.';
  end if;
  if p_goal ? 'distance_m' then
    if jsonb_typeof(p_goal -> 'distance_m') <> 'number'
       or (p_goal ->> 'distance_m')::numeric < 100
       or (p_goal ->> 'distance_m')::numeric > (case when p_goal ->> 'period' = 'week' then 804672 else 3218688 end) then
      return format('Goal "%s": distance_m is metres, from 100 to 500 miles a week or 2000 miles a month.', p_id);
    end if;
    v_targets := v_targets + 1;
  end if;
  if p_goal ? 'time_s' then
    if jsonb_typeof(p_goal -> 'time_s') <> 'number'
       or (p_goal ->> 'time_s')::numeric < 60
       or (p_goal ->> 'time_s')::numeric > (case when p_goal ->> 'period' = 'week' then 604800 else 2678400 end) then
      return format('Goal "%s": time_s is seconds, from 60 to the length of the period.', p_id);
    end if;
    v_targets := v_targets + 1;
  end if;
  if p_goal ? 'pace_s_per_km' then
    if jsonb_typeof(p_goal -> 'pace_s_per_km') <> 'number'
       or (p_goal ->> 'pace_s_per_km')::numeric < 120
       or (p_goal ->> 'pace_s_per_km')::numeric > 1800 then
      return format('Goal "%s": pace_s_per_km is seconds per kilometre, from 120 (2:00/km) to 1800 (30:00/km).', p_id);
    end if;
    v_targets := v_targets + 1;
  end if;
  if p_goal ? 'run_count' then
    if jsonb_typeof(p_goal -> 'run_count') <> 'number'
       or (p_goal ->> 'run_count')::numeric <> trunc((p_goal ->> 'run_count')::numeric)
       or (p_goal ->> 'run_count')::numeric < 1
       or (p_goal ->> 'run_count')::numeric > 100 then
      return format('Goal "%s": run_count is a whole number from 1 to 100.', p_id);
    end if;
    v_targets := v_targets + 1;
  end if;
  if v_targets = 0 then
    return format('Goal "%s" needs at least one of distance_m, time_s, pace_s_per_km or run_count.', p_id);
  end if;
  return null;
end;
$$;

revoke execute on function private.mcp_run_goal_problem(text, jsonb) from public, anon, authenticated;

create or replace function public.mcp_set_goals(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_saves_a_day constant integer := 30;
  c_goals_a_call constant integer := 10;
  c_goals_held constant integer := 30;
  c_max_weekly_m constant integer := 804672;
  v_uid uuid := auth.uid();
  v_key text;
  v_prev_md5 text;
  v_request text;
  v_md5 text;
  v_done jsonb;
  v_problem text;
  v_allowed boolean;
  v_retry integer;
  v_prefs jsonb;
  v_goals jsonb;
  v_held numeric;
  v_new numeric;
  v_expected numeric;
  v_weekly boolean := false;
  v_changes jsonb := '{}'::jsonb;
  v_run_goals jsonb;
  v_undo jsonb := '{}'::jsonb;
  v_undo_goals jsonb := '{}'::jsonb;
  v_goal_rows jsonb := '[]'::jsonb;
  v_after jsonb;
  v_after_goals jsonb;
  v_reply jsonb;
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_goal_write_enabled() then
    raise exception 'Changing your goals from Claude is not switched on.' using errcode = 'MCPF1';
  end if;

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'The change must be an object.' using errcode = 'MCPV1';
  end if;
  for v_key in select jsonb_object_keys(payload) loop
    if v_key not in ('request_id', 'runner_agreed', 'weekly_goal_m', 'expected_weekly_goal_m', 'run_goals') then
      raise exception 'A goal change has no field "%".', v_key using errcode = 'MCPV1';
    end if;
  end loop;

  if jsonb_typeof(payload -> 'request_id') is distinct from 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id is required: 8 to 64 letters, digits, - or _, such as a UUID.' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_md5 := md5((payload - 'request_id')::text);
  perform pg_advisory_xact_lock(hashtextextended('mcp_set_goals:' || v_uid || ':' || v_request, 0));
  select w.payload_md5, w.reply into v_prev_md5, v_done
    from private.mcp_goal_writes w
   where w.user_id = v_uid and w.request_id = v_request;
  if v_done is not null then
    if v_prev_md5 <> v_md5 then
      raise exception 'request_id % was already used for a different change; use a new one.', v_request
        using errcode = 'MCPV1';
    end if;
    return v_done || jsonb_build_object('repeated', true);
  end if;

  if (payload -> 'runner_agreed') is distinct from 'true'::jsonb then
    raise exception 'Show the runner the change and ask first; send runner_agreed: true only after they say yes.'
      using errcode = 'MCPV1';
  end if;
  if not (payload ? 'weekly_goal_m') and not (payload ? 'run_goals') then
    raise exception 'Nothing to change: send weekly_goal_m, run_goals or both.' using errcode = 'MCPV1';
  end if;

  if payload ? 'weekly_goal_m' then
    v_weekly := true;
    if jsonb_typeof(payload -> 'weekly_goal_m') = 'null' then
      v_new := null;
    elsif jsonb_typeof(payload -> 'weekly_goal_m') <> 'number'
          or (payload ->> 'weekly_goal_m')::numeric < 100
          or (payload ->> 'weekly_goal_m')::numeric > c_max_weekly_m then
      raise exception 'weekly_goal_m is metres a week, from 100 to % (500 miles), or null to remove the goal.', c_max_weekly_m
        using errcode = 'MCPV1';
    else
      v_new := round((payload ->> 'weekly_goal_m')::numeric);
    end if;
    if not (payload ? 'expected_weekly_goal_m') then
      raise exception 'expected_weekly_goal_m is required with weekly_goal_m: the weekly goal get_goals last returned, or null when there was none.'
        using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(payload -> 'expected_weekly_goal_m') = 'null' then
      v_expected := null;
    elsif jsonb_typeof(payload -> 'expected_weekly_goal_m') = 'number' then
      v_expected := round((payload ->> 'expected_weekly_goal_m')::numeric);
    else
      raise exception 'expected_weekly_goal_m is metres, or null.' using errcode = 'MCPV1';
    end if;
  elsif payload ? 'expected_weekly_goal_m' then
    raise exception 'expected_weekly_goal_m goes with weekly_goal_m.' using errcode = 'MCPV1';
  end if;

  if payload ? 'run_goals' then
    if jsonb_typeof(payload -> 'run_goals') <> 'object' then
      raise exception 'run_goals is an object of goal id to goal, or to null to remove one.' using errcode = 'MCPV1';
    end if;
    if (select count(*) from jsonb_object_keys(payload -> 'run_goals')) = 0 then
      raise exception 'run_goals names no goal.' using errcode = 'MCPV1';
    end if;
    if (select count(*) from jsonb_object_keys(payload -> 'run_goals')) > c_goals_a_call then
      raise exception 'At most % goals in one change.', c_goals_a_call using errcode = 'MCPV1';
    end if;
    for v_key in select jsonb_object_keys(payload -> 'run_goals') loop
      v_problem := private.mcp_run_goal_problem(v_key, payload -> 'run_goals' -> v_key);
      if v_problem is not null then
        raise exception '%', v_problem using errcode = 'MCPV1';
      end if;
    end loop;
    v_run_goals := payload -> 'run_goals';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_goal_write_day', c_saves_a_day, 86400) c;
  if not coalesce(v_allowed, false) then
    raise exception 'Goals can be changed from Claude % times a day; try again in % minutes.',
      c_saves_a_day, greatest(1, ceil(coalesce(v_retry, 60) / 60.0))
      using errcode = 'MCPL1';
  end if;

  select s.prefs into v_prefs from public.user_settings s where s.user_id = v_uid for update;
  v_prefs := coalesce(v_prefs, '{}'::jsonb);
  v_goals := case when jsonb_typeof(v_prefs -> 'run_goals') = 'object' then v_prefs -> 'run_goals' else '{}'::jsonb end;
  v_held := case when jsonb_typeof(v_prefs -> 'weekly_mileage_goal_m') = 'number'
                      and (v_prefs ->> 'weekly_mileage_goal_m')::numeric > 0
                 then round((v_prefs ->> 'weekly_mileage_goal_m')::numeric) end;

  if v_weekly then
    if v_expected is distinct from v_held then
      raise exception 'The weekly goal changed since you read it: it is now %. Read the goals again and ask the runner.',
        coalesce(v_held::text || ' m', 'not set') using errcode = 'MCPV1';
    end if;
    if v_new is distinct from v_held then
      v_undo := v_undo || jsonb_build_object('weekly_goal_m', v_held, 'expected_weekly_goal_m', v_new);
      if v_held is null then
        v_changes := v_changes || jsonb_build_object('new_weekly_goal', jsonb_build_object(
          'id', 'weekly',
          'distance_m', v_new,
          'entry', jsonb_build_object('period', 'week', 'distance_m', v_new),
          'extras', case
                      when v_run_goals ? 'weekly' then nullif(v_run_goals -> 'weekly', 'null'::jsonb)
                      when jsonb_typeof(v_goals -> 'weekly') = 'object' then v_goals -> 'weekly'
                    end,
          'if_taken', 'keep'));
      else
        v_changes := v_changes || jsonb_build_object('weekly_mileage_goal_m', v_new);
      end if;
    end if;
  end if;

  if v_run_goals is not null then
    for v_key in select jsonb_object_keys(v_run_goals) loop
      if private.mcp_screen_run_goal(v_goals -> v_key) is distinct from (v_goals -> v_key) then
        raise exception 'Goal "%" has a title Claude cannot see, so it can only be changed or removed in the Threkir app.', v_key
          using errcode = 'MCPV1';
      end if;
    end loop;
    for v_key in select jsonb_object_keys(v_run_goals) loop
      if (v_run_goals -> v_key) is distinct from coalesce(v_goals -> v_key, 'null'::jsonb) then
        v_undo_goals := v_undo_goals || jsonb_build_object(v_key, coalesce(v_goals -> v_key, 'null'::jsonb));
      end if;
    end loop;
    if v_undo_goals <> '{}'::jsonb then
      v_changes := v_changes || jsonb_build_object('run_goals', v_run_goals);
      v_undo := v_undo || jsonb_build_object('run_goals', v_undo_goals);
    end if;
  end if;

  if v_changes = '{}'::jsonb then
    v_after := v_prefs;
  else
    v_after := public.merge_my_settings(v_changes);
  end if;
  v_after_goals := case when jsonb_typeof(v_after -> 'run_goals') = 'object' then v_after -> 'run_goals' else '{}'::jsonb end;
  if (select count(*) from jsonb_object_keys(v_after_goals)) > c_goals_held then
    raise exception 'A runner can hold at most % goals; remove one first.', c_goals_held using errcode = 'MCPV1';
  end if;

  for v_key in select jsonb_object_keys(v_undo_goals) loop
    v_goal_rows := v_goal_rows || jsonb_build_object(
      'id', v_key,
      'before', v_goals -> v_key,
      'after', v_after_goals -> v_key);
  end loop;

  v_reply := jsonb_build_object(
    'changed', v_undo <> '{}'::jsonb,
    'weekly_goal_m_before', v_held,
    'weekly_goal_m',
      case when jsonb_typeof(v_after -> 'weekly_mileage_goal_m') = 'number'
                and (v_after ->> 'weekly_mileage_goal_m')::numeric > 0
           then round((v_after ->> 'weekly_mileage_goal_m')::numeric) end,
    'goals', v_goal_rows,
    'undo', case when v_undo = '{}'::jsonb then null else v_undo end,
    'repeated', false);

  delete from private.mcp_goal_writes w where w.user_id = v_uid and w.created_at < now() - interval '1 day';
  insert into private.mcp_goal_writes (user_id, request_id, payload_md5, reply)
  values (v_uid, v_request, v_md5, v_reply);

  return v_reply;
end;
$$;

revoke execute on function public.mcp_set_goals(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_set_goals(jsonb) to mcp_connector, service_role;
