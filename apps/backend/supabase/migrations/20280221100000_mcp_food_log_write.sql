-- The Claude connector logs food to the runner's own food log (issue #1659,
-- decisions § 3044).
--
-- The `mcp_connector` role (20280219100000, decisions § 3036) keeps no write
-- privilege on food_log. Its one food write is public.mcp_log_food(payload),
-- a SECURITY DEFINER function that checks, before writing a row:
--
--   * the caller is the connector role with a live grant session
--     (private.mcp_session_live(), the predicate the role's read policies use);
--   * the `mcp_food_write` feature flag is on AND the `mcp_food_log` flag is
--     on: logging is the read's sign-off and then some, so it never opens
--     while the read is closed. No migration writes either row, so every
--     environment starts closed; seed.sql opens both for local stacks and CI,
--     prod_config.json keeps them off until their sign-offs;
--   * the runner has health-data consent on record
--     (private.health_data_consented). food_log's own trigger
--     (20271227100004) refuses the row without it as well; this check gives
--     Claude a sentence instead of a 42501;
--   * the payload passes the rules below, each refusal naming the entry.
--
-- payload: { started_at?, meal_slot?, request_id?,
--            entries: [{ item_name, meal_slot?, calories?, protein_g?,
--                        carbs_g?, fat_g? }] }
--
-- One call logs one meal: 1 to 20 entries sharing one time (default now),
-- each with an optional meal slot of its own over the call's. A time must
-- carry its offset (Z or +hh:mm): a bare '2026-12-18T07:30:00' or
-- '2026-12-18' would be read in the server's zone and land the meal on the
-- wrong day, so it is refused here as well as in the handler. The time may be
-- at most a day ahead (a runner logging tomorrow's breakfast across a time
-- zone) and at most 30 days back, the window the app's own log page edits.
-- Each entry gets exactly the fields the web's insert sets (data.ts
-- logMealTemplate): user_id is the token's user, never a payload field;
-- is_public stays false, so nothing Claude logs is shared; last_modified_at
-- is now, so the mobile store's newer-wins sync takes the row. external_id is
-- null unless the call names a request_id: then entry n is stored as
-- 'mcp:<request_id>:<n>', a namespace apart from the catalogue's
-- '<source>:<code>' ids, under food_log's existing unique
-- (user_id, external_id) index, and a later call naming the same request_id
-- returns those rows (repeated = true) instead of logging the meal again or
-- spending the daily count. A transaction-scoped advisory lock on the user and
-- the request_id makes a concurrent repeat wait and read the first call's rows. Calories 0 to 10000 and each
-- macro 0 to 1000 g an entry, rounded to the column's one decimal: past
-- those a number is a unit or decimal slip, not a meal.
--
-- Creates have their own ceiling beside the per-call one (20280220120000):
-- 100 entries a UTC day on the shared rate_limits counter
-- (mcp_food_log_create_day), counted per entry so a batch cannot multiply
-- it. A day of eating is a few dozen entries at most; 100 bounds what a
-- looping or prompt-injected client can write into a health record. The
-- bucket is server-only (scripts/check_shared_constants.mjs
-- SERVER_ONLY_BUCKETS): its refusal is worded here for Claude. A refusal
-- raises, so it rolls back every count and row of the call.
--
-- Errors reuse the session plan writes' SQLSTATEs (20280220110000):
--   MCPV1 invalid payload
--   MCPF1 writes off, the grant's session gone, or no health-data consent
--   MCPL1 the daily entry limit
--
-- Lock: functions and grants only; no table is touched
-- (docs/backend/migration_locks.md).

-- ─────────────────────────── Flag ───────────────────────────

create or replace function private.mcp_food_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'mcp_food_write'),
    false
  );
$$;

-- The handler reads the flag with the connector's others, once a request,
-- through public.mcp_tool_flags() (key `food_write`, 20280221130000), and
-- registers log_food only when `food_log` is on as well.
revoke execute on function private.mcp_food_write_enabled() from public, anon, authenticated;
grant execute on function private.mcp_food_write_enabled() to service_role;

-- ─────────────────────────── Payload helpers ───────────────────────────

