-- The connector's session plan writes, second pass (decisions § 3110).
-- 20280220110000 stays the base: the gate, the ownership and protection
-- checks, the limits and the SQLSTATEs are unchanged. What changes:
--
--   * An update writes only what the payload names. A field left out, at any
--     level, keeps its stored value; null clears it (rounds go back to 1,
--     per_side to false; a null wait_between_steps keeps the stored choice).
--     Without `blocks` the sequence is not touched at all. Within `blocks` the
--     list is still the whole list: a block or item not named is deleted.
--   * A plan read with get_session_plan and sent back unchanged is stored
--     unchanged. An item equal to its stored row is never re-validated, so a
--     value the editor saved outside Claude's limits survives; a trailing
--     group sent back with `block_id: null`, no name, one round and no rests
--     stays blockless instead of becoming a block.
--   * An unknown field is refused by name, in the plan, a block or an item.
--     It used to be dropped, so a squat's weight vanished with a "saved".
--   * A plan the read returns whole can be sent back: a block the editor saved
--     with no moves is kept, and an update may hold as many blocks and items
--     as the plan already has, up to the 300 the read returns. Past that an
--     update may change only the plan's own fields.
--   * The length limits are the tables' own (20270503000001). The tempo limit
--     was 60 here and 16 on the column, so a longer one failed as a database
--     error rather than a message.
--   * A create needs a request_id (refused without one), kept with a hash of the payload in
--     private.mcp_session_plan_requests: a repeat returns the first plan and
--     spends nothing, and the same id with other content is refused.
--   * A create whose moves are a run, or a lifting session with loads, is
--     refused and sent to the training plan or the gym log
--     (private.mcp_session_plan_misfiled). An update is not, so a plan that
--     already holds one can still be read, renamed and saved back.
--
-- public.mcp_session_workouts() returns up to 101 rows, so the tool can read
-- one past its own limit of 100 and say the list was cut.
--
-- public.mcp_session_plan_usage() gives list_session_plans how often and how
-- recently each plan was followed: the role cannot read gym_workouts.metadata.
--
-- Lock: the new table's two foreign keys take a brief SHARE ROW EXCLUSIVE on
-- session_plans and auth.users with nothing to scan; the rest is functions
-- and grants (docs/backend/migration_locks.md).

create table private.mcp_session_plan_requests (
  user_id      uuid not null references auth.users (id) on delete cascade,
  request_id   text not null,
  payload_hash text not null,
  plan_id      uuid references public.session_plans (id) on delete set null,
  created_at   timestamptz not null default now(),
  primary key (user_id, request_id)
);
create index mcp_session_plan_requests_plan on private.mcp_session_plan_requests (plan_id);
alter table private.mcp_session_plan_requests enable row level security;
revoke all on private.mcp_session_plan_requests from public, anon, authenticated;

comment on table private.mcp_session_plan_requests is
  'The request_id of each session plan the Claude connector created, so a retry returns that plan. Rows older than 30 days go with the user''s next create.';

-- ─────────────────────────── Payload helpers ───────────────────────────

create or replace function private.mcp_plan_known_fields(p_obj jsonb, p_where text, p_allowed text[])
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_unknown text[];
begin
  select array_agg(left(k, 60) order by k) into v_unknown
    from jsonb_object_keys(p_obj) k
   where not (k = any(p_allowed));
  if v_unknown is null then
    return;
  end if;
  raise exception '%: unknown field "%"%', p_where, array_to_string(v_unknown, '", "'),
    case when array_to_string(v_unknown, ' ') ~* '(weight|load|kg|lbs?|rpe|1rm)'
         then '; a follow-along plan has no weights, which belong in the runner''s gym log' else '' end
    using errcode = 'MCPV1';
end;
$$;

revoke execute on function private.mcp_plan_known_fields(jsonb, text, text[]) from public, anon, authenticated;

-- ─────────────────────────── The shared write ───────────────────────────

drop function private.mcp_write_session_plan(uuid, jsonb);

-- payload: { title, discipline?, equipment?, wait_between_steps?,
--            blocks: [{ block_id?, name?, rounds?, rest_between_s?,
--                       rest_between_rounds_s?,
--                       items: [{ item_id?, movement_name, kind, duration_s?,
--                                 reps?, per_side?, cue?, tempo? }] }] }
--
-- title and blocks are required of a create (p_create) and optional in an
-- update. The caller has already checked ownership and locked the plan.
--
-- A create holds at most 20 blocks and 100 items, each block at least one
-- item. An update may send back what get_session_plan returned whole: as many
-- blocks (plus the group of items in no block) and items as the plan already
-- has, empty blocks included, and none at all only if the plan has no items;
-- a plan past the 300 items or blocks the read returns cannot take `blocks`.
--
-- est_duration_min follows expandSessionSteps (web session_steps.ts): every
-- timed step's seconds, a per-side item twice, and a block's rests between
-- two non-rest items, then rounded to minutes; null when it comes to 0.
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
      raise exception 'plan: it has more than % moves or blocks, too many to change its moves from Claude; leave blocks out to change only its title, discipline, equipment or wait_between_steps, and change the moves in Threkir',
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

