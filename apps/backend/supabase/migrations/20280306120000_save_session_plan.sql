-- The web editor's save of an existing session plan, in one transaction and
-- only over the version the editor opened (decisions § 3110).
--
-- The editor wrote the plan's head and then its blocks and items in separate
-- requests, without looking at updated_at: it overwrote an edit made
-- meanwhile by Claude or in another tab, and a request that failed halfway
-- left half a plan. This function compares updated_at under the row lock
-- mcp_update_session_plan takes too, so the two writers exclude each other.
--
-- SECURITY INVOKER: the tables' own policies decide who may write. A plan the
-- caller cannot update reads as gone, the same as a deleted one.
--
-- `status` is an answer rather than an error, because both refusals are
-- ordinary outcomes the editor offers a way out of:
--   saved     updated_at is the new version
--   changed   nothing written; updated_at is the version now stored
--   gone      nothing written; updated_at is null
--
-- payload: { title, discipline, equipment, is_public, wait_between_steps,
--            checkin_label, est_duration_min,
--            blocks: [{ id, name, rounds, rest_between_s, rest_between_rounds_s }],
--            items:  [{ id, movement_name, kind, duration_s, reps, per_side,
--                       tempo, cue, block_index }] }
-- A row whose id is still this plan's keeps it (the follow-along resume key,
-- decisions § 3040); any other is inserted. block_index points into blocks.
--
-- Lock: a function and its grants only (docs/backend/migration_locks.md).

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
           tempo = nullif(btrim(v_row ->> 'tempo'), ''), cue = nullif(btrim(v_row ->> 'cue'), '')
     where i.id = (v_row ->> 'id')::uuid and i.plan_id = p_id
       and not (i.id = any(v_item_ids))
    returning i.id into v_id;
    if v_id is null then
      insert into public.session_plan_items as i (
        plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue
      )
      values (
        p_id, v_block_id, v_position, btrim(v_row ->> 'movement_name'), v_row ->> 'kind',
        (v_row ->> 'duration_s')::integer, (v_row ->> 'reps')::integer, (v_row ->> 'per_side')::boolean,
        nullif(btrim(v_row ->> 'tempo'), ''), nullif(btrim(v_row ->> 'cue'), '')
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
