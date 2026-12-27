-- Issue #1684 P4.6, decisions § 3283: a connected app may ask to change or
-- delete a follow-along session the runner finished, as it may for any other
-- workout of theirs (20280430100000_change_requests.sql). A session is a
-- gym_workouts row, so the request, the runner's answer, the fingerprint, the
-- undo and the trash are the gym workout's own and nothing else changes.
--
-- Its sets and step results come from the plan and stay as logged: an edit
-- reaches only the title, notes, start and length.

-- From 20280430100000_change_requests.sql, without the bar on a session.
create or replace function private.gym_workout_to_change(p_user_id uuid, p_id uuid)
returns public.gym_workouts
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_workout public.gym_workouts;
begin
  select g.* into v_workout
    from public.gym_workouts g
   where g.id = p_id and g.user_id = p_user_id
     for update;
  if not found then
    raise exception 'The runner has no gym workout of their own with that id; take it from list_gym_workouts.' using errcode = 'MCPN1';
  end if;
  if v_workout.metadata ? 'gym_session_draft' then
    raise exception 'The runner has not finished that workout yet; they can finish or discard it in Threkir.' using errcode = 'MCPV1';
  end if;
  return v_workout;
end;
$$;

-- From 20280430100000_change_requests.sql, plus the refusal of sets on a session.
create or replace function public.mcp_request_gym_workout_edit(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_workout_s constant integer := 86400;
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_workout public.gym_workouts;
  v_id uuid;
  v_field text;
  v_text text;
  v_old jsonb;
  v_new jsonb := '{}'::jsonb;
  v_started timestamptz;
  v_duration integer;
  v_clash record;
begin
  perform private.mcp_require_level('edit');
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change',
    array['request_id', 'workout_id', 'title', 'notes', 'started_at', 'duration_s', 'unit', 'exercises']);
  if jsonb_typeof(payload -> 'workout_id') is distinct from 'string'
     or (payload ->> 'workout_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'change: workout_id is not a workout id; take it from list_gym_workouts' using errcode = 'MCPV1';
  end if;
  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('edit' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  v_workout := private.gym_workout_to_change(v_uid, (payload ->> 'workout_id')::uuid);
  if v_workout.metadata ? 'session_plan_id' and payload ?| array['exercises', 'unit'] then
    raise exception 'change: this is a follow-along session, whose steps come from its plan; only its title, notes, start and length can be changed'
      using errcode = 'MCPV1';
  end if;

  foreach v_field in array array['title', 'notes'] loop
    if payload ? v_field then
      v_text := private.mcp_plan_text(payload -> v_field, 'change', v_field, case v_field when 'title' then 120 else 1000 end);
      if private.mcp_mentions_heart_rate(v_text) then
        raise exception 'change: a connected app cannot write heart rate into the %; leave it out', v_field using errcode = 'MCPV1';
      end if;
      v_new := v_new || jsonb_build_object(v_field, v_text);
    end if;
  end loop;

  v_started := v_workout.started_at;
  v_duration := v_workout.duration_s;
  if payload ? 'started_at' then
    v_started := private.mcp_gym_started_at(payload -> 'started_at');
    v_new := v_new || jsonb_build_object('started_at', v_started);
  end if;
  if payload ? 'duration_s' then
    v_duration := private.mcp_gym_number(payload -> 'duration_s', 'change', 'duration_s', 1, c_max_workout_s, true);
    if v_duration is null then
      raise exception 'change: duration_s cannot be cleared; leave it out to keep it' using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('duration_s', v_duration);
  end if;
  if payload ? 'exercises' then
    v_new := v_new || jsonb_build_object('sets', private.mcp_gym_payload_sets(payload -> 'exercises', payload -> 'unit'));
  end if;

  v_old := jsonb_build_object(
    'title', v_workout.title, 'notes', v_workout.notes, 'started_at', v_workout.started_at,
    'duration_s', v_workout.duration_s, 'sets', private.gym_workout_sets(v_workout.id));
  select coalesce(jsonb_object_agg(n.key, v_old -> n.key), '{}'), coalesce(jsonb_object_agg(n.key, n.value), '{}')
    into v_request.before, v_request.after
    from jsonb_each(v_new) n
   where n.value is distinct from v_old -> n.key;
  if v_request.after = '{}'::jsonb then
    raise exception 'change: nothing would change; the workout already has these values' using errcode = 'MCPV1';
  end if;

  if v_request.after ?| array['started_at', 'duration_s'] then
    perform private.mcp_gym_check_time(v_started, v_duration);
    select * into v_clash from private.clashing_gym_workout(v_uid, v_started, coalesce(v_duration, 0), v_workout.id);
    if found then
      raise exception 'change: another workout is already logged at that time (workout_id %)', v_clash.id using errcode = 'MCPV1';
    end if;
  end if;

  v_request.user_id := v_uid;
  v_request.item_kind := 'gym_workout';
  v_request.item_id := v_workout.id;
  v_request.item_name := v_workout.title;
  v_request.item_date := v_workout.started_at;
  v_request.action := 'edit';
  v_request.fingerprint := private.gym_workout_content_hash(v_workout.id);
  return private.store_change_request(v_request);
end;
$$;
