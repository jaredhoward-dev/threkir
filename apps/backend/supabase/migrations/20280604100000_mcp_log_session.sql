-- Issue #1684 P4.6, decisions § 3273: a connected app logs a follow-along
-- session the runner finished.
--
-- A finished session is a gym workout that carries the session keys of
-- docs/backend/metadata.md, so it is logged under the gym log's switch, consent
-- page, daily cap, overlap rule and request table, and mcp_undo_gym_workout
-- takes it back to the trash like any workout an app logged. No new flag, table
-- or grant on a table: the connector role reaches only the function below.
--
-- Adherence is the app's (computeSessionAdherence in the session_steps pair):
-- the steps that count are the plan's non-rest items, each once per block round,
-- per repeat and per side; done steps over that total, 80 % or more reads
-- completed, anything less partial.

-- One row per item that counts, with how many steps the follow-along runner
-- makes of it. Rounds and repeats are clamped as expandSessionSteps clamps them.
create or replace function private.session_plan_counted_items(p_plan_id uuid)
returns table (item_id uuid, movement_name text, kind text, duration_s integer, reps integer, steps integer, ord bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select i.id, i.movement_name, i.kind, i.duration_s, i.reps,
         (case when b.id is null then 1 else least(greatest(b.rounds, 1), 10) end
          * least(greatest(i.repeats, 1), 20)
          * case when i.per_side then 2 else 1 end)::integer,
         row_number() over (order by (b.id is null), b.position, b.id, i.position, i.id)
    from public.session_plan_items i
    left join public.session_plan_blocks b on b.id = i.block_id and b.plan_id = i.plan_id
   where i.plan_id = p_plan_id
     and i.kind <> 'rest'
     and (i.block_id is null or b.id is not null);
$$;

revoke execute on function private.session_plan_counted_items(uuid) from public, anon, authenticated;

-- payload: { request_id, plan_id, started_at, duration_s,
--            steps: [{ item_id, completed, skipped? }] }
-- One entry per item the runner reached: how many of its steps they did and how
-- many they skipped. An item left out was not reached.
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
      raise exception 'session: steps[%] must count between 1 and % step(s) in completed and skipped together: "%" is done % time(s) in this plan, rounds, repeats and sides counted',
        v_n, v_item.steps, v_item.movement_name, v_item.steps using errcode = 'MCPV1';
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

revoke execute on function public.mcp_log_session(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_session(jsonb) to mcp_connector, service_role;
