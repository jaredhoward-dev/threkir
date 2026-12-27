-- One set of checks for the exercises of a gym routine a connected app sends
-- (decisions § 3382). public.mcp_create_gym_routine and
-- private.mcp_gym_routine_payload_exercises (the change request, 20280603100000)
-- each held them; the create now calls the helper.
--
-- Every error text is the one each caller gave before. The helper takes the
-- word its two whole-list refusals start with ("change" or "routine"), so its
-- signature changes and the two-argument form is dropped: left in place, a
-- two-argument call would be ambiguous. Its caller names it from plpgsql, which
-- resolves the call when it runs.
--
-- One order moves. The create checked each exercise after its daily and total
-- limits and now checks them first, so an app that is over a limit AND sends a
-- bad exercise hears about the exercise. Either refusal undoes the whole call.
--
-- Bodies: the helper from 20280603100000, the create from 20280327100000.
-- Lock: function DDL only (docs/backend/migration_locks.md).

drop function private.mcp_gym_routine_payload_exercises(jsonb, jsonb);

create function private.mcp_gym_routine_payload_exercises(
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
      raise exception '%: "%" carries a load in its text; name the exercise alone and put the load on each set (load and unit, or percent_1rm), so the runner can log against it',
        v_where, left(v_name, 60) using errcode = 'MCPV1';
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

revoke execute on function private.mcp_gym_routine_payload_exercises(jsonb, jsonb, text)
  from public, anon, authenticated, service_role;

create or replace function public.mcp_create_gym_routine(payload jsonb)
returns table (id uuid, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_routines constant integer := 200;
  c_creates_a_day constant integer := 30;
  v_uid uuid := private.mcp_gym_write_gate();
  v_request text;
  v_body jsonb;
  v_hash text;
  v_first_hash text;
  v_id uuid;
  v_allowed boolean;
  v_retry integer;
  v_title text;
  v_notes text;
  v_exercises jsonb;
  v_ex jsonb;
  v_position integer;
  v_ex_id uuid;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'routine: the routine must be an object' using errcode = 'MCPV1';
  end if;
  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID with every create, and the same one only to retry a create whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_body := payload - 'request_id';
  v_hash := encode(sha256(convert_to(jsonb_strip_nulls(v_body)::text, 'UTF8')), 'hex');

  perform pg_advisory_xact_lock(hashtextextended('mcp_create_gym_routine:' || v_uid || ':' || v_request, 0));
  select q.payload_hash, q.routine_id into v_first_hash, v_id
    from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.request_id = v_request;
  if found then
    if v_first_hash <> v_hash then
      raise exception 'this request_id already created a different routine; send a new request_id for a new routine'
        using errcode = 'MCPV1';
    end if;
    if v_id is null then
      raise exception 'the routine this request_id created has since been deleted; send a new request_id to create it again'
        using errcode = 'MCPV1';
    end if;
    return query select v_id, true;
    return;
  end if;

  perform private.mcp_gym_known_fields(v_body, 'routine', array['title', 'notes', 'unit', 'exercises']);
  v_title := private.mcp_plan_text(v_body -> 'title', 'routine', 'title', 120);
  if v_title is null then
    raise exception 'routine: title is required' using errcode = 'MCPV1';
  end if;
  v_notes := private.mcp_plan_text(v_body -> 'notes', 'routine', 'notes', 1000);
  if private.mcp_gym_text_has_load(v_title) or private.mcp_gym_text_has_load(v_notes) then
    raise exception 'routine: the title and notes must not carry a load; put each load on its set (load and unit, or percent_1rm)'
      using errcode = 'MCPV1';
  end if;
  v_exercises := private.mcp_gym_routine_payload_exercises(v_body -> 'exercises', v_body -> 'unit', 'routine');

  -- The counter first: its row lock holds a second create by the same user
  -- until this one commits, so the count below sees it. A refusal raises and
  -- rolls the count back.
  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_gym_routine_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can create at most % gym routines a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;
  if (select count(*) from public.gym_routines r
       where r.author_id = v_uid and r.club_id is null) >= c_max_routines then
    raise exception 'You already have % personal gym routines, the most a connected app can create routines beside; delete some in Threkir before a connected app creates another.',
      c_max_routines using errcode = 'MCPL1';
  end if;

  insert into public.gym_routines (author_id, title, notes, exercise_count, last_modified_at)
  values (v_uid, v_title, v_notes, jsonb_array_length(v_exercises), now())
  returning gym_routines.id into v_id;

  for v_ex, v_position in
    select n.value, (n.ordinality - 1)::integer
      from jsonb_array_elements(v_exercises) with ordinality n
     order by n.ordinality
  loop
    insert into public.gym_routine_exercises (routine_id, exercise_name, exercise_key, position, modality, notes)
    values (v_id, v_ex ->> 'exercise_name', public.normalise_exercise_name(v_ex ->> 'exercise_name'), v_position,
            v_ex ->> 'modality', v_ex ->> 'notes')
    returning gym_routine_exercises.id into v_ex_id;
    insert into public.gym_routine_sets (
      routine_exercise_id, set_index, set_type, target_reps_min, target_reps_max,
      target_weight_kg, target_percent_1rm, target_rpe, rest_s, target_duration_s, target_distance_m)
    select v_ex_id, (s.ordinality - 1)::integer, s.value ->> 'set_type',
           (s.value ->> 'target_reps_min')::integer, (s.value ->> 'target_reps_max')::integer,
           (s.value ->> 'target_weight_kg')::numeric, (s.value ->> 'target_percent_1rm')::numeric,
           (s.value ->> 'target_rpe')::numeric, (s.value ->> 'rest_s')::integer,
           (s.value ->> 'target_duration_s')::integer, (s.value ->> 'target_distance_m')::numeric
      from jsonb_array_elements(v_ex -> 'sets') with ordinality s
     order by s.ordinality;
  end loop;

  delete from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.routine_id is null and q.created_at < now() - interval '30 days';
  insert into private.mcp_gym_routine_requests (user_id, request_id, payload_hash, routine_id, content_hash)
  values (v_uid, v_request, v_hash, v_id, private.gym_routine_content_hash(v_id));

  return query select v_id, false;
end;
$$;
