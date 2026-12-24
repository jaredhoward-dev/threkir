-- A connected app lists the runner's own saved meals and recipes and logs one
-- (issue #1684 P5.7, decisions § 3228), behind the `mcp_saved_meals` switch,
-- which no migration turns on.
--
-- The `mcp_connector` role holds no grant on meal_templates, recipes or their
-- items, so each direction is one SECURITY DEFINER function that reads
-- `auth.uid()`.
--
--   * public.mcp_list_saved_meals(): each one's name, meal, how many foods it
--     holds and one serving's calories, protein, carbs and fat, which is every
--     nutrient a saved meal or recipe keeps. A name that mentions heart rate
--     comes back null.
--   * public.mcp_get_saved_meal(id): the same for one, plus its foods, each with
--     the id and amounts an edit needs to name what it keeps. A food's name is
--     held back by the same rule.
--   * public.mcp_log_saved_meal(payload): writes the food_log rows the app
--     writes for the same meal, with their product, so the diary cannot tell
--     them apart but for logged_by_connector and the request's key. Both apps'
--     rules for the meal hold: a meal_slot the runner names wins, as on the
--     phone; without one the saved slot stands, as on the web.
--
-- What a serving is: one serving is what the app's "Log" button writes, a
-- recipe's total divided by its yield and rounded to 0.1, or a saved meal
-- whole. n servings are n times that, rounded to 0.1 again, so two servings
-- hold what two taps would. The arithmetic is double precision in the clients'
-- order, because numeric rounds some ties the other way
-- (fixtures/saved_meal_log_cases.json holds both clients and this to one set
-- of answers).
--
-- A log passes log_food's gate first (its two switches, the 'add' level,
-- consent), then this one's switch and consent page: an entry it writes is
-- corrected and deleted by update_food_entry and delete_food_entry, which must
-- be there. It spends log_food's daily cap and shares its request_id keys and
-- lock. The calories-against-macros check is not made: the figures are the
-- runner's own, not an assistant's.
--
-- Nothing here changes a saved meal; 20280507100000 lets an app ask to.
--
-- SQLSTATEs as 20280305100000: MCPV1 invalid, MCPF1 closed, MCPL1 daily limit.
--
-- Lock: functions and grants only (docs/backend/migration_locks.md).

-- ─────────────────────────── The clients' arithmetic ───────────────────────────

-- round1() of nutrition/recipe.ts and recipe.dart, for a value that is not
-- negative. round(double precision) would round a half to the even side.
create or replace function private.app_round1(p_value double precision)
returns double precision
language sql
immutable
set search_path = ''
as $$
  select (floor(p_value * 10) + case when p_value * 10 - floor(p_value * 10) >= 0.5 then 1 else 0 end) / 10;
$$;

revoke execute on function private.app_round1(double precision) from public, anon, authenticated;

create or replace function private.saved_meal_amount(p_one double precision, p_servings double precision)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select private.app_round1(private.app_round1(p_one) * p_servings)::numeric;
$$;

revoke execute on function private.saved_meal_amount(double precision, double precision) from public, anon, authenticated;