-- Optional number within [0, p_max], rounded to one decimal; null when absent.
create or replace function private.mcp_food_amount(p_value jsonb, p_where text, p_field text, p_max numeric)
returns numeric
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
    raise exception '%: % must be a number', p_where, p_field using errcode = 'MCPV1';
  end if;
  v := (p_value #>> '{}')::numeric;
  if v < 0 or v > p_max then
    raise exception '%: % must be from 0 to %', p_where, p_field, p_max using errcode = 'MCPV1';
  end if;
  return round(v, 1);
end;
$$;

revoke execute on function private.mcp_food_amount(jsonb, text, text, numeric) from public, anon, authenticated;

-- Optional meal slot; null when absent.
create or replace function private.mcp_food_slot(p_value jsonb, p_where text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_value) <> 'string'
     or (p_value #>> '{}') not in ('breakfast', 'lunch', 'dinner', 'snack') then
    raise exception '%: meal_slot must be breakfast, lunch, dinner or snack', p_where using errcode = 'MCPV1';
  end if;
  return p_value #>> '{}';
end;
$$;

revoke execute on function private.mcp_food_slot(jsonb, text) from public, anon, authenticated;

-- ─────────────────────────── Write ───────────────────────────

create or replace function public.mcp_log_food(payload jsonb)
returns table (
  item_name text,
  meal_slot text,
  started_at timestamptz,
  calories numeric,
  protein_g numeric,
  carbs_g numeric,
  fat_g numeric,
  repeated boolean
)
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
  v_entry jsonb;
  v_i integer;
  v_where text;
  v_name text;
  v_allowed boolean;
  v_retry integer;
  v_ids uuid[] := '{}';
  v_id uuid;
  v_request text;
  v_prefix text;
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_food_write_enabled() or not private.mcp_food_log_enabled() then
    raise exception 'Logging food from Claude is not switched on.'
      using errcode = 'MCPF1';
  end if;
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to log food from Claude.'
      using errcode = 'MCPF1';
  end if;

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;

  if payload ? 'request_id' and jsonb_typeof(payload -> 'request_id') <> 'null' then
    if jsonb_typeof(payload -> 'request_id') <> 'string'
       or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
      raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
    end if;
    v_request := payload ->> 'request_id';
    v_prefix := 'mcp:' || v_request || ':';
    perform pg_advisory_xact_lock(hashtextextended('mcp_log_food:' || v_uid || ':' || v_request, 0));
    if exists (
      select 1 from public.food_log f
       where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
    ) then
      return query
        select f.item_name, f.meal_slot, f.started_at, f.calories, f.protein_g, f.carbs_g, f.fat_g, true
          from public.food_log f
         where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
         order by substr(f.external_id, length(v_prefix) + 1)::integer;
      return;
    end if;
  end if;

  if payload -> 'started_at' is null or jsonb_typeof(payload -> 'started_at') = 'null' then
    v_at := v_now;
  else
    if jsonb_typeof(payload -> 'started_at') <> 'string' then
      raise exception 'started_at must be a date and time' using errcode = 'MCPV1';
    end if;
    begin
      v_at := (payload ->> 'started_at')::timestamptz;
    exception when others then
      raise exception 'started_at must be a date and time, e.g. 2026-12-18T12:30:00Z' using errcode = 'MCPV1';
    end;
    if (payload ->> 'started_at') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?\s*(Z|z|[+-]\d{2}(:?\d{2})?)$' then
      raise exception 'started_at must be a date and time with its offset, e.g. 2026-12-18T12:30:00-05:00' using errcode = 'MCPV1';
    end if;
    if v_at > v_now + interval '1 day' then
      raise exception 'started_at is more than a day ahead' using errcode = 'MCPV1';
    end if;
    if v_at < v_now - interval '30 days' then
      raise exception 'started_at is more than 30 days ago; log older meals in Threkir' using errcode = 'MCPV1';
    end if;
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
    v_entry := v_entries -> v_i;
    v_where := 'entry ' || (v_i + 1);
    if jsonb_typeof(v_entry) <> 'object' then
      raise exception '%: must be an object', v_where using errcode = 'MCPV1';
    end if;
    v_name := private.mcp_plan_text(v_entry -> 'item_name', v_where, 'item_name', 200);
    if v_name is null then
      raise exception '%: needs item_name', v_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_food_slot(v_entry -> 'meal_slot', v_where);
    perform private.mcp_food_amount(v_entry -> 'calories', v_where, 'calories', 10000);
    perform private.mcp_food_amount(v_entry -> 'protein_g', v_where, 'protein_g', 1000);
    perform private.mcp_food_amount(v_entry -> 'carbs_g', v_where, 'carbs_g', 1000);
    perform private.mcp_food_amount(v_entry -> 'fat_g', v_where, 'fat_g', 1000);
  end loop;

  for v_i in 1 .. jsonb_array_length(v_entries) loop
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(v_uid, 'mcp_food_log_create_day', c_entries_a_day, 86400) c;
    if not v_allowed then
      v_retry := greatest(coalesce(v_retry, 0), 60);
      raise exception 'Claude can log at most % food entries a day; nothing was logged. Try again in %, or log it in Threkir.',
        c_entries_a_day,
        case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
             else ceil(v_retry / 60.0)::integer || ' minute(s)' end
        using errcode = 'MCPL1';
    end if;
  end loop;

  for v_i in 0 .. jsonb_array_length(v_entries) - 1 loop
    v_entry := v_entries -> v_i;
    v_where := 'entry ' || (v_i + 1);
    insert into public.food_log as f (
      user_id, item_name, meal_slot, started_at,
      calories, protein_g, carbs_g, fat_g,
      is_public, external_id, last_modified_at
    ) values (
      v_uid,
      private.mcp_plan_text(v_entry -> 'item_name', v_where, 'item_name', 200),
      coalesce(private.mcp_food_slot(v_entry -> 'meal_slot', v_where), v_slot),
      v_at,
      private.mcp_food_amount(v_entry -> 'calories', v_where, 'calories', 10000),
      private.mcp_food_amount(v_entry -> 'protein_g', v_where, 'protein_g', 1000),
      private.mcp_food_amount(v_entry -> 'carbs_g', v_where, 'carbs_g', 1000),
      private.mcp_food_amount(v_entry -> 'fat_g', v_where, 'fat_g', 1000),
      false,
      case when v_prefix is null then null else v_prefix || (v_i + 1) end,
      v_now
    )
    returning f.id into v_id;
    v_ids := v_ids || v_id;
  end loop;

  return query
    select f.item_name, f.meal_slot, f.started_at, f.calories, f.protein_g, f.carbs_g, f.fat_g, false
      from public.food_log f
      join unnest(v_ids) with ordinality as k(id, n) on k.id = f.id
     order by k.n;
end;
$$;

revoke execute on function public.mcp_log_food(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_food(jsonb) to mcp_connector, service_role;
