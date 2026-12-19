-- The Claude connector writes the runner's own session plans (issue #1658,
-- decisions § 3042).
--
-- The `mcp_connector` role (20280219100000, decisions § 3036) keeps no write
-- privilege on any table. Its three writes are SECURITY DEFINER functions that
-- each check, before touching a row:
--
--   * the caller is the connector role with a live grant session
--     (private.mcp_session_live(), the predicate the role's read policies use);
--   * the `mcp_plan_write` feature flag is on. No migration writes the row, so
--     every environment starts closed; seed.sql opens it for local stacks and
--     CI, prod_config.json keeps it off until its sign-off;
--   * the plan is the caller's own personal plan (author_id = auth.uid(), no
--     club_id): a club template or a coach's plan is refused as not found;
--   * an update or delete also leaves alone a plan the runner shares publicly
--     (its text would go out under their name) and a plan a club class
--     (events.session_plan_id) follows (its attendees would follow the
--     change, or lose the plan); each is refused with its own message;
--   * a create stays inside two limits: 200 personal plans in all, and 50
--     creates a UTC day on the shared rate_limits counter
--     (mcp_session_plan_create_day);
--   * the payload passes the same rules the web editor enforces, with a
--     message naming the block and item ("block 1, item 3: hold needs
--     duration_s") that the tool hands straight back to Claude.
--
-- Update writes the whole plan, as the web's save does, and refuses when
-- `updated_at` has moved since Claude read the plan. A block or item that
-- carries the block_id / item_id get_session_plan returned is updated in
-- place, so its id survives: the follow-along runner resumes by step key
-- `<item id>:<round>[:side]` (decisions § 3040), and a replace that minted new
-- ids would forfeit every resume. An id that is not this plan's is refused;
-- one without an id is inserted; a row the payload leaves out is deleted. Delete
-- is a hard delete, as the web's is: follow-along workouts name the plan only
-- in gym_workouts.metadata, carry their own title and step results, and keep
-- them after the plan goes (decisions § 3042 records why no archive column).
--
-- Creates have their own ceiling beside the per-call one (20280220120000):
-- a call budget of 1000 a day would otherwise let a looping or
-- prompt-injected client fill the account with a thousand plans a day. 50 a
-- day is far past anyone building routines with Claude (a week's programme is
-- a handful); 200 in all is several times the largest personal library a
-- runner keeps, and keeps the plan list every client loads bounded. The
-- bucket is server-only (scripts/check_shared_constants.mjs
-- SERVER_ONLY_BUCKETS): its refusal is worded here for Claude, never by an
-- app client. A refusal raises, so it rolls back its own count and spends
-- nothing; the counter row's lock also serialises one user's creates, so two
-- at once cannot both pass the 200 count.
--
-- Errors carry their own SQLSTATE so the tool can tell them apart:
--   MCPV1 invalid payload   MCPC1 stale updated_at   MCPN1 no such own plan
--   MCPF1 writes off or the grant's session gone
--   MCPP1 a public plan or one a club class follows   MCPL1 a create limit
--
-- Lock: functions and grants only; no table is touched
-- (docs/backend/migration_locks.md).

-- ─────────────────────────── Flag ───────────────────────────

create or replace function private.mcp_plan_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'mcp_plan_write'),
    false
  );
$$;

revoke execute on function private.mcp_plan_write_enabled() from public, anon, authenticated;
grant execute on function private.mcp_plan_write_enabled() to service_role;

-- The handler asks this before it registers the write tools for a request.
create or replace function public.mcp_plan_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.mcp_plan_write_enabled();
$$;

revoke execute on function public.mcp_plan_write_enabled() from public, anon, authenticated;
grant execute on function public.mcp_plan_write_enabled() to mcp_connector, service_role;

-- ─────────────────────────── Shared checks ───────────────────────────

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
    raise exception 'Changing session plans from Claude is not switched on.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.mcp_plan_write_gate() from public, anon, authenticated;