revoke execute on function private.mcp_write_session_plan(uuid, jsonb, boolean) from public, anon, authenticated;

-- ─────────────────────────── Runs and lifting sessions ───────────────────────────

-- Following a plan logs a gym session: it records no run, completes no
-- planned workout and stores no load. So a plan that is really one of those
-- loses what the runner wanted kept. Rests are left out of every count.
--
--   Run: every move is running (or the walks between), or running is at
--   least 10 minutes and more than half of the timed work. A warm-up jog, a
--   "post-run calf stretch" and a "running lunge" are not runs.
--   Lifting: a load (60 kg, 135 lb, 80% of 1RM) in the name or cue of every
--   move, or of at least two that are half of them or more. One weighted move
--   in a mobility routine passes.
--
-- Names are free text in any language; this catches the usual words, and the
-- tool's description carries the rule itself.
create or replace function private.mcp_session_plan_misfiled(p_plan_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  with moves as (
    select coalesce(i.duration_s, 0) * (case when i.per_side then 2 else 1 end) * coalesce(b.rounds, 1) as secs,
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

-- ─────────────────────────── Create and update ───────────────────────────

-- Dropped rather than replaced: the result gains `repeated`.
drop function public.mcp_create_session_plan(jsonb);

create function public.mcp_create_session_plan(payload jsonb)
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
    raise exception 'Claude can create at most % session plans a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;
  if (select count(*) from public.session_plans p
       where p.author_id = v_uid and p.club_id is null) >= c_max_plans then
    raise exception 'You already have % personal session plans, the most Claude can create plans beside; delete some in Threkir before Claude creates another.',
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
      raise exception 'this is a lifting session with loads, and a session plan cannot record weights. It belongs in the runner''s gym log in Threkir as a gym routine. For a circuit to follow along, leave the loads out of the names and cues.'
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

create or replace function public.mcp_update_session_plan(
  p_id uuid,
  p_expected_updated_at timestamptz,
  payload jsonb
)
returns table (id uuid, updated_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_plan_write_gate();
  v_updated_at timestamptz;
  v_is_public boolean;
begin
  select p.updated_at, p.is_public into v_updated_at, v_is_public
    from public.session_plans p
   where p.id = p_id and p.author_id = v_uid and p.club_id is null
     for update;
  if not found then
    raise exception 'No session plan of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform private.mcp_plan_write_protected(p_id, v_is_public);
  if p_expected_updated_at is null or v_updated_at <> p_expected_updated_at then
    raise exception 'The plan changed since you read it (now updated at %); read it again before changing it.',
      v_updated_at using errcode = 'MCPC1';
  end if;

  perform private.mcp_write_session_plan(p_id, payload, false);

  return query select p.id, p.updated_at from public.session_plans p where p.id = p_id;
end;
$$;

revoke execute on function public.mcp_create_session_plan(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_update_session_plan(uuid, timestamptz, jsonb) from public, anon, authenticated;
grant execute on function public.mcp_create_session_plan(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_update_session_plan(uuid, timestamptz, jsonb) to mcp_connector, service_role;

-- ─────────────────────────── One past the list limit ───────────────────────────

-- As 20280220100000 wrote it, but up to 101 rows instead of 100.
create or replace function public.mcp_session_workouts(
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_plan_id text default null,
  p_workout_id uuid default null,
  p_limit integer default 30
)
returns table (
  id uuid,
  started_at timestamptz,
  title text,
  duration_s integer,
  plan_id text,
  adherence jsonb,
  step_results jsonb,
  checkin jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at, g.title, g.duration_s,
         g.metadata ->> 'session_plan_id',
         g.metadata -> 'session_adherence',
         g.metadata -> 'session_step_results',
         case when public.has_health_data_consent()
              then g.metadata -> 'session_checkin'
         end
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and g.metadata ->> 'session_plan_id' is not null
     and (p_workout_id is null or g.id = p_workout_id)
     and (p_from is null or g.started_at >= p_from)
     and (p_to is null or g.started_at < p_to)
     and (p_plan_id is null or g.metadata ->> 'session_plan_id' = p_plan_id)
   order by g.started_at desc
   limit least(greatest(coalesce(p_limit, 30), 1), 101);
$$;

revoke execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  to mcp_connector, service_role;

-- ─────────────────────────── How often each plan is followed ───────────────────────────

create or replace function public.mcp_session_plan_usage()
returns table (plan_id text, last_followed_at timestamptz, times_followed integer)
language sql
stable
security definer
set search_path = ''
as $$
  select g.metadata ->> 'session_plan_id', max(g.started_at), count(*)::integer
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and g.metadata ->> 'session_plan_id' is not null
   group by 1
   order by 2 desc;
$$;

revoke execute on function public.mcp_session_plan_usage() from public, anon, authenticated;
grant execute on function public.mcp_session_plan_usage() to mcp_connector, service_role;