-- The food_log entries a saved meal or recipe is logged as, in order; empty
-- when it holds no food. p_saved is a row of private.saved_meals().
create or replace function private.saved_meal_entries(p_saved jsonb, p_servings double precision, p_slot text)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  with food as (
    select x.n, x.i,
           (x.i ->> 'calories')::double precision as calories,
           (x.i ->> 'protein_g')::double precision as protein_g,
           (x.i ->> 'carbs_g')::double precision as carbs_g,
           (x.i ->> 'fat_g')::double precision as fat_g,
           (x.i ->> 'quantity')::double precision as quantity,
           coalesce((x.i ->> 'is_estimate')::boolean, false) as is_estimate
      from jsonb_array_elements(p_saved -> 'items') with ordinality as x(i, n)
  ), entry as (
    select f.n,
           f.i ->> 'item_name' as item_name,
           coalesce(p_slot, f.i ->> 'meal_slot', p_saved ->> 'meal_slot') as meal_slot,
           f.calories, f.protein_g, f.carbs_g, f.fat_g,
           f.i ->> 'external_id' as product_ref,
           f.is_estimate
      from food f
     where p_saved ->> 'kind' = 'meal'
    union all
    select 1,
           p_saved ->> 'name',
           coalesce(p_slot, p_saved ->> 'meal_slot'),
           sum(f.calories * f.quantity order by f.n) / (p_saved ->> 'servings')::double precision,
           sum(f.protein_g * f.quantity order by f.n) / (p_saved ->> 'servings')::double precision,
           sum(f.carbs_g * f.quantity order by f.n) / (p_saved ->> 'servings')::double precision,
           sum(f.fat_g * f.quantity order by f.n) / (p_saved ->> 'servings')::double precision,
           null,
           bool_or(f.is_estimate)
      from food f
     where p_saved ->> 'kind' = 'recipe'
    having count(*) > 0
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'item_name', e.item_name,
           'meal_slot', e.meal_slot,
           'calories', private.saved_meal_amount(e.calories, p_servings),
           'protein_g', private.saved_meal_amount(e.protein_g, p_servings),
           'carbs_g', private.saved_meal_amount(e.carbs_g, p_servings),
           'fat_g', private.saved_meal_amount(e.fat_g, p_servings),
           'product_ref', e.product_ref,
           'is_estimate', e.is_estimate) order by e.n), '[]'::jsonb)
    from entry e;
$$;

revoke execute on function private.saved_meal_entries(jsonb, double precision, text) from public, anon, authenticated;

-- ─────────────────────────── What the runner saved ───────────────────────────

-- A food by name and amounts, null-safe and hashable.
create or replace function private.food_key(p_name text, p_calories numeric, p_protein numeric, p_carbs numeric, p_fat numeric)
returns text
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_array(btrim(p_name), p_calories, p_protein, p_carbs, p_fat)::text;
$$;

revoke execute on function private.food_key(text, numeric, numeric, numeric, numeric) from public, anon, authenticated;

-- The runner's saved meals and recipes, or the one asked for. The item tables
-- have no estimate column, so the mark is read back from the diary, as the
-- phone does (_estimatedFoods in nutrition_saved_foods.dart): a saved food with
-- the name and amounts of an entry marked as a guess is that guess.
create or replace function private.saved_meals(p_user_id uuid, p_id uuid default null)
returns table (id uuid, last_modified_at timestamptz, saved jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  with guess as materialized (
    select distinct private.food_key(f.item_name, f.calories, f.protein_g, f.carbs_g, f.fat_g) as k
      from public.food_log f
     where f.user_id = p_user_id and f.is_estimate
  )
  select t.id, t.last_modified_at, jsonb_build_object(
           'kind', 'meal', 'name', t.name, 'servings', 1, 'meal_slot', t.meal_slot,
           'items', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', i.id, 'item_name', i.item_name, 'meal_slot', i.meal_slot, 'quantity', 1,
                      'calories', i.calories, 'protein_g', i.protein_g, 'carbs_g', i.carbs_g, 'fat_g', i.fat_g,
                      'external_id', i.external_id,
                      'is_estimate', private.food_key(i.item_name, i.calories, i.protein_g, i.carbs_g, i.fat_g)
                                       in (select g.k from guess g)) order by i.position, i.id)
               from public.meal_template_items i
              where i.template_id = t.id), '[]'::jsonb))
    from public.meal_templates t
   where t.user_id = p_user_id and (p_id is null or t.id = p_id)
  union all
  select r.id, r.last_modified_at, jsonb_build_object(
           'kind', 'recipe', 'name', r.name, 'servings', r.servings, 'meal_slot', r.meal_slot,
           'items', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', i.id, 'item_name', i.item_name, 'quantity', i.quantity,
                      'calories', i.calories, 'protein_g', i.protein_g, 'carbs_g', i.carbs_g, 'fat_g', i.fat_g,
                      'is_estimate', private.food_key(i.item_name, i.calories, i.protein_g, i.carbs_g, i.fat_g)
                                       in (select g.k from guess g)) order by i.position, i.id)
               from public.recipe_ingredients i
              where i.recipe_id = r.id), '[]'::jsonb))
    from public.recipes r
   where r.user_id = p_user_id and (p_id is null or r.id = p_id);