-- Optional trimmed text: null when absent or blank, refused past p_max.
create or replace function private.mcp_plan_text(p_value jsonb, p_where text, p_field text, p_max integer)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v text;
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_value) <> 'string' then
    raise exception '%: % must be text', p_where, p_field using errcode = 'MCPV1';
  end if;
  v := btrim(p_value #>> '{}');
  if v = '' then
    return null;
  end if;
  if char_length(v) > p_max then
    raise exception '%: % is longer than % characters', p_where, p_field, p_max using errcode = 'MCPV1';
  end if;
  return v;
end;
$$;

-- Optional whole number within [p_min, p_max]; null when absent.
create or replace function private.mcp_plan_int(p_value jsonb, p_where text, p_field text, p_min integer, p_max integer)
returns integer
language plpgsql
immutable
set search_path = ''
as $$
declare
  v numeric;
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_value) <> 'number' then
    raise exception '%: % must be a whole number', p_where, p_field using errcode = 'MCPV1';
  end if;
  v := (p_value #>> '{}')::numeric;
  if v <> trunc(v) or v < p_min or v > p_max then
    raise exception '%: % must be a whole number from % to %', p_where, p_field, p_min, p_max
      using errcode = 'MCPV1';
  end if;
  return v::integer;
end;
$$;

revoke execute on function private.mcp_plan_text(jsonb, text, text, integer) from public, anon, authenticated;
revoke execute on function private.mcp_plan_int(jsonb, text, text, integer, integer) from public, anon, authenticated;

-- Optional id copied from get_session_plan; null when absent.
create or replace function private.mcp_plan_id(p_value jsonb, p_where text, p_field text)
returns uuid
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_value) <> 'string'
     or (p_value #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception '%: % must be an id from get_session_plan', p_where, p_field using errcode = 'MCPV1';
  end if;
  return (p_value #>> '{}')::uuid;
end;
$$;

revoke execute on function private.mcp_plan_id(jsonb, text, text) from public, anon, authenticated;

-- Validates `payload`, writes the head's fields onto plan `p_plan_id` and
-- makes its blocks and items the payload's: a row named by its id is updated
-- in place, a row without one inserted, and every row the payload leaves out
-- deleted. The caller has already checked ownership and locked the plan.
--
-- payload: { title, discipline?, equipment?, wait_between_steps?,
--            blocks: [{ block_id?, name?, rounds?, rest_between_s?,
--                       rest_between_rounds_s?,
--                       items: [{ item_id?, movement_name, kind, duration_s?,
--                                 reps?, per_side?, cue?, tempo? }] }] }
--
-- An item may move to another block of the plan; items get_session_plan
-- showed in its unnamed last group (block_id null) are written into a new
-- block of one round, where expandSessionSteps plays them in the same place.
--
-- est_duration_min follows expandSessionSteps (web session_steps.ts): every
-- timed step's seconds, a per-side item twice, and a block's rests between
-- two non-rest items, then rounded to minutes; null when it comes to 0.
create or replace function private.mcp_write_session_plan(p_plan_id uuid, payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_blocks constant integer := 20;
  c_max_items constant integer := 100;
  v_title text;
  v_wait boolean := true;
  v_blocks jsonb;
  v_items jsonb;
  v_block jsonb;
  v_item jsonb;
  v_bi integer;
  v_ii integer;
  v_where text;
  v_block_where text;
  v_name text;
  v_rounds integer;
  v_rest integer;
  v_rest_rounds integer;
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

  v_title := private.mcp_plan_text(payload -> 'title', 'plan', 'title', 120);
  if v_title is null then
    raise exception 'plan: title is required' using errcode = 'MCPV1';
  end if;

  if payload ? 'wait_between_steps' and jsonb_typeof(payload -> 'wait_between_steps') <> 'null' then
    if jsonb_typeof(payload -> 'wait_between_steps') <> 'boolean' then
      raise exception 'plan: wait_between_steps must be true or false' using errcode = 'MCPV1';
    end if;
    v_wait := (payload ->> 'wait_between_steps')::boolean;
  end if;

  v_blocks := payload -> 'blocks';
  if v_blocks is null or jsonb_typeof(v_blocks) <> 'array' or jsonb_array_length(v_blocks) = 0 then
    raise exception 'plan: at least one block with at least one item is required' using errcode = 'MCPV1';
  end if;
  if jsonb_array_length(v_blocks) > c_max_blocks then
    raise exception 'plan: at most % blocks', c_max_blocks using errcode = 'MCPV1';
  end if;

  update public.session_plans
     set title = v_title,
         discipline = private.mcp_plan_text(payload -> 'discipline', 'plan', 'discipline', 60),
         equipment = private.mcp_plan_text(payload -> 'equipment', 'plan', 'equipment', 120),
         wait_between_steps = v_wait,
         updated_at = now()
   where id = p_plan_id;

  for v_bi in 0 .. jsonb_array_length(v_blocks) - 1 loop
    v_block := v_blocks -> v_bi;
    v_block_where := format('block %s', v_bi + 1);
    if jsonb_typeof(v_block) <> 'object' then
      raise exception '%: must be an object', v_block_where using errcode = 'MCPV1';
    end if;
    v_name := private.mcp_plan_text(v_block -> 'name', v_block_where, 'name', 80);
    v_rounds := coalesce(private.mcp_plan_int(v_block -> 'rounds', v_block_where, 'rounds', 1, 10), 1);
    v_rest := private.mcp_plan_int(v_block -> 'rest_between_s', v_block_where, 'rest_between_s', 0, 600);
    v_rest_rounds := private.mcp_plan_int(
      v_block -> 'rest_between_rounds_s', v_block_where, 'rest_between_rounds_s', 0, 1800);

    v_items := v_block -> 'items';
    if v_items is null or jsonb_typeof(v_items) <> 'array' or jsonb_array_length(v_items) = 0 then
      raise exception '%: needs at least one item', v_block_where using errcode = 'MCPV1';
    end if;
    v_item_count := v_item_count + jsonb_array_length(v_items);
    if v_item_count > c_max_items then
      raise exception 'plan: at most % items in all', c_max_items using errcode = 'MCPV1';
    end if;

    v_given_id := private.mcp_plan_id(v_block -> 'block_id', v_block_where, 'block_id');
    v_block_id := null;
    if v_given_id is not null then
      if v_given_id = any(v_kept_blocks) then
        raise exception '%: block_id % appears twice', v_block_where, v_given_id using errcode = 'MCPV1';
      end if;
      update public.session_plan_blocks b
         set position = v_bi, name = v_name, rounds = v_rounds,
             rest_between_s = v_rest, rest_between_rounds_s = v_rest_rounds
       where b.id = v_given_id and b.plan_id = p_plan_id
      returning b.id into v_block_id;
      if v_block_id is null then
        raise exception '%: block_id % is not a block of this plan', v_block_where, v_given_id
          using errcode = 'MCPV1';
      end if;
    else
      insert into public.session_plan_blocks (plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s)
      values (p_plan_id, v_bi, v_name, v_rounds, v_rest, v_rest_rounds)
      returning id into v_block_id;
    end if;
    v_kept_blocks := v_kept_blocks || v_block_id;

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
      v_movement := private.mcp_plan_text(v_item -> 'movement_name', v_where, 'movement_name', 120);
      if v_movement is null then
        raise exception '%: movement_name is required', v_where using errcode = 'MCPV1';
      end if;
      v_kind := coalesce(v_item ->> 'kind', '');
      if v_kind not in ('hold', 'reps', 'flow', 'rest') then
        raise exception '%: kind must be hold, reps, flow or rest', v_where using errcode = 'MCPV1';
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
        -- The editor's rule: only a rest must be timed; a hold or flow with
        -- no duration_s runs until Done, and refusing it would leave Claude
        -- unable to edit a plan the editor saved.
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

      v_tempo := private.mcp_plan_text(v_item -> 'tempo', v_where, 'tempo', 60);
      v_cue := private.mcp_plan_text(v_item -> 'cue', v_where, 'cue', 300);
      v_given_id := private.mcp_plan_id(v_item -> 'item_id', v_where, 'item_id');
      v_item_id := null;
      if v_given_id is not null then
        if v_given_id = any(v_kept_items) then
          raise exception '%: item_id % appears twice', v_where, v_given_id using errcode = 'MCPV1';
        end if;
        update public.session_plan_items i
           set block_id = v_block_id, position = v_position, movement_name = v_movement,
               kind = v_kind, duration_s = v_duration, reps = v_reps, per_side = v_per_side,
               tempo = v_tempo, cue = v_cue
         where i.id = v_given_id and i.plan_id = p_plan_id
        returning i.id into v_item_id;
        if v_item_id is null then
          raise exception '%: item_id % is not an item of this plan', v_where, v_given_id
            using errcode = 'MCPV1';
        end if;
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

revoke execute on function private.mcp_write_session_plan(uuid, jsonb) from public, anon, authenticated;

-- Refuses an update or delete of a plan the runner shares publicly or that a
-- club class follows. The caller holds the plan's row lock (FOR UPDATE), which
-- conflicts with the FOR KEY SHARE an events insert or update takes on the
-- plan it names, so no class can attach the plan between this check and the
-- write.
create or replace function private.mcp_plan_write_protected(p_id uuid, p_is_public boolean)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_is_public then
    raise exception 'This plan is shared publicly; make it private in Threkir before Claude can change it.'
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.events e where e.session_plan_id = p_id) then
    raise exception 'A club class follows this plan, so changing or deleting it would change what the class follows; change it in Threkir, or detach it from the class first.'
      using errcode = 'MCPP1';
  end if;
end;
$$;

revoke execute on function private.mcp_plan_write_protected(uuid, boolean) from public, anon, authenticated;

-- ─────────────────────────── The three writes ───────────────────────────

create or replace function public.mcp_create_session_plan(payload jsonb)
returns table (id uuid, updated_at timestamptz)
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
begin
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

  perform private.mcp_write_session_plan(v_id, payload);

  return query select p.id, p.updated_at from public.session_plans p where p.id = v_id;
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

  perform private.mcp_write_session_plan(p_id, payload);

  return query select p.id, p.updated_at from public.session_plans p where p.id = p_id;
end;
$$;

create or replace function public.mcp_delete_session_plan(p_id uuid)
returns table (id uuid, title text, sessions_kept integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_plan_write_gate();
  v_title text;
  v_is_public boolean;
  v_kept integer;
begin
  select p.title, p.is_public into v_title, v_is_public
    from public.session_plans p
   where p.id = p_id and p.author_id = v_uid and p.club_id is null
     for update;
  if not found then
    raise exception 'No session plan of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform private.mcp_plan_write_protected(p_id, v_is_public);

  select count(*)::integer into v_kept
    from public.gym_workouts g
   where g.user_id = v_uid and g.metadata ->> 'session_plan_id' = p_id::text;

  delete from public.session_plans p where p.id = p_id;

  return query select p_id, v_title, v_kept;
end;
$$;

revoke execute on function public.mcp_create_session_plan(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_update_session_plan(uuid, timestamptz, jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_delete_session_plan(uuid) from public, anon, authenticated;
grant execute on function public.mcp_create_session_plan(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_update_session_plan(uuid, timestamptz, jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_delete_session_plan(uuid) to mcp_connector, service_role;
