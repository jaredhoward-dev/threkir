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
-- sharing is closed). Its bounds are the form's: a duration over 0 and at
-- most MAX_RUN_DURATION_S (864000, runs_duration_s_max_check), a start not in
-- the future, a distance over 0. Two the form asks about rather than refuses
-- are refused here, because Claude cannot answer the form's question: slower
-- than 1 km/h (SLOW_PACE_CONFIRM_S_PER_KM, almost always a figure in the wrong
-- unit) and over 2000 km (no single activity this product records comes
-- close; it bounds a units slip in metres). It is an ordinary insert, so every
-- trigger an app save fires runs: personal records, achievements, the
-- plan-workout matcher, route counts, the follower notification for a public
-- run (docs/backend/derived_state.md). Creates are capped at 30 a UTC day on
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
-- does. A skipped workout is refused too: moving it would leave the skip on
-- the new day, and the runner unskips it in the app. Only the runner's own,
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

-- The handler asks this before it registers the training write tools.
create or replace function public.mcp_training_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.mcp_training_write_enabled();
$$;

revoke execute on function public.mcp_training_write_enabled() from public, anon, authenticated;
grant execute on function public.mcp_training_write_enabled() to mcp_connector, service_role;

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
returns table (id uuid, started_at timestamptz, is_public boolean, followers_only boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_creates_a_day constant integer := 30;
  c_max_duration_s constant integer := 864000;
  c_max_distance_m constant numeric := 2000000;
  c_slowest_s_per_km constant numeric := 3600;
  v_uid uuid := private.mcp_training_write_gate();
  v_key text;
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
    if v_key not in ('activity_type', 'started_at', 'distance_m', 'duration_s', 'elevation_gain_m') then
      raise exception 'A manual run has no field "%".', v_key using errcode = 'MCPV1';
    end if;
  end loop;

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
    raise exception 'distance_m is over % km; check it is in metres.', c_max_distance_m / 1000 using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'duration_s') is distinct from 'number' then
    raise exception 'duration_s is required, in seconds.' using errcode = 'MCPV1';
  end if;
  v_duration := (payload ->> 'duration_s')::numeric;
  if v_duration <> trunc(v_duration) or v_duration <= 0 then
    raise exception 'duration_s must be a whole number of seconds over 0.' using errcode = 'MCPV1';
  end if;
  if v_duration > c_max_duration_s then
    raise exception 'duration_s is over % hours, longer than any single activity.', c_max_duration_s / 3600 using errcode = 'MCPV1';
  end if;
  if v_duration > v_distance / 1000 * c_slowest_s_per_km then
    raise exception 'That is slower than 1 km an hour; check the distance and the time. If it is right, add it in the Threkir app.'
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
    activity_type, metadata, is_public, followers_only
  ) values (
    v_uid, v_started, v_duration::integer, v_distance, v_elevation, 'app',
    v_activity, jsonb_build_object('manual_entry', true), v_public, v_followers
  )
  returning runs.id into v_id;

  return query
    select r.id, r.started_at, r.is_public, r.followers_only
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
  v_skipped boolean;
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
         wo.skipped_at is not null,
         p.start_date, p.end_date
    into v_week, v_week_index, v_old, v_done, v_skipped, v_start, v_end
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
  if v_skipped then
    raise exception 'That workout is skipped; unskip it in Threkir before moving it.' using errcode = 'MCPV1';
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
