-- The connector's refusals no longer name one assistant (decisions § 3152,
-- issue #1650).
--
-- A message these functions raise reaches the connected assistant word for
-- word, and each said "Claude" where it meant whichever app the runner
-- connected. The connector is to be listed for other assistants, and its tool
-- descriptions already say "a connected app", so the refusals now say the same.
--
-- Every function below is its latest definition (the migration named above
-- it) with only the text of its raised messages changed: same arguments, same
-- return type, same security, search_path and body. `create or replace` keeps
-- each function's owner and grants, so no revoke or grant is repeated here.
-- No table is read or locked beyond what the functions already did; replacing
-- a function takes a brief lock on its own pg_proc row only.
--
-- public.mcp_gym_routines() still returns a column named made_by_claude.
-- Renaming it changes the return type, which needs a drop and the generated
-- types; the connector serves it as made_by_connected_app.

-- From 20280305100000_mcp_food_corrections.sql.
create or replace function private.mcp_food_own_entry(p_id uuid)
returns public.food_log
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_row public.food_log;
begin
  select * into v_row from public.food_log f
   where f.id = p_id and f.user_id = auth.uid()
     for update;
  if not found then
    raise exception 'There is no food log entry with that id. It may have been deleted already; call list_food_log.'
      using errcode = 'MCPN1';
  end if;
  if not v_row.logged_by_connector then
    raise exception 'That entry was logged in Threkir, not through a connected app, so only the runner can change it, in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_row.started_at < now() - interval '30 days' then
    raise exception 'That entry is more than 30 days old; the runner can change it in Threkir.'
      using errcode = 'MCPN1';
  end if;
  return v_row;
end;
$$;

-- From 20280305100000_mcp_food_corrections.sql.
create or replace function private.mcp_food_write_gate()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_food_write_enabled() or not private.mcp_food_log_enabled() then
    raise exception 'Logging food from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  if not private.health_data_consented(auth.uid()) then
    raise exception 'Turn on health data consent in Threkir to log food from a connected app.'
      using errcode = 'MCPF1';
  end if;
end;
$$;

-- From 20280315100000_mcp_gym.sql.
create or replace function private.mcp_gym_write_gate()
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
  if not private.mcp_gym_write_enabled() then
    raise exception 'Creating gym routines from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

-- From 20280220110000_mcp_session_plan_writes.sql.
create or replace function private.mcp_plan_write_gate()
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
  if not private.mcp_plan_write_enabled() then
    raise exception 'Changing session plans from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

-- From 20280220110000_mcp_session_plan_writes.sql.
create or replace function private.mcp_plan_write_protected(p_id uuid, p_is_public boolean)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_is_public then
    raise exception 'This plan is shared publicly; make it private in Threkir before a connected app can change it.'
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.events e where e.session_plan_id = p_id) then
    raise exception 'A club class follows this plan, so changing or deleting it would change what the class follows; change it in Threkir, or detach it from the class first.'
      using errcode = 'MCPP1';
  end if;
end;
$$;

-- From 20280221110000_mcp_training_writes.sql.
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
    raise exception 'Changing your training from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

