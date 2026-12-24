-- Repeats inside a movement (issue #1690, decisions § 3231).
--
-- "Hold 10 s, rest 10 s, 3 times" had to be a block of its own with 3 rounds,
-- so a normal routine became ten blocks and a circuit could not hold one.
-- The item now carries it:
--
--   repeats     how many times the movement is done, 1-20. duration_s or reps
--               stays the work of ONE repeat, on one side.
--   rest_s      seconds between two repeats; null means none.
--   side_order  with per_side: `alternate` does left then right in every
--               repeat, `halfway` does every left repeat, then every right.
--
-- expandSessionSteps (web session_steps.ts <-> mobile session_steps.dart)
-- unrolls them. The defaults are what every saved plan already does.
--
-- A client from before this migration reads the plan and shows each movement
-- once. Its save names none of the three, so save_session_plan keeps what is
-- stored for a field the payload leaves out; mcp_write_session_plan does the
-- same for an item named by its id.
--
-- Four functions start from their latest definitions, whose files are named
-- above each. The export and the trash copy whole rows and need no change; a
-- plan trashed before this migration has no such keys, and restores with the
-- defaults (private.insert_saved_rows_as_is writes only the saved columns).
--
-- Lock: columns with a constant default, CHECKs added NOT VALID and validated
-- in the next file, functions, a grant (docs/backend/migration_locks.md).

alter table public.session_plan_items
  add column repeats integer not null default 1,
  add column rest_s integer,
  add column side_order text not null default 'alternate';

alter table public.session_plan_items
  add constraint session_plan_items_repeats_check
    check (repeats between 1 and 20) not valid;
alter table public.session_plan_items
  add constraint session_plan_items_rest_s_check
    check (rest_s is null or rest_s between 1 and 600) not valid;
alter table public.session_plan_items
  add constraint session_plan_items_side_order_check
    check (side_order in ('alternate', 'halfway')) not valid;
alter table public.session_plan_items
  add constraint session_plan_items_rest_repeats_check
    check (kind <> 'rest' or (repeats = 1 and rest_s is null)) not valid;

comment on column public.session_plan_items.repeats is
  'How many times the movement is done. duration_s or reps is one repeat on one side.';
comment on column public.session_plan_items.rest_s is
  'Seconds of rest between two repeats; null for none.';
comment on column public.session_plan_items.side_order is
  'With per_side: alternate switches sides after each repeat, halfway once after all of them.';

grant select (repeats, rest_s, side_order) on public.session_plan_items to mcp_connector;

-- One item's share of a round, as expandSessionSteps adds it up: the work, the
-- rests between repeats, and the 3 s switch between sides of a timed movement
-- that repeats. A movement done once keeps the estimate it always had, which
-- leaves its one switch out.
create or replace function private.session_item_seconds(
  p_kind text,
  p_duration_s integer,
  p_per_side boolean,
  p_repeats integer,
  p_rest_s integer,
  p_side_order text
)
returns integer
language sql
immutable
set search_path = ''
as $$
  select greatest(coalesce(p_duration_s, 0), 0) * p_repeats * (case when p_per_side then 2 else 1 end)
       + coalesce(p_rest_s, 0) * (p_repeats - 1)
         * (case when p_per_side and p_side_order = 'halfway' then 2 else 1 end)
       + case
           when p_repeats = 1 or not p_per_side or p_kind = 'reps' or coalesce(p_duration_s, 0) <= 0 then 0
           when p_side_order = 'halfway' then 3
           when p_rest_s is not null then 3 * p_repeats
           else 3 * (2 * p_repeats - 1)
         end;
$$;

revoke execute on function private.session_item_seconds(text, integer, boolean, integer, integer, text)
  from public, anon, authenticated;

-- From 20280306100000_session_plan_from_club_template.sql.
create or replace function clone_session_template(template_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, private
as $$
declare
  caller uuid := auth.uid();
  tmpl session_plans%rowtype;
  new_plan_id uuid;
  new_block_id uuid;
  block_record record;
  item_record record;
begin
  if caller is null then
    raise exception 'clone_session_template: not authenticated';
  end if;

  perform enforce_create_rate_limit('clone_session_template', caller, 20, 3600);

  select * into tmpl from session_plans where id = template_id;
  if not found then
    raise exception 'clone_session_template: template not found';
  end if;

  if tmpl.author_id <> caller
     and not (tmpl.club_id is not null and is_club_member(tmpl.club_id))
  then
    raise exception 'clone_session_template: not authorised to clone template %', template_id;
  end if;

  insert into session_plans (
    author_id, club_id, title, discipline, equipment, est_duration_min, is_public,
    wait_between_steps, checkin_label, from_club_template
  )
  values (
    caller, null, tmpl.title, tmpl.discipline, tmpl.equipment, tmpl.est_duration_min, false,
    tmpl.wait_between_steps, tmpl.checkin_label,
    tmpl.from_club_template or tmpl.club_id is not null or tmpl.author_id <> caller
  )
  returning id into new_plan_id;

  for block_record in
    select * from session_plan_blocks where plan_id = template_id order by position
  loop
    insert into session_plan_blocks (
      plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s
    )
    values (
      new_plan_id, block_record.position, block_record.name, block_record.rounds,
      block_record.rest_between_s, block_record.rest_between_rounds_s
    )
    returning id into new_block_id;

    for item_record in
      select * from session_plan_items
      where plan_id = template_id and block_id = block_record.id
      order by position
    loop
      insert into session_plan_items (
        plan_id, block_id, position, movement_name, kind,
        duration_s, reps, per_side, tempo, cue, repeats, rest_s, side_order
      )
      values (
        new_plan_id, new_block_id, item_record.position, item_record.movement_name,
        item_record.kind, item_record.duration_s, item_record.reps,
        item_record.per_side, item_record.tempo, item_record.cue,
        item_record.repeats, item_record.rest_s, item_record.side_order
      );
    end loop;
  end loop;

  for item_record in
    select * from session_plan_items
    where plan_id = template_id and block_id is null
    order by position
  loop
    insert into session_plan_items (
      plan_id, block_id, position, movement_name, kind,
      duration_s, reps, per_side, tempo, cue, repeats, rest_s, side_order
    )
    values (
      new_plan_id, null, item_record.position, item_record.movement_name,
      item_record.kind, item_record.duration_s, item_record.reps,
      item_record.per_side, item_record.tempo, item_record.cue,
        item_record.repeats, item_record.rest_s, item_record.side_order
    );
  end loop;

  return new_plan_id;
end;
$$;

revoke execute on function clone_session_template(uuid) from public, anon;
grant execute on function clone_session_template(uuid) to authenticated;

-- From 20280306120000_save_session_plan.sql.
create or replace function public.save_session_plan(
  p_id uuid,
  p_expected_updated_at timestamptz,
  payload jsonb
)
returns table (status text, updated_at timestamptz)
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_updated_at timestamptz;
  v_row jsonb;
  v_id uuid;
  v_position integer;
  v_block_id uuid;
  v_block_ids uuid[] := '{}';
  v_item_ids uuid[] := '{}';
begin
  select p.updated_at into v_updated_at
    from public.session_plans p
   where p.id = p_id
     for update;
  if not found then
    return query select 'gone'::text, null::timestamptz;
    return;
  end if;
  if v_updated_at is distinct from p_expected_updated_at then
    return query select 'changed'::text, v_updated_at;
    return;
  end if;

  update public.session_plans p
     set title = btrim(payload ->> 'title'),
         discipline = nullif(btrim(payload ->> 'discipline'), ''),
         equipment = nullif(btrim(payload ->> 'equipment'), ''),
         is_public = (payload ->> 'is_public')::boolean,
         wait_between_steps = (payload ->> 'wait_between_steps')::boolean,
         checkin_label = nullif(btrim(payload ->> 'checkin_label'), ''),
         est_duration_min = (payload ->> 'est_duration_min')::integer,
         updated_at = now()
   where p.id = p_id;

  for v_row, v_position in
    select e.value, (e.ordinality - 1)::integer
      from jsonb_array_elements(payload -> 'blocks') with ordinality e
     order by e.ordinality
  loop
    v_id := null;
    update public.session_plan_blocks b
       set position = v_position,
           name = nullif(btrim(v_row ->> 'name'), ''),
           rounds = (v_row ->> 'rounds')::integer,
           rest_between_s = (v_row ->> 'rest_between_s')::integer,
           rest_between_rounds_s = (v_row ->> 'rest_between_rounds_s')::integer
     where b.id = (v_row ->> 'id')::uuid and b.plan_id = p_id
    returning b.id into v_id;
    if v_id is null then
      insert into public.session_plan_blocks as b (
        plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s
      )
      values (
        p_id, v_position, nullif(btrim(v_row ->> 'name'), ''), (v_row ->> 'rounds')::integer,
        (v_row ->> 'rest_between_s')::integer, (v_row ->> 'rest_between_rounds_s')::integer
      )
      returning b.id into v_id;
    end if;
    v_block_ids := v_block_ids || v_id;
  end loop;

  for v_row, v_position in
    select e.value, (e.ordinality - 1)::integer
      from jsonb_array_elements(payload -> 'items') with ordinality e
     order by e.ordinality
  loop
    v_block_id := v_block_ids[(v_row ->> 'block_index')::integer + 1];
    v_id := null;
    update public.session_plan_items i
       set block_id = v_block_id, position = v_position,
           movement_name = btrim(v_row ->> 'movement_name'), kind = v_row ->> 'kind',
           duration_s = (v_row ->> 'duration_s')::integer, reps = (v_row ->> 'reps')::integer,
           per_side = (v_row ->> 'per_side')::boolean,
           tempo = nullif(btrim(v_row ->> 'tempo'), ''), cue = nullif(btrim(v_row ->> 'cue'), ''),
           repeats = case when v_row ->> 'kind' = 'rest' then 1
                          when v_row ? 'repeats' then coalesce((v_row ->> 'repeats')::integer, 1)
                          else i.repeats end,
           rest_s = case when v_row ->> 'kind' = 'rest' then null
                         when v_row ? 'rest_s' then (v_row ->> 'rest_s')::integer
                         else i.rest_s end,
           side_order = case when v_row ? 'side_order' then coalesce(v_row ->> 'side_order', 'alternate')
                             else i.side_order end
     where i.id = (v_row ->> 'id')::uuid and i.plan_id = p_id
       and not (i.id = any(v_item_ids))
    returning i.id into v_id;
    if v_id is null then
      insert into public.session_plan_items as i (
        plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue,
        repeats, rest_s, side_order
      )
      values (
        p_id, v_block_id, v_position, btrim(v_row ->> 'movement_name'), v_row ->> 'kind',
        (v_row ->> 'duration_s')::integer, (v_row ->> 'reps')::integer, (v_row ->> 'per_side')::boolean,
        nullif(btrim(v_row ->> 'tempo'), ''), nullif(btrim(v_row ->> 'cue'), ''),
        case when v_row ->> 'kind' = 'rest' then 1 else coalesce((v_row ->> 'repeats')::integer, 1) end,
        case when v_row ->> 'kind' = 'rest' then null else (v_row ->> 'rest_s')::integer end,
        coalesce(v_row ->> 'side_order', 'alternate')
      )
      returning i.id into v_id;
    end if;
    v_item_ids := v_item_ids || v_id;
  end loop;

  -- Items first: a removed block's cascade must not take a moved item along.
  delete from public.session_plan_items i where i.plan_id = p_id and not (i.id = any(v_item_ids));
  delete from public.session_plan_blocks b where b.plan_id = p_id and not (b.id = any(v_block_ids));

  return query select 'saved'::text, p.updated_at from public.session_plans p where p.id = p_id;
end;
$$;

revoke execute on function public.save_session_plan(uuid, timestamptz, jsonb) from public, anon;
grant execute on function public.save_session_plan(uuid, timestamptz, jsonb) to authenticated, service_role;

-- From 20280327100000_mcp_refusals_any_connected_app.sql.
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
  v_repeats integer;
  v_rest_s integer;
  v_side_order text;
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
        array['item_id', 'movement_name', 'kind', 'duration_s', 'reps', 'per_side', 'cue', 'tempo',
              'repeats', 'rest_s', 'side_order']);

      v_given_id := private.mcp_plan_id(v_item -> 'item_id', v_where, 'item_id');
      v_item := v_item - 'item_id';
      v_stored := null;
      if v_given_id is not null then
        if v_given_id = any(v_kept_items) then
          raise exception '%: item_id % appears twice', v_where, v_given_id using errcode = 'MCPV1';
        end if;
        select jsonb_build_object('movement_name', i.movement_name, 'kind', i.kind, 'duration_s', i.duration_s,
                                  'reps', i.reps, 'per_side', i.per_side, 'cue', i.cue, 'tempo', i.tempo,
                                  'repeats', i.repeats, 'rest_s', i.rest_s, 'side_order', i.side_order)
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
        v_repeats := (v_stored ->> 'repeats')::integer;
        v_rest_s := (v_stored ->> 'rest_s')::integer;
        v_side_order := v_stored ->> 'side_order';
      else
        if v_stored is not null then
          -- A changed kind takes its measure along: a hold turned into reps
          -- must not be refused over the seconds it no longer has.
          if v_item ? 'kind' and v_item ->> 'kind' is distinct from v_stored ->> 'kind' then
            v_stored := v_stored - case when v_item ->> 'kind' = 'reps' then 'duration_s' else 'reps' end;
            if v_item ->> 'kind' = 'rest' then
              v_stored := v_stored - array['per_side', 'repeats', 'rest_s', 'side_order'];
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

        v_repeats := coalesce(private.mcp_plan_int(v_item -> 'repeats', v_where, 'repeats', 1, 20), 1);
        v_rest_s := private.mcp_plan_int(v_item -> 'rest_s', v_where, 'rest_s', 1, 600);
        if v_kind = 'rest' and (v_repeats > 1 or v_rest_s is not null) then
          raise exception '%: a rest takes duration_s only, not repeats or rest_s', v_where using errcode = 'MCPV1';
        end if;
        v_side_order := coalesce(v_item ->> 'side_order', 'alternate');
        if v_side_order not in ('alternate', 'halfway') then
          raise exception '%: side_order must be alternate or halfway', v_where using errcode = 'MCPV1';
        end if;

        v_tempo := private.mcp_plan_text(v_item -> 'tempo', v_where, 'tempo', 16);
        v_cue := private.mcp_plan_text(v_item -> 'cue', v_where, 'cue', 500);
      end if;

      if v_given_id is not null then
        v_item_id := v_given_id;
        update public.session_plan_items i
           set block_id = v_block_id, position = v_position, movement_name = v_movement,
               kind = v_kind, duration_s = v_duration, reps = v_reps, per_side = v_per_side,
               tempo = v_tempo, cue = v_cue,
               repeats = v_repeats, rest_s = v_rest_s, side_order = v_side_order
         where i.id = v_given_id;
      else
        insert into public.session_plan_items (
          plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue,
          repeats, rest_s, side_order
        )
        values (
          p_plan_id, v_block_id, v_position, v_movement, v_kind, v_duration, v_reps, v_per_side,
          v_tempo, v_cue, v_repeats, v_rest_s, v_side_order
        )
        returning id into v_item_id;
      end if;
      v_kept_items := v_kept_items || v_item_id;
      v_position := v_position + 1;

      v_round_s := v_round_s
        + private.session_item_seconds(v_kind, v_duration, v_per_side, v_repeats, v_rest_s, v_side_order);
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

revoke execute on function private.mcp_write_session_plan(uuid, jsonb, boolean) from public, anon, authenticated;

-- From 20280306110000_mcp_session_plan_round_trip.sql.
create or replace function private.mcp_session_plan_misfiled(p_plan_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  with moves as (
    select private.session_item_seconds(i.kind, i.duration_s, i.per_side, i.repeats, i.rest_s, i.side_order)
             * coalesce(b.rounds, 1) as secs,
           (i.movement_name ~* '\y(run|runs|running|jog|jogs|jogging|treadmill|laufen|dauerlauf|joggen|courir|correr|corrida|trotar|trote)\y|ランニング|ジョギング'
             and i.movement_name !~* '\y(pre|post|before|after)[- ]+((your|the|a|an|easy|long)[ ]+)*(run|runs|running|jog|jogging)\y'
             and i.movement_name !~* '\y(in place|on the spot|running man|run[- ]?throughs?|arms?|stretch(es)?|lunges?|planks?|drills?|pose|swings?|mobility|opener|squats?|bridges?|raises?|holds?)\y'
           ) as is_run,
           i.movement_name ~* '^\s*((easy|brisk|recovery|slow|light|active)\s+)*walk(ing)?(\s+(break|recovery|easy|slowly|briskly))*\s*$' as is_walk,
           (i.movement_name || ' ' || coalesce(i.cue, '')) ~*
             '\d\s*(kg|kgs|kilos?|lbs?|pounds?)\y|\d\s*%\s*(of\s+)?(1\s*rm|e1rm|max)\y' as is_loaded
      from public.session_plan_items i
      left join public.session_plan_blocks b on b.id = i.block_id
     where i.plan_id = p_plan_id and i.kind <> 'rest'
  ), t as (
    select count(*) as n,
           count(*) filter (where is_run) as runs,
           count(*) filter (where is_run or is_walk) as on_foot,
           coalesce(sum(secs), 0) as secs,
           coalesce(sum(secs) filter (where is_run or is_walk), 0) as foot_secs,
           count(*) filter (where is_loaded) as loaded
      from moves
  )
  select case
           when runs > 0 and (on_foot = n or (foot_secs >= 600 and foot_secs * 2 > secs)) then 'run'
           when loaded > 0 and (loaded = n or (loaded >= 2 and loaded * 2 >= n)) then 'lifting'
         end
    from t;
$$;

revoke execute on function private.mcp_session_plan_misfiled(uuid) from public, anon, authenticated;
