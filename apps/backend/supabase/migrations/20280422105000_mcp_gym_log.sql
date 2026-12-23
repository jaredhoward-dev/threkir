-- A connected app logs a gym workout the runner says they did, and can take
-- back one it logged (issue #1684 P2.1, P2.2; decisions § 3201).
--
-- Behind its own switch, the `mcp_gym_log_write` row in private.feature_flags,
-- which no migration writes: seed.sql opens it for local stacks and CI,
-- prod_config.json keeps it off.
--
--   * public.mcp_log_gym_workout(payload): one finished workout with its sets,
--     in one transaction, always private. The rows are the ones the app's own
--     editor writes, so set_count, volume_kg, the lift records, the activities
--     view and the lift half of training load follow with nothing special here.
--     Loads come in the unit the payload names and are stored in kg. It takes
--     no title or notes, because the consent screen names neither; a workout
--     from a routine takes the routine's title, as the guided runner's does.
--     request_id is required: a repeat returns the first workout and spends
--     nothing, the same id with other content is refused. 30 a UTC day on the
--     shared rate_limits counter (mcp_gym_workout_create_day).
--   * private.clashing_gym_workout: the overlap rule. private.clashing_run's
--     (20280310110000), plus one case it does not have: the app's editor saves
--     no length, so a workout without one clashes when it starts inside the
--     new one or within 15 minutes of it. Runs are not looked at, since a warm-up
--     on the treadmill belongs inside a gym visit.
--   * public.mcp_undo_gym_workout(id): deletes a workout a connected app
--     logged, while it is still private and exactly as logged.
--     last_modified_at is part of "as logged": the app saves the workout row
--     and its sets in two requests, so between them only that stamp shows that
--     an edit has begun.
--
-- Errors carry the gym routine writes' SQLSTATEs: MCPV1 invalid payload, MCPN1
-- no such workout a connected app logged, MCPF1 writes off or session gone,
-- MCPP1 shared or edited since, MCPL1 the daily limit.
--
-- Lock: one new private table, functions and grants; no existing table is
-- altered (docs/backend/migration_locks.md).

-- ─────────────────────────── Switch ───────────────────────────

create or replace function private.mcp_gym_log_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_gym_log_write', auth.uid());
$$;

revoke execute on function private.mcp_gym_log_write_enabled() from public, anon, authenticated;

-- As 20280328100000, plus gym_log_write.
create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, private.feature_flag_on_for(n.flag, auth.uid()))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('goal_write', 'mcp_goal_write'),
      ('gym_log_write', 'mcp_gym_log_write'),
      ('gym_write', 'mcp_gym_write'),
      ('plan_write', 'mcp_plan_write'),
      ('training_write', 'mcp_training_write')
    ) as n(key, flag);
$$;

create or replace function private.mcp_gym_log_write_gate()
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
  if not private.mcp_gym_log_write_enabled() then
    raise exception 'Logging gym workouts from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('gym_log_write');
  return v_uid;
end;
$$;

revoke execute on function private.mcp_gym_log_write_gate() from public, anon, authenticated;

-- ─────────────────────────── What was logged ───────────────────────────

create table private.mcp_gym_workout_requests (
  user_id uuid not null references auth.users (id) on delete cascade,
  request_id text not null,
  payload_hash text not null,
  workout_id uuid references public.gym_workouts (id) on delete set null,
  -- private.gym_workout_content_hash as logged.
  content_hash text not null,
  created_at timestamptz not null default now(),
  primary key (user_id, request_id)
);

create index mcp_gym_workout_requests_workout_idx
  on private.mcp_gym_workout_requests (workout_id) where workout_id is not null;

comment on table private.mcp_gym_workout_requests is
  'The request_id of each gym workout a connected app logged, so a retry returns that workout and the undo knows an app logged it and whether it changed since. Kept while the workout exists; a row whose workout is gone goes after 30 days with the user''s next log.';

revoke all on private.mcp_gym_workout_requests from public, anon, authenticated;

-- set_count, volume_kg and exercise_key follow from the sets, and exercise_id
-- goes null by itself when a catalogue entry is deleted, so none of them says
-- that the runner edited anything.
create or replace function private.gym_workout_content_hash(p_workout_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(jsonb_strip_nulls(jsonb_build_object(
           'title', g.title,
           'notes', g.notes,
           'started_at', extract(epoch from g.started_at),
           'duration_s', g.duration_s,
           'is_public', g.is_public,
           'metadata', g.metadata,
           'last_modified_at', extract(epoch from g.last_modified_at),
           'sets', (
             select jsonb_agg(to_jsonb(s) - 'id' - 'workout_id' - 'exercise_key' - 'exercise_id'
                              order by s.set_index, s.id)
               from public.gym_sets s
              where s.workout_id = g.id)))::text, 'UTF8')), 'hex')
    from public.gym_workouts g
   where g.id = p_workout_id;