$$;

revoke execute on function private.saved_meals(uuid, uuid) from public, anon, authenticated;

-- One saved meal as the list shows it. `per_serving` adds up what logging one
-- serving would write; a nutrient named in `missing` is blank on at least one
-- food, so its figure is a minimum.
create or replace function private.mcp_saved_meal_item(p_id uuid, p_saved jsonb)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
           'saved_meal_id', p_id,
           'kind', p_saved ->> 'kind',
           'name', case when not private.mcp_mentions_heart_rate(p_saved ->> 'name') then p_saved ->> 'name' end,
           'meal_slot', p_saved ->> 'meal_slot',
           'foods', jsonb_array_length(p_saved -> 'items'),
           'makes_servings', case when p_saved ->> 'kind' = 'recipe' then p_saved -> 'servings' end,
           'per_serving', (
             select jsonb_build_object(
                      'calories', sum((e ->> 'calories')::numeric),
                      'protein_g', sum((e ->> 'protein_g')::numeric),
                      'carbs_g', sum((e ->> 'carbs_g')::numeric),
                      'fat_g', sum((e ->> 'fat_g')::numeric))
               from jsonb_array_elements(private.saved_meal_entries(p_saved, 1, null)) e),
           'missing', (
             select coalesce(jsonb_agg(k.name order by k.n), '[]'::jsonb)
               from unnest(array['calories', 'protein_g', 'carbs_g', 'fat_g']) with ordinality as k(name, n)
              where exists (select 1 from jsonb_array_elements(p_saved -> 'items') i where i ->> k.name is null)),
           'is_estimate', (
             select coalesce(bool_or((i ->> 'is_estimate')::boolean), false)
               from jsonb_array_elements(p_saved -> 'items') i));
$$;

revoke execute on function private.mcp_saved_meal_item(uuid, jsonb) from public, anon, authenticated;

-- ─────────────────────────── List ───────────────────────────

create or replace function private.mcp_saved_meals_gate()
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
  if not private.mcp_saved_meals_enabled() then
    raise exception 'Saved meals are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('saved_meals');
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to share saved meals with a connected app.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.mcp_saved_meals_gate() from public, anon, authenticated;

create or replace function public.mcp_list_saved_meals()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_shown constant integer := 200;
  v_uid uuid := private.mcp_saved_meals_gate();
begin
  return (
    with mine as materialized (
      select m.id, m.saved, row_number() over (order by m.last_modified_at desc, m.id) as n
        from private.saved_meals(v_uid) m
    )
    select jsonb_build_object(
             'saved_meals', coalesce(
               jsonb_agg(private.mcp_saved_meal_item(m.id, m.saved) order by m.n) filter (where m.n <= c_shown),
               '[]'::jsonb),
             'truncated', count(*) > c_shown)
      from mine m);
end;
$$;

revoke execute on function public.mcp_list_saved_meals() from public, anon, authenticated;
grant execute on function public.mcp_list_saved_meals() to mcp_connector, service_role;

