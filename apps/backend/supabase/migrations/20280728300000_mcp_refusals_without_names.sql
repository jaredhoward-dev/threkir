-- A refusal the connector passes on holds no name (issue #1684 P6.3,
-- decisions § 3561). The Edge Function hands an MCP* refusal to the assistant
-- word for word, so a name inside one reads as the connector's own words.
-- Three refusals quoted one: the movement of a session plan, which a club's
-- author may have written, and the exercise name a call had just sent. Each
-- now says where the problem is and leaves the name out.
--
-- Replaced, each from its latest definition with only the raise changed:
-- public.mcp_log_session (20280604100000),
-- private.mcp_gym_routine_payload_exercises (20280624100000) and
-- private.mcp_gym_payload_sets (20280430100000). create or replace keeps each
-- function's owner and grants; search_path is set in each definition.
--
-- Lock: functions only, no table is touched (docs/backend/migration_locks.md).
-- refusal_text_guard.test.ts fails the PR when a refusal echoes text again.

set local lock_timeout = '5s';

-- The session log (20280604100000). The refusal named the movement, a text the plan's author wrote.
create or replace function public.mcp_log_session(payload jsonb)
returns table (
  id uuid, started_at timestamptz, adherence text, completed_steps integer, total_steps integer,
  set_count integer, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_logs_a_day constant integer := 30;
  c_max_session_s constant integer := 86400;
  c_max_entries constant integer := 300;
  v_uid uuid := private.mcp_gym_log_write_gate();
  v_request text;
  v_body jsonb;
  v_hash text;
  v_first_hash text;
  v_id uuid;
  v_started timestamptz;
  v_duration integer;
  v_plan uuid;
  v_title text;
  v_discipline text;
  v_entry jsonb;
  v_n integer := 0;
  v_item record;
  v_done integer;
  v_skipped integer;
  v_seen uuid[] := '{}';
  v_results jsonb := '[]'::jsonb;
  v_sets jsonb := '[]'::jsonb;
  v_total integer;
  v_completed integer := 0;
  v_adherence text;
  v_clash record;
  v_allowed boolean;
  v_retry integer;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'session: the session must be an object' using errcode = 'MCPV1';
  end if;
  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID with every session, and the same one only to retry a call whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_body := payload - 'request_id';
  v_hash := encode(sha256(convert_to(jsonb_strip_nulls(v_body)::text, 'UTF8')), 'hex');

  -- The gym log's own lock: a session and a workout cannot both pass the
  -- overlap check for the same hour.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || v_uid, 0));
  select q.payload_hash, q.workout_id into v_first_hash, v_id
    from private.mcp_gym_workout_requests q
   where q.user_id = v_uid and q.request_id = v_request;
  if found then
    if v_first_hash <> v_hash then
      raise exception 'this request_id already logged something else; send a new request_id for a new session'
        using errcode = 'MCPV1';
    end if;
    if v_id is null then
      raise exception 'the session this request_id logged has since been removed; send a new request_id to log it again'
        using errcode = 'MCPV1';
    end if;
    return query
      select g.id, g.started_at, g.metadata ->> 'session_adherence',
             (select count(*)::integer
                from jsonb_array_elements(g.metadata -> 'session_step_results') r
               where r ->> 'status' = 'completed' and r ->> 'kind' <> 'rest'),
             null::integer, g.set_count, true
        from public.gym_workouts g where g.id = v_id;
    return;
  end if;

  perform private.mcp_gym_known_fields(v_body, 'session', array['plan_id', 'started_at', 'duration_s', 'steps']);

  v_started := private.mcp_gym_started_at(v_body -> 'started_at');
  v_duration := private.mcp_gym_number(v_body -> 'duration_s', 'session', 'duration_s', 1, c_max_session_s, true);
  if v_duration is null then
    raise exception 'session: duration_s is required, the length of the whole session in seconds' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_check_time(v_started, v_duration);

  if jsonb_typeof(v_body -> 'plan_id') is distinct from 'string'
     or (v_body ->> 'plan_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'session: plan_id is required, the plan the runner followed, from list_session_plans' using errcode = 'MCPV1';
  end if;
  select p.id, p.title, nullif(btrim(p.discipline), '') into v_plan, v_title, v_discipline
    from public.session_plans p
   where p.id = (v_body ->> 'plan_id')::uuid and p.author_id = v_uid;
  if not found then
    raise exception 'The runner has no session plan of their own with that plan_id; take it from list_session_plans. A session followed on a club''s plan is logged in Threkir.'
      using errcode = 'MCPN1';
  end if;

  select coalesce(sum(c.steps), 0)::integer into v_total from private.session_plan_counted_items(v_plan) c;
  if v_total = 0 then
    raise exception 'session: this plan has no movements to follow, so there is nothing to log' using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(v_body -> 'steps') is distinct from 'array' or jsonb_array_length(v_body -> 'steps') = 0 then
    raise exception 'session: steps is required, one entry for each item of the plan the runner reached' using errcode = 'MCPV1';
  end if;
  if jsonb_array_length(v_body -> 'steps') > c_max_entries then
    raise exception 'session: steps has more than % entries', c_max_entries using errcode = 'MCPV1';
  end if;

  for v_entry in select e from jsonb_array_elements(v_body -> 'steps') e loop
    v_n := v_n + 1;
    if jsonb_typeof(v_entry) <> 'object' then
      raise exception 'session: steps[%] must be an object', v_n using errcode = 'MCPV1';
    end if;
    perform private.mcp_gym_known_fields(v_entry, format('steps[%s]', v_n), array['item_id', 'completed', 'skipped']);
    if jsonb_typeof(v_entry -> 'item_id') is distinct from 'string'
       or (v_entry ->> 'item_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'session: steps[%].item_id is not an item id; take it from get_session_plan', v_n using errcode = 'MCPV1';
    end if;
    select * into v_item from private.session_plan_counted_items(v_plan) c where c.item_id = (v_entry ->> 'item_id')::uuid;
    if not found then
      raise exception 'session: steps[%].item_id is not a movement of this plan (a rest is never listed); read the plan again with get_session_plan', v_n
        using errcode = 'MCPV1';
    end if;
    if v_item.item_id = any (v_seen) then
      raise exception 'session: steps[%] repeats an item; give each item one entry with its counts', v_n using errcode = 'MCPV1';
    end if;
    v_seen := v_seen || v_item.item_id;
    v_done := private.mcp_gym_number(v_entry -> 'completed', format('steps[%s]', v_n), 'completed', 0, v_item.steps, true);
    v_skipped := coalesce(
      private.mcp_gym_number(v_entry -> 'skipped', format('steps[%s]', v_n), 'skipped', 0, v_item.steps, true), 0);
    if v_done is null then
      raise exception 'session: steps[%].completed is required, how many of the item''s % step(s) the runner did', v_n, v_item.steps
        using errcode = 'MCPV1';
    end if;
    if v_done + v_skipped = 0 or v_done + v_skipped > v_item.steps then
      raise exception 'session: steps[%] must count between 1 and % step(s) in completed and skipped together: that item is done % time(s) in this plan, rounds, repeats and sides counted',
        v_n, v_item.steps, v_item.steps using errcode = 'MCPV1';
    end if;
    v_completed := v_completed + v_done;
    v_results := v_results || jsonb_build_object(
      'ord', v_item.ord, 'item_id', v_item.item_id, 'movement_name', v_item.movement_name, 'kind', v_item.kind,
      'duration_s', v_item.duration_s, 'reps', v_item.reps, 'completed', v_done, 'skipped', v_skipped);
  end loop;

  if v_completed = 0 then
    raise exception 'session: no step was done, so there is no session to log' using errcode = 'MCPV1';
  end if;
  v_completed := least(v_completed, v_total);
  v_adherence := case when v_completed * 5 >= v_total * 4 then 'completed' else 'partial' end;

  select coalesce(jsonb_agg(jsonb_build_object(
             'exercise', e ->> 'movement_name', 'set_type', 'working',
             'reps', e -> 'reps', 'duration_s', e -> 'duration_s') order by (e ->> 'ord')::bigint, n), '[]'::jsonb)
    into v_sets
    from jsonb_array_elements(v_results) e
   cross join lateral generate_series(1, (e ->> 'completed')::integer) n;

  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'item_id', e ->> 'item_id', 'movement_name', e ->> 'movement_name', 'kind', e ->> 'kind',
             'target_duration_s', e -> 'duration_s',
             'status', case when n <= (e ->> 'completed')::integer then 'completed' else 'skipped' end))
           order by (e ->> 'ord')::bigint, n), '[]'::jsonb)
    into v_results
    from jsonb_array_elements(v_results) e
   cross join lateral generate_series(1, (e ->> 'completed')::integer + (e ->> 'skipped')::integer) n;

  select * into v_clash from private.clashing_gym_workout(v_uid, v_started, v_duration);
  if found then
    if v_clash.in_progress then
      raise exception 'a gym session the runner has not finished is already in Threkir at that time; they can finish or discard it there'
        using errcode = 'MCPV1';
    end if;
    raise exception 'a workout or session is already logged at that time (workout_id %), so this looks like the same one. If it really is a second one, the runner can add it in Threkir.',
      v_clash.id using errcode = 'MCPV1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_gym_workout_create_day', c_logs_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can log at most % gym workouts and sessions a day; try again in %.',
      c_logs_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  insert into public.gym_workouts (user_id, title, started_at, duration_s, is_public, metadata, last_modified_at)
  values (v_uid, coalesce(v_discipline, nullif(btrim(v_title), '')), v_started, v_duration, false,
          jsonb_strip_nulls(jsonb_build_object(
            'session_plan_id', v_plan, 'session_step_results', v_results,
            'session_adherence', v_adherence, 'session_discipline', v_discipline)), now())
  returning gym_workouts.id into v_id;

  perform private.insert_gym_sets(v_id, v_uid, v_sets);

  delete from private.mcp_gym_workout_requests q
   where q.user_id = v_uid and q.workout_id is null and q.created_at < now() - interval '30 days';
  insert into private.mcp_gym_workout_requests (user_id, request_id, payload_hash, workout_id, content_hash)
  values (v_uid, v_request, v_hash, v_id, private.gym_workout_content_hash(v_id));

  return query select g.id, g.started_at, v_adherence, v_completed, v_total, g.set_count, false
    from public.gym_workouts g where g.id = v_id;