$$;

revoke execute on function private.gym_workout_content_hash(uuid) from public, anon, authenticated;

-- ─────────────────────────── Overlap ───────────────────────────

-- The day before bounds the read on (user_id, started_at): the longest workout
-- that can be logged here is a day.
create or replace function private.clashing_gym_workout(p_user uuid, p_start timestamptz, p_duration_s integer)
returns table (id uuid, in_progress boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.metadata ? 'gym_session_draft'
    from public.gym_workouts g
   cross join lateral (
     select abs(extract(epoch from g.started_at - p_start))::numeric as start_gap_s,
            extract(epoch from
              least(g.started_at + make_interval(secs => g.duration_s), p_start + make_interval(secs => p_duration_s))
              - greatest(g.started_at, p_start))::numeric as overlap_s
   ) o
   where g.user_id = p_user
     and g.started_at > p_start - interval '1 day'
     and g.started_at < p_start + make_interval(secs => p_duration_s) + interval '15 minutes'
     and case when coalesce(g.duration_s, 0) > 0
              then o.overlap_s * 2 >= least(g.duration_s, p_duration_s)
                   or (o.start_gap_s <= 900
                       and abs(g.duration_s - p_duration_s)::bigint * 5 <= greatest(g.duration_s, p_duration_s))
              else g.started_at >= p_start - interval '15 minutes'
         end
   order by o.start_gap_s, g.id
   limit 1;
$$;

revoke execute on function private.clashing_gym_workout(uuid, timestamptz, integer) from public, anon, authenticated;

-- ─────────────────────────── Log ───────────────────────────

-- payload: { request_id, started_at, duration_s, unit: 'kg' | 'lb', routine_id?,
--            exercises: [{ name, sets: [{ set_type?, reps?, load?, rpe?, duration_s? }] }] }
create or replace function public.mcp_log_gym_workout(payload jsonb)
returns table (id uuid, started_at timestamptz, set_count integer, volume_kg numeric, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_logs_a_day constant integer := 30;
  c_max_exercises constant integer := 30;
  c_max_sets constant integer := 20;
  c_max_workout_s constant integer := 86400;
  c_earliest_start constant timestamptz := '2000-01-01T00:00:00Z';
  c_lb_kg constant numeric := 0.45359237;
  v_uid uuid := private.mcp_gym_log_write_gate();
  v_request text;
  v_body jsonb;
  v_hash text;
  v_first_hash text;
  v_id uuid;
  v_started timestamptz;
  v_duration integer;
  v_unit text;
  v_routine uuid;
  v_title text;
  v_exercises jsonb;
  v_clash record;
  v_allowed boolean;
  v_retry integer;
  v_ex jsonb;
  v_set jsonb;
  v_ei integer := 0;
  v_si integer;
  v_index integer := 0;
  v_where text;
  v_set_where text;
  v_name text;
  v_exercise_id uuid;
  v_set_type text;
  v_reps integer;
  v_load numeric;
  v_rpe numeric;
  v_set_duration integer;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'workout: the workout must be an object' using errcode = 'MCPV1';
  end if;
  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID with every workout, and the same one only to retry a call whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_body := payload - 'request_id';
  v_hash := encode(sha256(convert_to(jsonb_strip_nulls(v_body)::text, 'UTF8')), 'hex');

  -- One log at a time per runner, so neither two calls with one request_id nor
  -- two with different ones can both pass the checks below.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || v_uid, 0));
  select q.payload_hash, q.workout_id into v_first_hash, v_id
    from private.mcp_gym_workout_requests q
   where q.user_id = v_uid and q.request_id = v_request;
  if found then
    if v_first_hash <> v_hash then
      raise exception 'this request_id already logged a different workout; send a new request_id for a new workout'
        using errcode = 'MCPV1';
    end if;
    if v_id is null then
      raise exception 'the workout this request_id logged has since been removed; send a new request_id to log it again'
        using errcode = 'MCPV1';
    end if;
    return query select g.id, g.started_at, g.set_count, g.volume_kg, true
      from public.gym_workouts g where g.id = v_id;
    return;
  end if;

  perform private.mcp_gym_known_fields(v_body, 'workout',
    array['started_at', 'duration_s', 'unit', 'routine_id', 'exercises']);

  if jsonb_typeof(v_body -> 'started_at') is distinct from 'string'
     or (v_body ->> 'started_at') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$' then
    raise exception 'workout: started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00'
      using errcode = 'MCPV1';
  end if;
  begin
    v_started := (v_body ->> 'started_at')::timestamptz;
  exception when others then
    raise exception 'workout: started_at is not a date and time' using errcode = 'MCPV1';
  end;
  v_duration := private.mcp_gym_number(v_body -> 'duration_s', 'workout', 'duration_s', 1, c_max_workout_s, true);
  if v_duration is null then
    raise exception 'workout: duration_s is required, the length of the whole workout in seconds' using errcode = 'MCPV1';
  end if;
  if v_started + make_interval(secs => v_duration) > now() then
    raise exception 'workout: it would end in the future; check started_at (when it started, not when it ended) and duration_s'
      using errcode = 'MCPV1';
  end if;
  if v_started < c_earliest_start then
    raise exception 'workout: started_at is before the year 2000; check the year' using errcode = 'MCPV1';
  end if;

  v_unit := v_body ->> 'unit';
  if jsonb_typeof(v_body -> 'unit') is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception 'workout: unit must be "kg" or "lb", the unit every load in it is given in' using errcode = 'MCPV1';
  end if;

  if v_body ? 'routine_id' and jsonb_typeof(v_body -> 'routine_id') <> 'null' then
    if jsonb_typeof(v_body -> 'routine_id') <> 'string'
       or (v_body ->> 'routine_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'workout: routine_id is not a routine id; take it from list_gym_routines' using errcode = 'MCPV1';
    end if;
    select r.id, r.title into v_routine, v_title
      from public.gym_routines r
     where r.id = (v_body ->> 'routine_id')::uuid and r.author_id = v_uid and r.club_id is null;
    if not found then
      raise exception 'workout: the runner has no gym routine with that routine_id; take it from list_gym_routines, or leave it out'
        using errcode = 'MCPV1';
    end if;
  end if;

  v_exercises := v_body -> 'exercises';
  if jsonb_typeof(v_exercises) is distinct from 'array'
     or jsonb_array_length(v_exercises) not between 1 and c_max_exercises then
    raise exception 'workout: exercises must be a list of 1 to % exercises', c_max_exercises using errcode = 'MCPV1';
  end if;

  select * into v_clash from private.clashing_gym_workout(v_uid, v_started, v_duration);
  if found then
    if v_clash.in_progress then
      raise exception 'a gym session the runner has not finished is already in Threkir at that time; they can finish or discard it there'
        using errcode = 'MCPV1';
    end if;
    raise exception 'a workout is already logged at that time (workout_id %), so this looks like the same one. If it really is a second workout, the runner can add it in Threkir.',
      v_clash.id using errcode = 'MCPV1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_gym_workout_create_day', c_logs_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can log at most % gym workouts a day; try again in %.',
      c_logs_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  insert into public.gym_workouts (user_id, title, started_at, duration_s, is_public, metadata, last_modified_at)
  values (v_uid, v_title, v_started, v_duration, false,
          case when v_routine is null then '{}'::jsonb else jsonb_build_object('routine_id', v_routine) end, now())
  returning gym_workouts.id into v_id;

  for v_ex in select e from jsonb_array_elements(v_exercises) e loop
    v_ei := v_ei + 1;
    v_where := 'exercise ' || v_ei;
    if jsonb_typeof(v_ex) <> 'object' then
      raise exception '%: must be an object', v_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_gym_known_fields(v_ex, v_where, array['name', 'sets']);
    v_name := private.mcp_plan_text(v_ex -> 'name', v_where, 'name', 120);
    if coalesce(public.normalise_exercise_name(v_name), '') = '' then
      raise exception '%: name is required', v_where using errcode = 'MCPV1';
    end if;
    if private.mcp_gym_text_has_load(v_name) then
      raise exception '%: "%" carries a load in its text; name the exercise alone and put the load on each set, so it counts in totals and records',
        v_where, left(v_name, 60) using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(v_ex -> 'sets') is distinct from 'array'
       or jsonb_array_length(v_ex -> 'sets') not between 1 and c_max_sets then
      raise exception '%: sets must be a list of 1 to % sets', v_where, c_max_sets using errcode = 'MCPV1';
    end if;

    -- The app's editor links a typed name to the catalogue; the runner's own
    -- entry comes before a shared one of the same name.
    select x.id into v_exercise_id
      from public.exercises x
     where x.name_key = public.normalise_exercise_name(v_name)
       and (x.author_id is null or x.author_id = v_uid)
     order by x.author_id nulls last
     limit 1;

    v_si := 0;
    for v_set in select s from jsonb_array_elements(v_ex -> 'sets') s loop
      v_si := v_si + 1;
      v_set_where := v_where || ', set ' || v_si;
      if jsonb_typeof(v_set) <> 'object' then
        raise exception '%: must be an object', v_set_where using errcode = 'MCPV1';
      end if;
      perform private.mcp_gym_known_fields(v_set, v_set_where, array['set_type', 'reps', 'load', 'rpe', 'duration_s']);
      v_set_type := coalesce(v_set ->> 'set_type', 'working');
      if (v_set ? 'set_type' and jsonb_typeof(v_set -> 'set_type') not in ('string', 'null'))
         or v_set_type not in ('warmup', 'working', 'dropset', 'amrap', 'failure', 'backoff') then
        raise exception '%: set_type must be warmup, working, dropset, amrap, failure or backoff', v_set_where
          using errcode = 'MCPV1';
      end if;
      v_reps := private.mcp_gym_number(v_set -> 'reps', v_set_where, 'reps', 1, 1000, true);
      v_load := private.mcp_gym_number(v_set -> 'load', v_set_where, 'load',
        0, case v_unit when 'lb' then 2200 else 1000 end, false);
      v_rpe := private.mcp_gym_number(v_set -> 'rpe', v_set_where, 'rpe', 1, 10, false);
      v_set_duration := private.mcp_gym_number(v_set -> 'duration_s', v_set_where, 'duration_s', 1, 14400, true);
      if v_reps is null and v_set_duration is null then
        raise exception '%: give the reps done, or duration_s for a timed set', v_set_where using errcode = 'MCPV1';
      end if;

      insert into public.gym_sets (
        workout_id, set_index, exercise_name, exercise_id, set_type, reps, weight_kg, rpe, duration_s)
      values (
        v_id, v_index, v_name, v_exercise_id, v_set_type, v_reps,
        round(case v_unit when 'lb' then v_load * c_lb_kg else v_load end, 2),
        round(v_rpe, 1), v_set_duration);
      v_index := v_index + 1;
    end loop;
  end loop;

  delete from private.mcp_gym_workout_requests q
   where q.user_id = v_uid and q.workout_id is null and q.created_at < now() - interval '30 days';
  insert into private.mcp_gym_workout_requests (user_id, request_id, payload_hash, workout_id, content_hash)
  values (v_uid, v_request, v_hash, v_id, private.gym_workout_content_hash(v_id));

  return query select g.id, g.started_at, g.set_count, g.volume_kg, false
    from public.gym_workouts g where g.id = v_id;
end;
$$;

-- ─────────────────────────── Undo ───────────────────────────

create or replace function public.mcp_undo_gym_workout(p_id uuid)
returns table (id uuid, started_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gym_log_write_gate();
  v_started timestamptz;
  v_public boolean;
  v_logged_hash text;
begin
  select g.started_at, g.is_public, q.content_hash
    into v_started, v_public, v_logged_hash
    from public.gym_workouts g
    join private.mcp_gym_workout_requests q on q.workout_id = g.id and q.user_id = v_uid
   where g.id = p_id and g.user_id = v_uid
     for update of g;
  if not found then
    raise exception 'No gym workout a connected app logged for you has that id; it may be removed already. Connected apps can remove only workouts they logged; the runner deletes others in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_public then
    raise exception 'The runner has shared this workout, so a connected app cannot remove it; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if v_logged_hash is distinct from private.gym_workout_content_hash(p_id) then
    raise exception 'This workout was edited since a connected app logged it, so removing it would lose the runner''s changes; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;

  delete from public.gym_workouts g where g.id = p_id;

  return query select p_id, v_started;
end;
$$;

revoke execute on function public.mcp_log_gym_workout(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_undo_gym_workout(uuid) from public, anon, authenticated;
grant execute on function public.mcp_log_gym_workout(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_undo_gym_workout(uuid) to mcp_connector, service_role;
