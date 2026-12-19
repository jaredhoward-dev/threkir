-- The Claude connector logs a manual run and moves a planned workout for its
-- own user (issue #1650 "Later: write tools", decisions § 3045).
--
-- The pattern is 20280220110000's (decisions § 3042): the `mcp_connector` role
-- keeps no table write privilege, and each write is one SECURITY DEFINER
-- function, EXECUTE for mcp_connector and service_role only, that checks
-- before touching a row:
--
--   * a user and a live grant session (private.mcp_session_live());
--   * the `mcp_training_write` feature flag. No migration writes the row, so
--     every environment starts closed; seed.sql opens it locally and in CI,
--     prod_config.json keeps it off until its sign-off;
--   * the row is the caller's own;
--   * the payload passes the rules the app's own form applies, each refused
--     with a message Claude can act on.
--
-- mcp_log_manual_run writes the row the web's createManualRun (data.ts) and
-- the phone's Add run screen write: source 'app', no track, no heart rate, no
-- provider id, metadata {manual_entry: true}, the activity type as the
-- column, and the visibility the runner's `privacy_default` names (public
-- only for an explicit 'public', followers for 'followers', otherwise owner
-- only; runs_normalize_audience keeps followers owner-only while audience
-- sharing is closed). Its bounds are the form's: a duration over 0 and under
-- MAX_RUN_DURATION_S (web validateManualDuration refuses a total >= 864000:
-- exactly 864000 s is the placeholder a repaired run carries, decisions
-- § 2464, so a run of that length would read as one), a start not in the
-- future, a distance over 0. A start must carry its offset (Z or +hh:mm), as
-- the handler already insists: a bare local time would be read in the
-- server's zone. Three the form asks about or does not check are
-- refused here, because Claude cannot answer the form's question: slower than
-- 1 km/h (SLOW_PACE_CONFIRM_S_PER_KM, almost always a figure in the wrong
-- unit), over 2000 km (no single activity this product records comes close;
-- it bounds a units slip in metres), and faster than any person has gone:
-- on foot (run, walk, hike, stroller) quicker than 90 s/km, 40 km/h, past the
-- 100 m world record's 9.58 s (95.8 s/km, World Athletics, Usain Bolt 2009),
-- the fastest average speed any distance's record holds; on a bike quicker
-- than 36 s/km, 100 km/h, well past the UCI hour record's 56.792 km (63.4 s/km,
-- Filippo Ganna 2022). Past either the distance or the time is in the wrong
-- unit, and the refusal says so.
--
-- An optional request_id makes a log idempotent: the run is stored with
-- external_id 'mcp:' || request_id, under the runs' existing unique
-- (user_id, external_id) index, and a call naming a request_id already logged
-- returns that run (repeated = true) instead of writing a second one or
-- spending a create. A transaction-scoped advisory lock on the user and the
-- request_id serialises two concurrent calls with the same id, so the second
-- reads the first's row rather than failing on the index.
--
-- It is an ordinary insert, so every trigger an app save fires runs: personal
-- records, achievements, the plan-workout matcher, route counts, the follower
-- notification for a public run (docs/backend/derived_state.md). The web's
-- createManualRun then asks recompute_challenge_completion for each joined,
-- unfinished challenge whose window holds the run (recomputeChallengesForRun),
-- which no trigger does; this function makes the same calls as the runner
-- (auth.uid() is the runner, so the function's own caller check passes), each
-- in its own block so a failed recompute never loses the run: the daily sweep
-- is the backstop, as it is for the web. Creates are capped at 30 a UTC day on
-- the shared rate_limits counter (mcp_manual_run_create_day), beside the
-- per-call budget of 20280220120000: a looping or prompt-injected client
-- could otherwise fill a history with a thousand invented runs a day, each
-- one moving the runner's totals, records and badges. A refusal raises, so
-- it rolls its own count back.
--
-- mcp_move_planned_workout is the app's "move to another day"
-- (move_plan_workout, 20270902000001, decisions § 2073), called after the
-- checks the app's day picker makes (plan_move.ts workoutMoveDays): the
-- workout stays in its plan week and inside the plan's dates, never moves
-- onto a day already past in the runner's time zone, a completed workout
-- keeps its day, and a day held by a completed workout or a race is not
-- offered. A day held by any other workout trades days with it, as the app
-- does. Skipping is not a rule of the picker (canDisplaceForMove asks only
-- "completed?" and "race?"), so a skipped workout moves, and a skipped
-- workout on the day asked for trades days, each keeping its skip, exactly as
-- in the app; the tool's description says so. Only the runner's own,
-- non-template, non-club plans.
--
-- SQLSTATEs (the class registered in web core/auth_errors.ts and mobile
-- auth_error.dart): MCPV1 invalid, MCPN1 not the caller's, MCPF1 off or the
-- grant's session gone, MCPL1 the daily create cap.
--
-- Lock: functions and grants only; no table is touched
-- (docs/backend/migration_locks.md).

-- ─────────────────────────── Flag ───────────────────────────

create or replace function private.mcp_training_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'mcp_training_write'),
    false
  );