-- `foods` is the count in the list, so the foods themselves are `food_list`.
create or replace function public.mcp_get_saved_meal(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_saved_meals_gate();
  v_saved jsonb;
begin
  if p_id is not null then
    select m.saved into v_saved from private.saved_meals(v_uid, p_id) m;
  end if;
  if v_saved is null then
    raise exception 'no saved meal or recipe of the runner''s has that id; call list_saved_meals' using errcode = 'MCPV1';
  end if;
  return private.mcp_saved_meal_item(p_id, v_saved) || jsonb_build_object('food_list', (
    select coalesce(jsonb_agg(jsonb_build_object(
             'food_id', i.value -> 'id',
             'item_name', case when not private.mcp_mentions_heart_rate(i.value ->> 'item_name') then i.value ->> 'item_name' end,
             'meal_slot', i.value -> 'meal_slot',
             'quantity', case when v_saved ->> 'kind' = 'recipe' then i.value -> 'quantity' end,
             'calories', i.value -> 'calories', 'protein_g', i.value -> 'protein_g',
             'carbs_g', i.value -> 'carbs_g', 'fat_g', i.value -> 'fat_g') order by i.ordinality), '[]'::jsonb)
      from jsonb_array_elements(v_saved -> 'items') with ordinality i));
end;
$$;

revoke execute on function public.mcp_get_saved_meal(uuid) from public, anon, authenticated;
grant execute on function public.mcp_get_saved_meal(uuid) to mcp_connector, service_role;

-- ─────────────────────────── Log ───────────────────────────

-- An entry as the reply shows it: a name that mentions heart rate is held back
-- here as it is in the list.
create or replace function private.mcp_saved_meal_logged_row(f public.food_log)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select private.mcp_food_row(f)
         || case when private.mcp_mentions_heart_rate(f.item_name) then '{"item_name": null}'::jsonb else '{}'::jsonb end;
$$;

revoke execute on function private.mcp_saved_meal_logged_row(public.food_log) from public, anon, authenticated;

create or replace function public.mcp_log_saved_meal(payload jsonb)
returns table (entry jsonb, repeated boolean)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_max_entries constant integer := 20;
  c_entries_a_day constant integer := 100;
  c_max_servings constant integer := 20;
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_at timestamptz;
  v_slot text;
  v_id uuid;
  v_servings numeric := 1;
  v_saved jsonb;
  v_rows jsonb;
  v_row jsonb;
  v_n integer;
  v_request text;
  v_prefix text;
  v_fingerprint text;
  v_stored text;
  v_allowed boolean;
  v_retry integer;
begin
  perform private.mcp_food_write_gate();
  if not private.mcp_saved_meals_enabled() then
    raise exception 'Saved meals are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('saved_meal_log');

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_object_keys(payload) k
              where k not in ('saved_meal_id', 'servings', 'meal_slot', 'started_at', 'request_id')) then
    raise exception 'this takes only saved_meal_id, servings, meal_slot, started_at and request_id' using errcode = 'MCPV1';
  end if;
  -- The undo- ids are delete_food_entry's own, and food_undo_chain reads them.
  if jsonb_typeof(payload -> 'request_id') is distinct from 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' or (payload ->> 'request_id') ~ '^undo-' then
    raise exception 'request_id is required: send a new UUID for this meal, and the same one only to retry this call' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  if jsonb_typeof(payload -> 'saved_meal_id') is distinct from 'string'
     or (payload ->> 'saved_meal_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'saved_meal_id is required: the id as list_saved_meals returned it' using errcode = 'MCPV1';
  end if;
  v_id := (payload ->> 'saved_meal_id')::uuid;
  if payload ? 'servings' and jsonb_typeof(payload -> 'servings') <> 'null' then
    if jsonb_typeof(payload -> 'servings') <> 'number' then
      raise exception 'servings must be a number' using errcode = 'MCPV1';
    end if;
    v_servings := (payload ->> 'servings')::numeric;
    if v_servings < 0.01 or v_servings > c_max_servings then
      raise exception 'servings must be from 0.01 to %', c_max_servings using errcode = 'MCPV1';
    end if;
  end if;
  v_slot := private.mcp_food_slot(payload -> 'meal_slot', 'the meal');
  if payload ? 'started_at' and jsonb_typeof(payload -> 'started_at') <> 'null' then
    v_at := private.mcp_food_time(payload -> 'started_at');
  end if;

  -- What was asked for, not what the meal holds: a retry after the runner
  -- edited or deleted the saved meal is still a retry. Same keys and lock as
  -- mcp_log_food, so one request_id names one meal across both.
  v_fingerprint := md5(jsonb_build_object(
    'saved_meal', v_id, 'servings', trim_scale(v_servings), 'slot', v_slot, 'at', extract(epoch from v_at))::text);
  v_prefix := 'mcp:' || v_request || ':';
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_food:' || v_uid || ':' || v_request, 0));
  -- An entry the runner corrected since is theirs, and still that meal.
  select split_part(f.external_id, ':', 3) into v_stored
    from public.food_log f
   where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
   limit 1;
  if v_stored is not null and v_stored <> v_fingerprint then
    raise exception 'this request_id already logged a different meal, which is still in the food log. Send a new request_id to log this one as well'
      using errcode = 'MCPV1';
  end if;
  if v_stored is not null then
    return query
      select private.mcp_saved_meal_logged_row(f), true
        from public.food_log f
       where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
       order by length(f.external_id), f.external_id;
    return;
  end if;
  if exists (select 1 from public.deleted_items d
              where d.user_id = v_uid and d.item_kind = 'food'
                and left(d.content #>> '{food_log,0,external_id}', length(v_prefix)) = v_prefix) then
    raise exception 'this request_id already logged a meal, which was deleted since. Send a new request_id only if the runner wants it logged again'
      using errcode = 'MCPV1';
  end if;

  perform private.mcp_food_time_in_window(coalesce(v_at, v_now));

  select m.saved into v_saved from private.saved_meals(v_uid, v_id) m;
  if not found then
    raise exception 'no saved meal or recipe of the runner''s has that id; call list_saved_meals' using errcode = 'MCPV1';
  end if;
  v_rows := private.saved_meal_entries(v_saved, v_servings::double precision, v_slot);
  v_n := jsonb_array_length(v_rows);
  if v_n = 0 then
    raise exception 'that saved meal holds no foods, so there is nothing to log' using errcode = 'MCPV1';
  end if;
  if v_n > c_max_entries then
    raise exception 'that saved meal holds % foods, and at most % can be logged from a connected app at once; the runner can log it in Threkir',
      v_n, c_max_entries using errcode = 'MCPV1';
  end if;
  for v_row, v_n in select r.value, r.ordinality from jsonb_array_elements(v_rows) with ordinality r loop
    perform private.mcp_food_amount(v_row -> 'calories', 'food ' || v_n || ' of that many servings', 'calories', 10000);
    perform private.mcp_food_amount(v_row -> 'protein_g', 'food ' || v_n || ' of that many servings', 'protein_g', 1000);
    perform private.mcp_food_amount(v_row -> 'carbs_g', 'food ' || v_n || ' of that many servings', 'carbs_g', 1000);
    perform private.mcp_food_amount(v_row -> 'fat_g', 'food ' || v_n || ' of that many servings', 'fat_g', 1000);
  end loop;

  for v_n in 1 .. jsonb_array_length(v_rows) loop
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(v_uid, 'mcp_food_log_create_day', c_entries_a_day, 86400) c;
    if not coalesce(v_allowed, false) then
      v_retry := greatest(coalesce(v_retry, 0), 60);
      raise exception 'Connected apps can log at most % food entries a day; nothing was logged. Try again in %, or log it in Threkir.',
        c_entries_a_day,
        case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
             else ceil(v_retry / 60.0)::integer || ' minute(s)' end
        using errcode = 'MCPL1';
    end if;
  end loop;

  insert into public.food_log (
    user_id, item_name, meal_slot, started_at, calories, protein_g, carbs_g, fat_g,
    product_ref, is_estimate, logged_by_connector, is_public, external_id, last_modified_at)
  select v_uid, r.value ->> 'item_name', r.value ->> 'meal_slot', coalesce(v_at, v_now),
         (r.value ->> 'calories')::numeric, (r.value ->> 'protein_g')::numeric,
         (r.value ->> 'carbs_g')::numeric, (r.value ->> 'fat_g')::numeric,
         r.value ->> 'product_ref', (r.value ->> 'is_estimate')::boolean, true, false,
         v_prefix || v_fingerprint || ':' || r.ordinality, v_now
    from jsonb_array_elements(v_rows) with ordinality r;

  return query
    select private.mcp_saved_meal_logged_row(f), false
      from public.food_log f
     where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
     order by length(f.external_id), f.external_id;
end;
$$;

revoke execute on function public.mcp_log_saved_meal(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_saved_meal(jsonb) to mcp_connector, service_role;