-- From 20280306110000_mcp_session_plan_round_trip.sql.
create or replace function private.mcp_write_session_plan(p_plan_id uuid, payload jsonb, p_create boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_read_max constant integer := 300;
  v_stored_blocks integer;
  v_stored_items integer;
  v_max_blocks integer := 20;
  v_max_items integer := 100;
  v_title text;
  v_discipline text;
  v_equipment text;
  v_wait boolean;
  v_blocks jsonb;
  v_items jsonb;
  v_block jsonb;
  v_item jsonb;
  v_stored jsonb;
  v_bi integer;
  v_ii integer;
  v_where text;
  v_block_where text;
  v_name text;
  v_rounds integer;
  v_rest integer;
  v_rest_rounds integer;
  v_loose boolean;
  v_kind text;
  v_duration integer;
  v_reps integer;
  v_per_side boolean;
  v_movement text;
  v_block_id uuid;
  v_given_id uuid;
  v_item_id uuid;
  v_kept_blocks uuid[] := '{}';
  v_kept_items uuid[] := '{}';
  v_tempo text;
  v_cue text;
  v_position integer := 0;
  v_item_count integer := 0;
  v_round_s bigint;
  v_pairs integer;
  v_prev_kind text;
  v_first_kind text;
  v_total_s bigint := 0;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'plan: the plan must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_plan_known_fields(payload, 'plan',
    array['title', 'discipline', 'equipment', 'wait_between_steps', 'blocks']);

  v_title := private.mcp_plan_text(payload -> 'title', 'plan', 'title', 120);
  if v_title is null and (p_create or payload ? 'title') then
    raise exception 'plan: title is required' using errcode = 'MCPV1';
  end if;
  v_discipline := private.mcp_plan_text(payload -> 'discipline', 'plan', 'discipline', 60);
  v_equipment := private.mcp_plan_text(payload -> 'equipment', 'plan', 'equipment', 500);

  if payload ? 'wait_between_steps' and jsonb_typeof(payload -> 'wait_between_steps') <> 'null' then
    if jsonb_typeof(payload -> 'wait_between_steps') <> 'boolean' then
      raise exception 'plan: wait_between_steps must be true or false' using errcode = 'MCPV1';
    end if;
    v_wait := (payload ->> 'wait_between_steps')::boolean;
  end if;

  update public.session_plans p
     set title = coalesce(v_title, p.title),
         discipline = case when payload ? 'discipline' then v_discipline else p.discipline end,
         equipment = case when payload ? 'equipment' then v_equipment else p.equipment end,
         wait_between_steps = coalesce(v_wait, p.wait_between_steps),
         updated_at = now()
   where p.id = p_plan_id;

  if not p_create and not payload ? 'blocks' then
    return;
  end if;

  if not p_create then
    select count(*)::integer into v_stored_blocks from public.session_plan_blocks b where b.plan_id = p_plan_id;
    select count(*)::integer into v_stored_items from public.session_plan_items i where i.plan_id = p_plan_id;
    if v_stored_blocks > c_read_max or v_stored_items > c_read_max then
      raise exception 'plan: it has more than % moves or blocks, too many to change its moves from a connected app; leave blocks out to change only its title, discipline, equipment or wait_between_steps, and change the moves in Threkir',
        c_read_max using errcode = 'MCPV1';
    end if;
    v_max_blocks := greatest(v_max_blocks, v_stored_blocks + 1);
    v_max_items := greatest(v_max_items, v_stored_items);
  end if;

  v_blocks := payload -> 'blocks';
  if v_blocks is null or jsonb_typeof(v_blocks) <> 'array'
     or (p_create and jsonb_array_length(v_blocks) = 0) then
    raise exception 'plan: at least one block with at least one item is required' using errcode = 'MCPV1';
  end if;
  if jsonb_array_length(v_blocks) > v_max_blocks then
    raise exception 'plan: at most % blocks', v_max_blocks using errcode = 'MCPV1';
  end if;

  for v_bi in 0 .. jsonb_array_length(v_blocks) - 1 loop
    v_block := v_blocks -> v_bi;
    v_block_where := format('block %s', v_bi + 1);
    if jsonb_typeof(v_block) <> 'object' then
      raise exception '%: must be an object', v_block_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_plan_known_fields(v_block, v_block_where,
      array['block_id', 'name', 'rounds', 'rest_between_s', 'rest_between_rounds_s', 'items']);

    v_given_id := private.mcp_plan_id(v_block -> 'block_id', v_block_where, 'block_id');
    if v_given_id is not null then
      if v_given_id = any(v_kept_blocks) then
        raise exception '%: block_id % appears twice', v_block_where, v_given_id using errcode = 'MCPV1';
      end if;
      select jsonb_build_object('name', b.name, 'rounds', b.rounds, 'rest_between_s', b.rest_between_s,
                                'rest_between_rounds_s', b.rest_between_rounds_s)
        into v_stored
        from public.session_plan_blocks b
       where b.id = v_given_id and b.plan_id = p_plan_id;
      if not found then
        raise exception '%: block_id % is not a block of this plan', v_block_where, v_given_id
          using errcode = 'MCPV1';
      end if;
      v_block := v_stored || v_block;
    end if;

    v_name := private.mcp_plan_text(v_block -> 'name', v_block_where, 'name', 120);
    v_rounds := coalesce(private.mcp_plan_int(v_block -> 'rounds', v_block_where, 'rounds', 1, 10), 1);
    v_rest := private.mcp_plan_int(v_block -> 'rest_between_s', v_block_where, 'rest_between_s', 0, 600);
    v_rest_rounds := private.mcp_plan_int(
      v_block -> 'rest_between_rounds_s', v_block_where, 'rest_between_rounds_s', 0, 1800);

    v_items := v_block -> 'items';
    if v_items is null or jsonb_typeof(v_items) <> 'array'
       or (p_create and jsonb_array_length(v_items) = 0) then
      raise exception '%: needs at least one item', v_block_where using errcode = 'MCPV1';
    end if;
    v_item_count := v_item_count + jsonb_array_length(v_items);
    if v_item_count > v_max_items then
      raise exception 'plan: at most % items in all', v_max_items using errcode = 'MCPV1';
    end if;

    v_loose := not p_create and v_given_id is null and v_block ? 'block_id'
      and v_bi = jsonb_array_length(v_blocks) - 1
      and v_name is null and v_rounds = 1 and v_rest is null and v_rest_rounds is null;
    if v_given_id is not null then
      v_block_id := v_given_id;
      update public.session_plan_blocks b
         set position = v_bi, name = v_name, rounds = v_rounds,
             rest_between_s = v_rest, rest_between_rounds_s = v_rest_rounds
       where b.id = v_given_id;
    elsif v_loose then
      v_block_id := null;
    else
      insert into public.session_plan_blocks (plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s)
      values (p_plan_id, v_bi, v_name, v_rounds, v_rest, v_rest_rounds)
      returning id into v_block_id;
    end if;
    if v_block_id is not null then
      v_kept_blocks := v_kept_blocks || v_block_id;
    end if;

    v_round_s := 0;
    v_pairs := 0;
    v_prev_kind := null;
    v_first_kind := null;
    for v_ii in 0 .. jsonb_array_length(v_items) - 1 loop
      v_item := v_items -> v_ii;
      v_where := format('block %s, item %s', v_bi + 1, v_ii + 1);
      if jsonb_typeof(v_item) <> 'object' then
        raise exception '%: must be an object', v_where using errcode = 'MCPV1';
      end if;
      perform private.mcp_plan_known_fields(v_item, v_where,
        array['item_id', 'movement_name', 'kind', 'duration_s', 'reps', 'per_side', 'cue', 'tempo']);

      v_given_id := private.mcp_plan_id(v_item -> 'item_id', v_where, 'item_id');
      v_item := v_item - 'item_id';
      v_stored := null;
      if v_given_id is not null then
        if v_given_id = any(v_kept_items) then
          raise exception '%: item_id % appears twice', v_where, v_given_id using errcode = 'MCPV1';
        end if;
        select jsonb_build_object('movement_name', i.movement_name, 'kind', i.kind, 'duration_s', i.duration_s,
                                  'reps', i.reps, 'per_side', i.per_side, 'cue', i.cue, 'tempo', i.tempo)
          into v_stored
          from public.session_plan_items i
         where i.id = v_given_id and i.plan_id = p_plan_id;
        if not found then
          raise exception '%: item_id % is not an item of this plan', v_where, v_given_id
            using errcode = 'MCPV1';
        end if;
      end if;

      if v_stored is not null and v_stored || v_item = v_stored then
        v_movement := v_stored ->> 'movement_name';
        v_kind := v_stored ->> 'kind';
        v_duration := (v_stored ->> 'duration_s')::integer;
        v_reps := (v_stored ->> 'reps')::integer;
        v_per_side := (v_stored ->> 'per_side')::boolean;
        v_tempo := v_stored ->> 'tempo';
        v_cue := v_stored ->> 'cue';
      else
        if v_stored is not null then
          -- A changed kind takes its measure along: a hold turned into reps
          -- must not be refused over the seconds it no longer has.
          if v_item ? 'kind' and v_item ->> 'kind' is distinct from v_stored ->> 'kind' then
            v_stored := v_stored - case when v_item ->> 'kind' = 'reps' then 'duration_s' else 'reps' end;
            if v_item ->> 'kind' = 'rest' then
              v_stored := v_stored - 'per_side'::text;
            end if;
          end if;
          v_item := v_stored || v_item;
        end if;

        v_kind := coalesce(v_item ->> 'kind', '');
        if v_kind not in ('hold', 'reps', 'flow', 'rest') then
          raise exception '%: kind must be hold, reps, flow or rest', v_where using errcode = 'MCPV1';
        end if;
        v_movement := private.mcp_plan_text(v_item -> 'movement_name', v_where, 'movement_name', 120);
        if v_movement is null then
          -- The editor saves a rest with no name; every reader shows "Rest".
          if v_kind <> 'rest' then
            raise exception '%: movement_name is required', v_where using errcode = 'MCPV1';
          end if;
          v_movement := '';
        end if;
        v_duration := private.mcp_plan_int(v_item -> 'duration_s', v_where, 'duration_s', 1, 3600);
        v_reps := private.mcp_plan_int(v_item -> 'reps', v_where, 'reps', 1, 1000);
        if v_item ? 'per_side' and jsonb_typeof(v_item -> 'per_side') not in ('boolean', 'null') then
          raise exception '%: per_side must be true or false', v_where using errcode = 'MCPV1';
        end if;
        v_per_side := coalesce((v_item ->> 'per_side')::boolean, false);

        if v_kind = 'reps' then
          if v_reps is null then
            raise exception '%: reps needs reps', v_where using errcode = 'MCPV1';
          end if;
          if v_duration is not null then
            raise exception '%: reps takes reps, not duration_s', v_where using errcode = 'MCPV1';
          end if;
        else
          if v_duration is null and v_kind = 'rest' then
            raise exception '%: % needs duration_s', v_where, v_kind using errcode = 'MCPV1';
          end if;
          if v_reps is not null then
            raise exception '%: % takes duration_s, not reps', v_where, v_kind using errcode = 'MCPV1';
          end if;
        end if;
        if v_kind = 'rest' and v_per_side then
          raise exception '%: a rest is never per_side', v_where using errcode = 'MCPV1';
        end if;

        v_tempo := private.mcp_plan_text(v_item -> 'tempo', v_where, 'tempo', 16);
        v_cue := private.mcp_plan_text(v_item -> 'cue', v_where, 'cue', 500);
      end if;

      if v_given_id is not null then
        v_item_id := v_given_id;
        update public.session_plan_items i
           set block_id = v_block_id, position = v_position, movement_name = v_movement,
               kind = v_kind, duration_s = v_duration, reps = v_reps, per_side = v_per_side,
               tempo = v_tempo, cue = v_cue
         where i.id = v_given_id;
      else
        insert into public.session_plan_items (
          plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue
        )
        values (
          p_plan_id, v_block_id, v_position, v_movement, v_kind, v_duration, v_reps, v_per_side,
          v_tempo, v_cue
        )
        returning id into v_item_id;
      end if;
      v_kept_items := v_kept_items || v_item_id;
      v_position := v_position + 1;

      v_round_s := v_round_s + coalesce(v_duration, 0) * (case when v_per_side then 2 else 1 end);
      if v_prev_kind is not null and v_prev_kind <> 'rest' and v_kind <> 'rest' then
        v_pairs := v_pairs + 1;
      end if;
      v_first_kind := coalesce(v_first_kind, v_kind);
      v_prev_kind := v_kind;
    end loop;

    v_total_s := v_total_s
      + v_rounds * (v_round_s + v_pairs * coalesce(v_rest, 0))
      + case when v_prev_kind <> 'rest' and v_first_kind <> 'rest'
             then (v_rounds - 1) * coalesce(v_rest_rounds, v_rest, 0) else 0 end;
  end loop;

  if v_item_count = 0 and v_stored_items > 0 then
    raise exception 'plan: at least one item is required; to remove the whole plan, delete it' using errcode = 'MCPV1';
  end if;

  -- Items first: a kept item may have moved out of a block deleted here, and
  -- the block's cascade must not take it along.
  delete from public.session_plan_items i
   where i.plan_id = p_plan_id and not (i.id = any(v_kept_items));
  delete from public.session_plan_blocks b
   where b.plan_id = p_plan_id and not (b.id = any(v_kept_blocks));

  update public.session_plans
     set est_duration_min = nullif(round(v_total_s / 60.0)::integer, 0)
   where id = p_plan_id;