end;
$$;

-- The routine validator (20280624100000). The refusal quoted the exercise name it was sent.
create or replace function private.mcp_gym_routine_payload_exercises(
  p_exercises jsonb,
  p_unit      jsonb,
  p_where     text default 'change'
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_max_exercises constant integer := 30;
  c_max_sets constant integer := 20;
  c_lb_kg constant numeric := 0.45359237;
  v_unit text := p_unit #>> '{}';
  v_out jsonb := '[]'::jsonb;
  v_sets jsonb;
  v_ex jsonb;
  v_set jsonb;
  v_ei integer := 0;
  v_si integer;
  v_where text;
  v_set_where text;
  v_name text;
  v_modality text;
  v_ex_notes text;
  v_set_type text;
  v_reps integer;
  v_reps_max integer;
  v_load numeric;
  v_pct numeric;
  v_rpe numeric;
  v_rest integer;
  v_duration integer;
  v_distance numeric;
begin
  if jsonb_typeof(p_unit) is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception '%: unit must be "kg" or "lb", the unit every load in % is given in',
      p_where, case p_where when 'routine' then 'it' else 'exercises' end using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(p_exercises) is distinct from 'array'
     or jsonb_array_length(p_exercises) not between 1 and c_max_exercises then
    raise exception '%: exercises must be a list of 1 to % exercises', p_where, c_max_exercises using errcode = 'MCPV1';
  end if;

  for v_ex in select e from jsonb_array_elements(p_exercises) e loop
    v_ei := v_ei + 1;
    v_where := 'exercise ' || v_ei;
    if jsonb_typeof(v_ex) <> 'object' then
      raise exception '%: must be an object', v_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_gym_known_fields(v_ex, v_where, array['name', 'modality', 'notes', 'sets']);
    v_name := private.mcp_plan_text(v_ex -> 'name', v_where, 'name', 120);
    if v_name is null then
      raise exception '%: name is required', v_where using errcode = 'MCPV1';
    end if;
    v_ex_notes := private.mcp_plan_text(v_ex -> 'notes', v_where, 'notes', 500);
    if private.mcp_gym_text_has_load(v_name) or private.mcp_gym_text_has_load(v_ex_notes) then
      raise exception '%: the name or notes carry a load in their text; name the exercise alone and put the load on each set (load and unit, or percent_1rm), so the runner can log against it',
        v_where using errcode = 'MCPV1';
    end if;
    v_modality := coalesce(v_ex ->> 'modality', 'weight_reps');
    if (v_ex ? 'modality' and jsonb_typeof(v_ex -> 'modality') not in ('string', 'null'))
       or v_modality not in ('weight_reps', 'bodyweight_reps', 'time', 'distance') then
      raise exception '%: modality must be weight_reps, bodyweight_reps, time or distance', v_where using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(v_ex -> 'sets') is distinct from 'array'
       or jsonb_array_length(v_ex -> 'sets') not between 1 and c_max_sets then
      raise exception '%: sets must be a list of 1 to % sets', v_where, c_max_sets using errcode = 'MCPV1';
    end if;

    v_sets := '[]'::jsonb;
    v_si := 0;
    for v_set in select s from jsonb_array_elements(v_ex -> 'sets') s loop
      v_si := v_si + 1;
      v_set_where := v_where || ', set ' || v_si;
      if jsonb_typeof(v_set) <> 'object' then
        raise exception '%: must be an object', v_set_where using errcode = 'MCPV1';
      end if;
      perform private.mcp_gym_known_fields(v_set, v_set_where,
        array['set_type', 'reps', 'reps_max', 'load', 'percent_1rm', 'rpe', 'rest_s', 'duration_s', 'distance_m']);
      v_set_type := coalesce(v_set ->> 'set_type', 'working');
      if (v_set ? 'set_type' and jsonb_typeof(v_set -> 'set_type') not in ('string', 'null'))
         or v_set_type not in ('warmup', 'working', 'dropset', 'amrap', 'failure', 'backoff') then
        raise exception '%: set_type must be warmup, working, dropset, amrap, failure or backoff', v_set_where
          using errcode = 'MCPV1';
      end if;
      v_reps := private.mcp_gym_number(v_set -> 'reps', v_set_where, 'reps', 1, 100, true);
      v_reps_max := private.mcp_gym_number(v_set -> 'reps_max', v_set_where, 'reps_max', 1, 100, true);
      v_load := private.mcp_gym_number(v_set -> 'load', v_set_where, 'load',
        0, case v_unit when 'lb' then 2200 else 1000 end, false);
      v_pct := private.mcp_gym_number(v_set -> 'percent_1rm', v_set_where, 'percent_1rm', 1, 120, false);
      v_rpe := private.mcp_gym_number(v_set -> 'rpe', v_set_where, 'rpe', 1, 10, false);
      v_rest := private.mcp_gym_number(v_set -> 'rest_s', v_set_where, 'rest_s', 0, 3600, true);
      v_duration := private.mcp_gym_number(v_set -> 'duration_s', v_set_where, 'duration_s', 1, 14400, true);
      v_distance := private.mcp_gym_number(v_set -> 'distance_m', v_set_where, 'distance_m', 1, 100000, false);

      if v_reps_max is not null and (v_reps is null or v_reps_max < v_reps) then
        raise exception '%: reps_max needs reps, and must be at least reps', v_set_where using errcode = 'MCPV1';
      end if;
      if v_load is not null and v_pct is not null then
        raise exception '%: give load or percent_1rm, not both', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality <> 'weight_reps' and (v_load is not null or v_pct is not null) then
        raise exception '%: a % exercise takes no load; use modality weight_reps for a loaded lift', v_set_where, v_modality
          using errcode = 'MCPV1';
      end if;
      if v_modality in ('weight_reps', 'bodyweight_reps') and v_reps is null and v_set_type not in ('amrap', 'failure') then
        raise exception '%: reps is required (or set_type amrap or failure)', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality = 'time' and v_duration is null then
        raise exception '%: a time exercise needs duration_s', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality = 'distance' and v_distance is null then
        raise exception '%: a distance exercise needs distance_m', v_set_where using errcode = 'MCPV1';
      end if;

      v_sets := v_sets || jsonb_build_object(
        'set_type', v_set_type, 'target_reps_min', v_reps, 'target_reps_max', coalesce(v_reps_max, v_reps),
        'target_weight_kg', round(case v_unit when 'lb' then v_load * c_lb_kg else v_load end, 2),
        'target_percent_1rm', v_pct, 'target_rpe', round(v_rpe, 1), 'rest_s', v_rest,
        'target_duration_s', v_duration, 'target_distance_m', round(v_distance, 2));
    end loop;
    v_out := v_out || jsonb_build_object('exercise_name', v_name, 'modality', v_modality, 'notes', v_ex_notes, 'sets', v_sets);
  end loop;
  return v_out;
end;
$$;

-- The workout sets validator (20280430100000). The refusal quoted the exercise name it was sent.
create or replace function private.mcp_gym_payload_sets(p_exercises jsonb, p_unit jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  c_max_exercises constant integer := 30;
  c_max_sets constant integer := 20;
  c_lb_kg constant numeric := 0.45359237;
  v_unit text := p_unit #>> '{}';
  v_sets jsonb := '[]'::jsonb;
  v_ex jsonb;
  v_set jsonb;
  v_ei integer := 0;
  v_si integer;
  v_where text;
  v_set_where text;
  v_name text;
  v_set_type text;
  v_reps integer;
  v_load numeric;
  v_rpe numeric;
  v_set_duration integer;
begin
  if jsonb_typeof(p_unit) is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception 'workout: unit must be "kg" or "lb", the unit every load in it is given in' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(p_exercises) is distinct from 'array'
     or jsonb_array_length(p_exercises) not between 1 and c_max_exercises then
    raise exception 'workout: exercises must be a list of 1 to % exercises', c_max_exercises using errcode = 'MCPV1';
  end if;

  for v_ex in select e from jsonb_array_elements(p_exercises) e loop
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
      raise exception '%: the name carries a load in its text; name the exercise alone and put the load on each set, so it counts in totals and records',
        v_where using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(v_ex -> 'sets') is distinct from 'array'
       or jsonb_array_length(v_ex -> 'sets') not between 1 and c_max_sets then
      raise exception '%: sets must be a list of 1 to % sets', v_where, c_max_sets using errcode = 'MCPV1';
    end if;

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
      v_sets := v_sets || jsonb_build_object(
        'exercise', v_name, 'set_type', v_set_type, 'reps', v_reps,
        'weight_kg', round(case v_unit when 'lb' then v_load * c_lb_kg else v_load end, 2),
        'rpe', round(v_rpe, 1), 'duration_s', v_set_duration);
    end loop;
  end loop;
  return v_sets;
end;
$$;