$$;

revoke execute on function private.mcp_training_write_enabled() from public, anon, authenticated;
grant execute on function private.mcp_training_write_enabled() to service_role;

-- The handler reads the same flag for its tool list through
-- public.mcp_tool_flags() (key `training_write`), not a function of its own.

create or replace function private.mcp_training_write_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_training_write_enabled() then
    raise exception 'Changing your training from Claude is not switched on.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.mcp_training_write_gate() from public, anon, authenticated;

-- ─────────────────────────── Log a manual run ───────────────────────────

create or replace function public.mcp_log_manual_run(payload jsonb)
returns table (id uuid, started_at timestamptz, is_public boolean, followers_only boolean, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_creates_a_day constant integer := 30;
  c_max_duration_s constant integer := 864000;
  c_max_distance_m constant numeric := 2000000;
  c_slowest_s_per_km constant numeric := 3600;
  c_fastest_on_foot_s_per_km constant numeric := 90;
  c_fastest_cycle_s_per_km constant numeric := 36;
  v_uid uuid := private.mcp_training_write_gate();
  v_key text;
  v_request text;
  v_external text;
  v_fastest numeric;
  v_challenge uuid;
  v_activity text;
  v_started timestamptz;
  v_distance numeric;
  v_duration numeric;
  v_elevation numeric;
  v_pref text;
  v_public boolean;
  v_followers boolean;
  v_allowed boolean;
  v_retry integer;
  v_id uuid;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'The run must be an object.' using errcode = 'MCPV1';
  end if;
  for v_key in select jsonb_object_keys(payload) loop
    if v_key not in ('activity_type', 'started_at', 'distance_m', 'duration_s', 'elevation_gain_m', 'request_id') then
      raise exception 'A manual run has no field "%".', v_key using errcode = 'MCPV1';
    end if;
  end loop;

  if payload ? 'request_id' and jsonb_typeof(payload -> 'request_id') <> 'null' then
    if jsonb_typeof(payload -> 'request_id') <> 'string'
       or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
      raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID.' using errcode = 'MCPV1';
    end if;
    v_request := payload ->> 'request_id';
    v_external := 'mcp:' || v_request;
    perform pg_advisory_xact_lock(hashtextextended('mcp_log_manual_run:' || v_uid || ':' || v_request, 0));
    if exists (select 1 from public.runs r where r.user_id = v_uid and r.external_id = v_external) then
      return query
        select r.id, r.started_at, r.is_public, r.followers_only, true
          from public.runs r
         where r.user_id = v_uid and r.external_id = v_external;
      return;
    end if;
  end if;

  v_activity := coalesce(payload ->> 'activity_type', 'run');
  if v_activity not in ('run', 'walk', 'hike', 'cycle', 'stroller') then
    raise exception 'activity_type must be one of run, walk, hike, cycle or stroller.' using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'started_at') is distinct from 'string' then
    raise exception 'started_at is required, as a date and time with its offset.' using errcode = 'MCPV1';
  end if;
  begin
    v_started := (payload ->> 'started_at')::timestamptz;
  exception when others then
    raise exception 'started_at is not a date and time.' using errcode = 'MCPV1';
  end;
  if (payload ->> 'started_at') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?\s*(Z|z|[+-]\d{2}(:?\d{2})?)$' then
    raise exception 'started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.' using errcode = 'MCPV1';
  end if;
  if v_started > now() then
    raise exception 'started_at is in the future; only a run already done can be logged.' using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'distance_m') is distinct from 'number' then
    raise exception 'distance_m is required, in metres.' using errcode = 'MCPV1';
  end if;
  v_distance := (payload ->> 'distance_m')::numeric;
  if v_distance <= 0 then
    raise exception 'distance_m must be more than 0.' using errcode = 'MCPV1';
  end if;
  if v_distance > c_max_distance_m then
    raise exception 'distance_m is over % km; check it is in metres.', trunc(c_max_distance_m / 1000)::bigint using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'duration_s') is distinct from 'number' then
    raise exception 'duration_s is required, in seconds.' using errcode = 'MCPV1';
  end if;
  v_duration := (payload ->> 'duration_s')::numeric;
  if v_duration <> trunc(v_duration) or v_duration <= 0 then
    raise exception 'duration_s must be a whole number of seconds over 0.' using errcode = 'MCPV1';
  end if;
  if v_duration >= c_max_duration_s then
    raise exception 'duration_s must be under % hours (% s); no single activity is that long.',
      c_max_duration_s / 3600, c_max_duration_s using errcode = 'MCPV1';
  end if;
  if v_duration > v_distance / 1000 * c_slowest_s_per_km then
    raise exception 'That is slower than 1 km an hour; check the distance and the time. If it is right, add it in the Threkir app.'
      using errcode = 'MCPV1';
  end if;
  v_fastest := case when v_activity = 'cycle' then c_fastest_cycle_s_per_km else c_fastest_on_foot_s_per_km end;
  if v_duration < v_distance / 1000 * v_fastest then
    raise exception 'That is faster than % s a km, quicker than any world record for a %; the distance or the time is probably in the wrong unit. Send distance_m in metres and duration_s in seconds.',
      v_fastest, case when v_activity = 'cycle' then 'ride' else 'person on foot' end
      using errcode = 'MCPV1';
  end if;

  if payload ? 'elevation_gain_m' and jsonb_typeof(payload -> 'elevation_gain_m') <> 'null' then
    if jsonb_typeof(payload -> 'elevation_gain_m') <> 'number' then
      raise exception 'elevation_gain_m must be a number of metres.' using errcode = 'MCPV1';
    end if;
    v_elevation := (payload ->> 'elevation_gain_m')::numeric;
    if v_elevation < 0 or v_elevation > 20000 then
      raise exception 'elevation_gain_m must be between 0 and 20000 metres.' using errcode = 'MCPV1';
    end if;
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_manual_run_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Claude can log at most % runs a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  select s.prefs ->> 'privacy_default' into v_pref
    from public.user_settings s
   where s.user_id = v_uid;
  v_public := v_pref is not distinct from 'public';
  v_followers := v_pref is not distinct from 'followers';

  insert into public.runs (
    user_id, started_at, duration_s, distance_m, elevation_gain_m, source,
    activity_type, metadata, is_public, followers_only, external_id
  ) values (
    v_uid, v_started, v_duration::integer, v_distance, v_elevation, 'app',
    v_activity, jsonb_build_object('manual_entry', true), v_public, v_followers, v_external
  )
  returning runs.id into v_id;

  -- recomputeChallengesForRun's selection: my_active_challenges' window
  -- (started, and ended no more than 7 days ago), then
  -- challengesToRecomputeForRun's filter (a positive goal, not yet completed,
  -- the run's start inside [starts_at, ends_at)).
  for v_challenge in
    select c.id
      from public.challenge_participants pp
      join public.challenges c on c.id = pp.challenge_id
     where pp.user_id = v_uid
       and now() >= c.starts_at
       and now() < c.ends_at + interval '7 days'
       and pp.completed_at is null
       and c.goal_value > 0
       and v_started >= c.starts_at
       and v_started < c.ends_at
  loop
    begin
      perform public.recompute_challenge_completion(v_challenge, v_uid);
    exception when others then
      raise warning 'mcp_log_manual_run: challenge recompute failed (%)', sqlstate;
    end;
  end loop;

  return query
    select r.id, r.started_at, r.is_public, r.followers_only, false
      from public.runs r
     where r.id = v_id;