end;
$$;

-- From 20280309100000_plan_change_drafts.sql.
create or replace function private.plan_change_fields(p_image jsonb, p_op jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v jsonb := p_image;
  v_field record;
  v_kind_changed boolean := false;
  v_content boolean;
begin
  if p_op ? 'kind' then
    if p_op ->> 'kind' = 'race' then
      raise exception 'A race is added in the Threkir app, not here.' using errcode = 'MCPV1';
    end if;
    if p_op ->> 'kind' is null
       or p_op ->> 'kind' not in ('easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'walk_run', 'rest') then
      raise exception 'kind must be one of easy, long, recovery, tempo, interval, marathon_pace, walk_run or rest.'
        using errcode = 'MCPV1';
    end if;
    v_kind_changed := p_op ->> 'kind' is distinct from p_image ->> 'kind';
  end if;
  if v_kind_changed then
    if p_image ->> 'notes' is not null and not p_op ? 'notes' then
      if private.mcp_mentions_heart_rate(p_image ->> 'notes') then
        raise exception 'The workout on % has a note about the old session that connected apps cannot see, because it mentions heart rate. Tell the runner it is there; to replace it, send new notes, or null to clear it, and they will be asked to agree.',
          p_image ->> 'scheduled_date' using errcode = 'MCPV1';
      end if;
      raise exception 'The workout on % has notes about the old session; send new notes, or null to clear them.',
        p_image ->> 'scheduled_date' using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object(
      'kind', p_op ->> 'kind', 'target_pace_sec_per_km', null, 'target_pace_end_sec_per_km', null,
      'target_pace_tolerance_sec', null, 'pace_zone', null, 'target_rpe_min', null, 'target_rpe_max', null);
  end if;

  for v_field in
    select * from (values
      ('distance_m', 'target_distance_m', false),
      ('duration_s', 'target_duration_seconds', true),
      ('pace_sec_per_km', 'target_pace_sec_per_km', true),
      ('pace_tolerance_s', 'target_pace_tolerance_sec', true)) f(name, col, whole)
     where p_op ? f.name
  loop
    if jsonb_typeof(p_op -> v_field.name) not in ('number', 'null') then
      raise exception '% must be a number, or null to clear it.', v_field.name using errcode = 'MCPV1';
    end if;
    if v_field.whole and (p_op ->> v_field.name)::numeric <> trunc((p_op ->> v_field.name)::numeric) then
      raise exception '% must be a whole number.', v_field.name using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object(v_field.col, round((p_op ->> v_field.name)::numeric, 2));
  end loop;
  if p_op ? 'pace_sec_per_km' then
    v := v || '{"target_pace_end_sec_per_km": null, "pace_zone": null}'::jsonb;
  end if;

  if p_op ? 'notes' then
    if jsonb_typeof(p_op -> 'notes') not in ('string', 'null') then
      raise exception 'notes must be text, or null to clear them.' using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object('notes', nullif(btrim(p_op ->> 'notes'), ''));
  end if;
  if p_op ? 'structure' then
    if jsonb_typeof(p_op -> 'structure') not in ('object', 'null') then
      raise exception 'structure must be an object, or null to clear the steps.' using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object('structure', p_op -> 'structure');
  end if;

  if v ->> 'kind' = 'rest' then
    if p_op ?| array['distance_m', 'duration_s', 'pace_sec_per_km', 'pace_tolerance_s', 'structure'] then
      raise exception 'A rest day has no distance, duration, pace or steps.' using errcode = 'MCPV1';
    end if;
    return v || '{"target_distance_m": null, "target_duration_seconds": null, "structure": null}'::jsonb;
  end if;

  v_content := v_kind_changed
    or (v -> 'target_distance_m') is distinct from (p_image -> 'target_distance_m')
    or (v -> 'target_duration_seconds') is distinct from (p_image -> 'target_duration_seconds')
    or (v -> 'target_pace_sec_per_km') is distinct from (p_image -> 'target_pace_sec_per_km');
  if v_content and jsonb_typeof(p_image -> 'structure') <> 'null' and not p_op ? 'structure' then
    raise exception 'The workout on % has steps for the old session; send new steps in structure, or null to clear them.',
      p_image ->> 'scheduled_date' using errcode = 'MCPV1';
  end if;
  if v_content and v ->> 'target_distance_m' is null and v ->> 'target_duration_seconds' is null then
    raise exception 'A workout needs a distance or a duration.' using errcode = 'MCPV1';
  end if;
  return v;
end;
$$;

-- From 20280315100000_mcp_gym.sql.
create or replace function public.mcp_create_gym_routine(payload jsonb)
returns table (id uuid, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_routines constant integer := 200;
  c_creates_a_day constant integer := 30;
  c_max_exercises constant integer := 30;
  c_max_sets constant integer := 20;
  c_lb_kg constant numeric := 0.45359237;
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
  v_unit text;
  v_exercises jsonb;
  v_ex jsonb;
  v_set jsonb;
  v_ei integer;
  v_si integer;
  v_where text;
  v_set_where text;
  v_name text;
  v_modality text;
  v_ex_notes text;
  v_ex_id uuid;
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
  v_unit := v_body ->> 'unit';
  if jsonb_typeof(v_body -> 'unit') is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception 'routine: unit must be "kg" or "lb", the unit every load in it is given in' using errcode = 'MCPV1';
  end if;
  v_exercises := v_body -> 'exercises';
  if jsonb_typeof(v_exercises) is distinct from 'array'
     or jsonb_array_length(v_exercises) not between 1 and c_max_exercises then
    raise exception 'routine: exercises must be a list of 1 to % exercises', c_max_exercises using errcode = 'MCPV1';
  end if;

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

  v_ei := 0;
  for v_ex in select e from jsonb_array_elements(v_exercises) e loop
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

    insert into public.gym_routine_exercises (routine_id, exercise_name, exercise_key, position, modality, notes)
    values (v_id, v_name, public.normalise_exercise_name(v_name), v_ei - 1, v_modality, v_ex_notes)
    returning gym_routine_exercises.id into v_ex_id;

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

      insert into public.gym_routine_sets (
        routine_exercise_id, set_index, set_type, target_reps_min, target_reps_max,
        target_weight_kg, target_percent_1rm, target_rpe, rest_s, target_duration_s, target_distance_m)
      values (
        v_ex_id, v_si - 1, v_set_type, v_reps, coalesce(v_reps_max, v_reps),
        round(case v_unit when 'lb' then v_load * c_lb_kg else v_load end, 2),
        v_pct, round(v_rpe, 1), v_rest, v_duration, round(v_distance, 2));
    end loop;
  end loop;

  delete from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.routine_id is null and q.created_at < now() - interval '30 days';
  insert into private.mcp_gym_routine_requests (user_id, request_id, payload_hash, routine_id, content_hash)
  values (v_uid, v_request, v_hash, v_id, private.gym_routine_content_hash(v_id));

  return query select v_id, false;
end;
$$;

-- From 20280315100000_mcp_gym.sql.
create or replace function public.mcp_create_session_plan(payload jsonb)
returns table (id uuid, updated_at timestamptz, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_plans constant integer := 200;
  c_creates_a_day constant integer := 50;
  v_uid uuid := private.mcp_plan_write_gate();
  v_id uuid;
  v_allowed boolean;
  v_retry integer;
  v_request text;
  v_plan jsonb;
  v_hash text;
  v_first_hash text;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'plan: the plan must be an object' using errcode = 'MCPV1';
  end if;
  v_plan := payload - 'request_id';

  -- Required here as well as in the tool's schema: a connector token can call
  -- this function directly, and a create without one has no retry safety.
  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID with every create, and the same one only to retry a create whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_hash := encode(sha256(convert_to(jsonb_strip_nulls(v_plan)::text, 'UTF8')), 'hex');
  perform pg_advisory_xact_lock(hashtextextended('mcp_create_session_plan:' || v_uid || ':' || v_request, 0));
  select r.payload_hash, r.plan_id into v_first_hash, v_id
    from private.mcp_session_plan_requests r
   where r.user_id = v_uid and r.request_id = v_request;
  if found then
    if v_first_hash <> v_hash then
      raise exception 'this request_id already created a different plan; send a new request_id for a new plan, or use update_session_plan to change that one'
        using errcode = 'MCPV1';
    end if;
    if v_id is null then
      raise exception 'the plan this request_id created has since been deleted; send a new request_id to create it again'
        using errcode = 'MCPV1';
    end if;
    return query select p.id, p.updated_at, true from public.session_plans p where p.id = v_id;
    return;
  end if;

  -- The counter first: its row lock holds a second create by the same user
  -- until this one commits, so the count below sees it.
  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_session_plan_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can create at most % session plans a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;
  if (select count(*) from public.session_plans p
       where p.author_id = v_uid and p.club_id is null) >= c_max_plans then
    raise exception 'You already have % personal session plans, the most a connected app can create plans beside; delete some in Threkir before a connected app creates another.',
      c_max_plans using errcode = 'MCPL1';
  end if;

  insert into public.session_plans (author_id, club_id, title, is_public)
  values (v_uid, null, 'untitled', false)
  returning session_plans.id into v_id;

  perform private.mcp_write_session_plan(v_id, v_plan, true);

  case private.mcp_session_plan_misfiled(v_id)
    when 'run' then
      raise exception 'this is a run, and following a session plan records no run and completes no planned workout. Change the run in the training plan instead, or tell the runner to, so it is tracked. A short warm-up jog inside a routine is fine.'
        using errcode = 'MCPV1';
    when 'lifting' then
      raise exception 'this is a lifting session with loads, and a session plan cannot record weights. Save it with create_gym_routine instead, each load on its set rather than in a name or cue; if that tool is not available, tell the runner to add it as a gym routine in Threkir. For a circuit to follow along, leave the loads out of the names and cues.'
        using errcode = 'MCPV1';
    else null;
  end case;

  if v_request is not null then
    delete from private.mcp_session_plan_requests r
     where r.user_id = v_uid and r.created_at < now() - interval '30 days';
    insert into private.mcp_session_plan_requests (user_id, request_id, payload_hash, plan_id)
    values (v_uid, v_request, v_hash, v_id);
  end if;

  return query select p.id, p.updated_at, false from public.session_plans p where p.id = v_id;
end;
$$;

-- From 20280315100000_mcp_gym.sql.
create or replace function public.mcp_delete_gym_routine(p_id uuid)
returns table (id uuid, title text, workouts_kept integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gym_write_gate();
  v_title text;
  v_public boolean;
  v_kept integer;
  v_made_hash text;
begin
  select r.title, r.is_public_template into v_title, v_public
    from public.gym_routines r
   where r.id = p_id and r.author_id = v_uid and r.club_id is null
     and exists (select 1 from private.mcp_gym_routine_requests q
                  where q.user_id = v_uid and q.routine_id = r.id)
     for update;
  if not found then
    raise exception 'No gym routine a connected app made for you has that id. A connected app can delete only routines it created; the runner deletes others in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_public then
    raise exception 'This routine is shared in the public library now; the runner can unshare or delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.events e where e.gym_routine_id = p_id) then
    raise exception 'A club class follows this routine, so deleting it would take it from the class; the runner can change that in Threkir.'
      using errcode = 'MCPP1';
  end if;

  select q.content_hash into v_made_hash
    from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.routine_id = p_id;
  if v_made_hash is distinct from private.gym_routine_content_hash(p_id) then
    raise exception 'This routine was edited since a connected app made it, so deleting it would lose the runner''s changes; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;

  select count(*)::integer into v_kept
    from public.gym_workouts g
   where g.user_id = v_uid and g.metadata ->> 'routine_id' = p_id::text;

  delete from public.gym_routines r where r.id = p_id;

  return query select p_id, v_title, v_kept;
end;
$$;

-- From 20280309100000_plan_change_drafts.sql.
create or replace function public.mcp_draft_plan_change(p_operations jsonb, p_plan_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_drafts_a_day constant integer := 30;
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_plan uuid := p_plan_id;
  v_first jsonb;
  v_allowed boolean;
  v_result jsonb;
  v_draft public.plan_change_drafts%rowtype;
begin
  perform private.check_plan_change_operations(p_operations);

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_plan_draft_day', c_drafts_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can draft at most % plan changes a day; try again tomorrow.', c_drafts_a_day
      using errcode = 'MCPL1';
  end if;

  if v_plan is null then
    select value into v_first from jsonb_array_elements(p_operations) where value ->> 'op' <> 'add' limit 1;
    if v_first is not null then
      select w.plan_id into v_plan
        from public.plan_workouts wo
        join public.plan_weeks w on w.id = wo.week_id
        join public.training_plans p on p.id = w.plan_id
       where wo.id = (v_first ->> 'workout_id')::uuid and p.user_id = v_uid;
      if v_plan is null then
        raise exception 'No planned workout of yours has that id.' using errcode = 'MCPN1';
      end if;
    else
      select p.id into v_plan from public.training_plans p
       where p.user_id = v_uid and p.status = 'active' and not p.is_template and p.club_id is null
         and (p_operations -> 0 ->> 'date')::date between p.start_date and p.end_date
       order by p.start_date limit 1;
      if v_plan is null then
        raise exception 'No active training plan of yours covers %.', p_operations -> 0 ->> 'date' using errcode = 'MCPN1';
      end if;
    end if;
  end if;

  v_result := private.evaluate_plan_change(v_uid, v_plan, p_operations, v_today);
  if v_result ->> 'verdict' <> 'refused' then
    update public.plan_change_drafts d
       set status = 'discarded', decided_at = now()
     where d.user_id = v_uid and d.plan_id = v_plan and d.status = 'open';
    insert into public.plan_change_drafts (user_id, plan_id, client_id, operations, changes, verdict, reasons, fingerprint)
    values (v_uid, v_plan, private.request_client_id(), p_operations, v_result -> 'changes',
            v_result ->> 'verdict', v_result -> 'reasons', v_result ->> 'fingerprint')
    returning * into v_draft;
  end if;

  return jsonb_build_object(
    'draft_id', v_draft.id,
    'expires_at', v_draft.expires_at,
    'plan_id', v_plan,
    'verdict', v_result -> 'verdict',
    'reasons', v_result -> 'reasons',
    'changes', private.plan_change_reply(v_result -> 'changes'),
    'written_by', v_result -> 'written_by',
    'hidden_activities', v_result -> 'hidden_activities',
    'has_coach', v_result -> 'has_coach',
    'coach_can_be_sent_it', jsonb_typeof(v_result -> 'coach_request') = 'array',
    'replaces_request', v_result -> 'replaces_request');
end;
$$;

-- From 20280312100000_whole_plan_drafts.sql.
create or replace function public.mcp_draft_training_plan(
  p_plan jsonb,
  p_weeks jsonb,
  p_overlap text default 'refuse',
  p_request_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_drafts_a_day constant integer := 10;
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_allowed boolean;
  v_grade jsonb;
  v_message text;
  v_draft public.training_plan_drafts%rowtype;
begin
  if coalesce(p_request_id, '') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _.' using errcode = 'MCPV1';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception 'overlap must be refuse, replace or trim.' using errcode = 'MCPV1';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('mcp_draft_training_plan:' || v_uid || ':' || p_request_id, 0));
  select * into v_draft from public.training_plan_drafts d
   where d.user_id = v_uid and d.request_id = p_request_id;
  if found then
    if v_draft.plan is distinct from p_plan or v_draft.weeks is distinct from p_weeks
       or v_draft.overlap is distinct from p_overlap then
      raise exception 'This request_id was used for a different plan; send a new request_id.' using errcode = 'MCPV1';
    end if;
    return private.whole_plan_draft_reply(v_draft) || jsonb_build_object('repeated', true);
  end if;

  perform private.check_connector_plan(p_plan, p_weeks);
  begin
    perform private.check_training_plan_payload(p_plan, p_weeks);
  exception
    when invalid_parameter_value or invalid_datetime_format or datetime_field_overflow or invalid_text_representation then
      get stacked diagnostics v_message = message_text;
      raise exception '%', regexp_replace(v_message, '^create_training_plan: ', '') using errcode = 'MCPV1';
  end;
  if (p_plan->>'end_date')::date < v_today then
    raise exception 'The plan ends before today.' using errcode = 'MCPV1';
  end if;

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_whole_plan_draft_day', c_drafts_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can draft at most % whole plans a day; try again tomorrow.', c_drafts_a_day
      using errcode = 'MCPL1';
  end if;

  v_grade := private.grade_whole_plan(v_uid, p_plan, p_weeks, p_overlap, v_today);

  if v_grade ->> 'verdict' <> 'refused' then
    update public.training_plan_drafts d
       set status = 'discarded', decided_at = now()
     where d.user_id = v_uid and d.status = 'open';
    insert into public.training_plan_drafts (user_id, client_id, client_name, request_id, plan, weeks, overlap,
                                             replaces, verdict, reasons, hidden_activities, fingerprint)
    values (v_uid, private.request_client_id(), private.oauth_client_name(private.request_client_id()), p_request_id,
            p_plan, p_weeks, p_overlap, v_grade -> 'replaces',
            v_grade ->> 'verdict', v_grade -> 'reasons', (v_grade ->> 'hidden_activities')::integer,
            v_grade ->> 'fingerprint')
    returning * into v_draft;
    return private.whole_plan_draft_reply(v_draft) || jsonb_build_object('repeated', false);
  end if;

  return jsonb_build_object(
    'draft_id', null, 'expires_at', null, 'verdict', 'refused', 'reasons', v_grade -> 'reasons',
    'replaces', (select coalesce(jsonb_agg(r - 'plan_id'), '[]'::jsonb) from jsonb_array_elements(v_grade -> 'replaces') r),
    'hidden_activities', v_grade -> 'hidden_activities',
    'weeks', private.whole_plan_week_list(p_plan, p_weeks), 'repeated', false);
end;
$$;

-- From 20280305100000_mcp_food_corrections.sql.
create or replace function public.mcp_log_food(payload jsonb)
returns table (entry jsonb, repeated boolean)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_max_entries constant integer := 20;
  c_entries_a_day constant integer := 100;
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_at timestamptz;
  v_slot text;
  v_entries jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_row jsonb;
  v_i integer;
  v_allowed boolean;
  v_retry integer;
  v_ids uuid[] := '{}';
  v_id uuid;
  v_request text;
  v_prefix text;
  v_fingerprint text;
  v_stored text;
begin
  perform private.mcp_food_write_gate();

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;

  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID for this meal, and the same one only to retry this call' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';

  if payload ? 'started_at' and jsonb_typeof(payload -> 'started_at') <> 'null' then
    v_at := private.mcp_food_time(payload -> 'started_at');
  end if;

  v_slot := private.mcp_food_slot(payload -> 'meal_slot', 'the meal');

  v_entries := payload -> 'entries';
  if v_entries is null or jsonb_typeof(v_entries) <> 'array' or jsonb_array_length(v_entries) = 0 then
    raise exception 'entries must list at least one food' using errcode = 'MCPV1';
  end if;
  if jsonb_array_length(v_entries) > c_max_entries then
    raise exception 'at most % entries a call; log the rest in another call', c_max_entries using errcode = 'MCPV1';
  end if;

  -- Every entry is checked before any is written, so a bad fifth entry
  -- leaves no partial meal behind for Claude to retry on top of.
  for v_i in 0 .. jsonb_array_length(v_entries) - 1 loop
    v_rows := v_rows || jsonb_build_array(private.mcp_food_entry(v_entries -> v_i, 'entry ' || (v_i + 1), v_slot, true));
  end loop;

  v_fingerprint := md5(jsonb_build_object('at', extract(epoch from v_at), 'entries', v_rows)::text);
  v_prefix := 'mcp:' || v_request || ':';
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_food:' || v_uid || ':' || v_request, 0));
  select split_part(f.external_id, ':', 3) into v_stored
    from public.food_log f
   where f.user_id = v_uid and f.logged_by_connector and left(f.external_id, length(v_prefix)) = v_prefix
   limit 1;
  if v_stored is not null and v_stored <> v_fingerprint then
    raise exception 'this request_id already logged a different meal, which is still in the food log. Send a new request_id to log this one as well, or correct that meal with update_food_entry'
      using errcode = 'MCPV1';
  end if;
  v_prefix := v_prefix || v_fingerprint || ':';
  if v_stored is not null then
    return query
      select private.mcp_food_row(f), true
        from public.food_log f
       where f.user_id = v_uid and f.logged_by_connector and left(f.external_id, length(v_prefix)) = v_prefix
       order by length(f.external_id), f.external_id;
    return;
  end if;

  perform private.mcp_food_time_in_window(coalesce(v_at, v_now));

  for v_i in 1 .. jsonb_array_length(v_rows) loop
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(v_uid, 'mcp_food_log_create_day', c_entries_a_day, 86400) c;
    if not v_allowed then
      v_retry := greatest(coalesce(v_retry, 0), 60);
      raise exception 'Connected apps can log at most % food entries a day; nothing was logged. Try again in %, or log it in Threkir.',
        c_entries_a_day,
        case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
             else ceil(v_retry / 60.0)::integer || ' minute(s)' end
        using errcode = 'MCPL1';
    end if;
  end loop;

  for v_i in 0 .. jsonb_array_length(v_rows) - 1 loop
    v_row := v_rows -> v_i;
    insert into public.food_log as f (
      user_id, item_name, meal_slot, started_at,
      calories, protein_g, carbs_g, fat_g,
      fiber_g, sugar_g, sodium_mg, saturated_fat_g, cholesterol_mg,
      is_estimate, logged_by_connector, is_public, external_id, last_modified_at
    ) values (
      v_uid, v_row ->> 'item_name', v_row ->> 'meal_slot', coalesce(v_at, v_now),
      (v_row ->> 'calories')::numeric, (v_row ->> 'protein_g')::numeric,
      (v_row ->> 'carbs_g')::numeric, (v_row ->> 'fat_g')::numeric,
      (v_row ->> 'fiber_g')::numeric, (v_row ->> 'sugar_g')::numeric,
      (v_row ->> 'sodium_mg')::numeric, (v_row ->> 'saturated_fat_g')::numeric,
      (v_row ->> 'cholesterol_mg')::numeric,
      (v_row ->> 'is_estimate')::boolean, true, false,
      v_prefix || (v_i + 1),
      v_now
    )
    returning f.id into v_id;
    v_ids := v_ids || v_id;
  end loop;

  return query
    select private.mcp_food_row(f), false
      from public.food_log f
      join unnest(v_ids) with ordinality as k(id, n) on k.id = f.id
     order by k.n;
end;
$$;

-- From 20280310110000_manual_run_checks.sql.
create or replace function public.mcp_log_manual_run(payload jsonb)
returns table (id uuid, started_at timestamptz, is_public boolean, followers_only boolean, repeated boolean, refusal text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_creates_a_day constant integer := 30;
  c_max_duration_s constant integer := 864000;
  c_max_distance_m constant numeric := 2000000;
  c_slowest_s_per_km constant numeric := 3600;
  c_earliest_start constant timestamptz := '2000-01-01T00:00:00Z';
  v_uid uuid := private.mcp_training_write_gate();
  v_key text;
  v_request text;
  v_external text;
  v_fastest numeric;
  v_challenge uuid;
  v_prior public.runs%rowtype;
  v_clash record;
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

  if payload ? 'elevation_gain_m' and jsonb_typeof(payload -> 'elevation_gain_m') <> 'null' then
    if jsonb_typeof(payload -> 'elevation_gain_m') <> 'number' then
      raise exception 'elevation_gain_m must be a number of metres.' using errcode = 'MCPV1';
    end if;
    v_elevation := (payload ->> 'elevation_gain_m')::numeric;
    if v_elevation < 0 or v_elevation > 20000 then
      raise exception 'elevation_gain_m must be between 0 and 20000 metres.' using errcode = 'MCPV1';
    end if;
  end if;

  -- One log at a time per runner, so neither two calls with one request_id nor
  -- two with different ones can both pass the checks below.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_manual_run:' || v_uid, 0));

  if v_external is not null then
    select * into v_prior from public.runs r where r.user_id = v_uid and r.external_id = v_external;
    if found then
      if v_prior.started_at is distinct from v_started
         or v_prior.activity_type is distinct from v_activity
         or v_prior.distance_m is distinct from round(v_distance, 2)
         or v_prior.duration_s is distinct from v_duration::integer
         or v_prior.elevation_gain_m is distinct from v_elevation then
        raise exception 'That request_id already belongs to a run with different details, so nothing was saved. Send a new request_id for a different run; to change a run already logged, use the Threkir app.'
          using errcode = 'MCPV1';
      end if;
      return query select v_prior.id, v_prior.started_at, v_prior.is_public, v_prior.followers_only, true, null::text;
      return;
    end if;
  end if;

  if v_started > now() then
    raise exception 'started_at is in the future; only a run already done can be logged.' using errcode = 'MCPV1';
  end if;
  if v_started + make_interval(secs => v_duration::double precision) > now() then
    raise exception 'That run would end in the future; check started_at (when it started, not when it ended) and duration_s.'
      using errcode = 'MCPV1';
  end if;
  if v_started < c_earliest_start then
    raise exception 'started_at is before the year 2000; check the year.' using errcode = 'MCPV1';
  end if;

  if v_duration > v_distance / 1000 * c_slowest_s_per_km then
    raise exception 'That is slower than 1 km an hour; check the distance and the time. If it is right, add it in the Threkir app.'
      using errcode = 'MCPV1';
  end if;
  if private.run_pace_is_impossible(v_activity, v_distance, v_duration) then
    v_fastest := private.fastest_plausible_s_per_km(v_activity, v_distance);
    raise exception 'That is faster than % s a km, quicker than any world record for a % of that distance; the distance or the time is wrong, or in the wrong unit. Send distance_m in metres and duration_s in seconds.',
      v_fastest, v_activity
      using errcode = 'MCPV1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_manual_run_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can log at most % runs a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  -- After the spend and answered rather than raised: a raise would roll the
  -- spend back, so a caller could probe for a hidden activity's start and
  -- length without limit. A clash costs one of the day's logs.
  select * into v_clash from private.clashing_run(v_uid, v_started, v_duration);
  if found then
    if private.mcp_source_hidden(v_clash.source) then
      return query select null::uuid, null::timestamptz, null::boolean, null::boolean, false,
        'An activity is already in the history at that time, from a source connected apps cannot see (Apple Health, Health Connect, Strava or Garmin). The runner can look at it in the Threkir app, and add this one there if it really is a second activity.';
      return;
    end if;
    return query select null::uuid, null::timestamptz, null::boolean, null::boolean, false,
      format('A run is already in the history at that time (run_id %s), so this looks like the same one. If it really is a second activity, the runner can add it in the Threkir app.', v_clash.id);
    return;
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
    select r.id, r.started_at, r.is_public, r.followers_only, false, null::text
      from public.runs r
     where r.id = v_id;
end;
$$;

-- From 20280316100000_mcp_goals.sql.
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
    raise exception 'Changing your goals from a connected app is not switched on.' using errcode = 'MCPF1';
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
    raise exception 'Goals can be changed from a connected app % times a day; try again in % minutes.',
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