end;
$$;

-- ─────────────────────────── Move a planned workout ───────────────────────────

create or replace function public.mcp_move_planned_workout(p_workout_id uuid, p_new_date date)
returns table (workout_id uuid, from_date date, to_date date, swapped_workout_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_training_write_gate();
  v_week uuid;
  v_week_index integer;
  v_old date;
  v_done boolean;
  v_start date;
  v_end date;
  v_week_start date;
  v_week_end date;
  v_today date;
  v_occupant uuid;
  v_occupant_done boolean;
  v_occupant_kind text;
  v_swapped uuid;
begin
  if p_new_date is null then
    raise exception 'A new date is required.' using errcode = 'MCPV1';
  end if;

  select wo.week_id, w.week_index, wo.scheduled_date,
         (wo.completed_run_id is not null or wo.manually_completed),
         p.start_date, p.end_date
    into v_week, v_week_index, v_old, v_done, v_start, v_end
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
   where wo.id = p_workout_id
     and p.user_id = v_uid
     and not p.is_template
     and p.club_id is null
     for update of wo;
  if not found then
    raise exception 'No planned workout of yours has that id.' using errcode = 'MCPN1';
  end if;

  if v_old = p_new_date then
    return query select p_workout_id, v_old, v_old, null::uuid;
    return;
  end if;
  if v_done then
    raise exception 'That workout is done, so it keeps its day.' using errcode = 'MCPV1';
  end if;

  v_today := private.athlete_local_date(
    (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = v_uid),
    now()
  );
  if p_new_date < v_today then
    raise exception '% is already past; a workout can move only to today or later.', p_new_date using errcode = 'MCPV1';
  end if;

  v_week_start := v_start + v_week_index * 7;
  v_week_end := least(v_week_start + 6, v_end);
  if p_new_date < v_week_start or p_new_date > v_week_end then
    raise exception 'A workout moves only within its own plan week, % to %.', v_week_start, v_week_end
      using errcode = 'MCPV1';
  end if;

  select wo.id, (wo.completed_run_id is not null or wo.manually_completed), wo.kind::text
    into v_occupant, v_occupant_done, v_occupant_kind
    from public.plan_workouts wo
   where wo.week_id = v_week and wo.scheduled_date = p_new_date;
  if v_occupant is not null and v_occupant_done then
    raise exception 'The workout on % is done, so it keeps its day.', p_new_date using errcode = 'MCPV1';
  end if;
  if v_occupant is not null and v_occupant_kind = 'race' then
    raise exception 'A race is on %, so it keeps its day.', p_new_date using errcode = 'MCPV1';
  end if;

  v_swapped := public.move_plan_workout(p_workout_id, p_new_date);
  return query select p_workout_id, v_old, p_new_date, v_swapped;
end;
$$;

revoke execute on function public.mcp_log_manual_run(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_move_planned_workout(uuid, date) from public, anon, authenticated;
grant execute on function public.mcp_log_manual_run(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_move_planned_workout(uuid, date) to mcp_connector, service_role;
