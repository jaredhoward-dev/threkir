-- A connected app asks to change a day's water total, or one of the runner's
-- saved meals and recipes, and the runner's answer in Threkir is what changes it
-- (issue #1684 "Safety design" 2, P5.6, P5.7; decisions § 3235).
--
-- Both use public.change_requests as gym workouts do (20280430100000): its
-- limits, 24 hours, fingerprint, undo, purge, export and erasure on a consent
-- withdrawal. Only the four private functions there that know about kinds are
-- replaced, plus the reply to the app and the trigger that drops requests.
--
--   * public.mcp_request_water_total(payload): the day's whole total, which is
--     mostly the runner's taps. Needs `mcp_water_write` as well, and what lets
--     the app read the total, since a refusal of "nothing would change" would
--     tell it otherwise. A day has no id, so the item's id is made from the
--     runner and the day, and the day itself is in `before` and `after`. Any
--     change to the day since makes the request stale; a tap still on a phone is
--     a change that arrives later, and adds on top.
--   * public.mcp_request_saved_meal_edit(payload): name, usual meal, a recipe's
--     yield, and the foods. `foods` is every food it is to have, in order; one
--     with a food_id keeps what the app leaves out, so a name it may not read
--     survives. `per_serving` before and after is worked out by the arithmetic
--     that logs the meal (private.saved_meal_entries), for the runner to see.
--   * An undo puts the rows back, ids included; a day nothing was logged on goes
--     back to having no row.
--
-- Replaced, each from its latest definition (20280430100000):
-- private.lock_change_item, private.change_item_fingerprint,
-- private.apply_change_edit, private.undo_change_edit,
-- private.change_request_reply and private.drop_change_requests.
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPN1 no such item, MCPF1 switched
-- off or not allowed, MCPL1 a limit.
--
-- Lock: a CHECK on a new table no switch lets anything into yet, functions, and
-- a trigger each on meal_templates and recipes (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

alter table public.change_requests
  drop constraint change_requests_item_kind_check,
  add constraint change_requests_item_kind_check
    check (item_kind in ('gym_workout', 'water_day', 'saved_meal', 'recipe'));

-- ─────────────────────────── A day's water ───────────────────────────

create or replace function private.water_day_item_id(p_user_id uuid, p_day date)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select md5('water_day:' || p_user_id || ':' || to_char(p_day, 'YYYY-MM-DD'))::uuid;
$$;

revoke execute on function private.water_day_item_id(uuid, date) from public, anon, authenticated, service_role;

create or replace function private.apply_water_day_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_day date := (p_request.before ->> 'day')::date;
  v_ml integer := (p_request.after ->> 'water_ml')::integer;
  v_original jsonb;
begin
  select jsonb_build_object('day', w.day, 'ml', w.ml, 'app_ml', w.app_ml) into v_original
    from public.water_intake w where w.user_id = p_request.user_id and w.day = v_day;
  if found then
    update public.water_intake w
       set ml = v_ml, app_ml = least(w.app_ml, v_ml), updated_at = now()
     where w.user_id = p_request.user_id and w.day = v_day;
    return v_original;
  end if;
  -- A tap that made the day just now is kept, and the request is stale.
  insert into public.water_intake (user_id, day, ml) values (p_request.user_id, v_day, v_ml)
  on conflict (user_id, day) do nothing;
  return case when found then jsonb_build_object('day', v_day, 'ml', null) end;
end;
$$;

create or replace function private.undo_water_day_edit(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_day date := (p_request.original ->> 'day')::date;
begin
  if p_request.original ->> 'ml' is null then
    delete from public.water_intake w where w.user_id = p_request.user_id and w.day = v_day;
  else
    update public.water_intake w
       set ml = (p_request.original ->> 'ml')::integer, app_ml = (p_request.original ->> 'app_ml')::integer, updated_at = now()
     where w.user_id = p_request.user_id and w.day = v_day;
  end if;
end;
$$;

revoke execute on function private.apply_water_day_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_water_day_edit(public.change_requests) from public, anon, authenticated, service_role;

-- ─────────────────────────── A saved meal or recipe ───────────────────────────

-- Every column of the meal and its foods, so any edit, or the meal deleted and
-- made again, reads as a change.
create or replace function private.saved_meal_content_hash(p_kind text, p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(m.content::text, 'UTF8')), 'hex')
    from (
      select jsonb_build_object('meal', to_jsonb(t), 'foods', (
               select jsonb_agg(to_jsonb(i) order by i.position, i.id) from public.meal_template_items i where i.template_id = t.id)) as content
        from public.meal_templates t where p_kind = 'saved_meal' and t.id = p_id
      union all
      select jsonb_build_object('meal', to_jsonb(r), 'foods', (
               select jsonb_agg(to_jsonb(i) order by i.position, i.id) from public.recipe_ingredients i where i.recipe_id = r.id))
        from public.recipes r where p_kind = 'recipe' and r.id = p_id) m;
$$;

revoke execute on function private.saved_meal_content_hash(text, uuid) from public, anon, authenticated, service_role;

-- What a request shows and may change. p_saved is a row of private.saved_meals().
create or replace function private.saved_meal_fields(p_saved jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
           'name', p_saved -> 'name', 'meal_slot', p_saved -> 'meal_slot',
           'foods', (select coalesce(jsonb_agg(
                              i.value - array['external_id', 'is_estimate', case p_saved ->> 'kind' when 'recipe' then 'meal_slot' else 'quantity' end]
                              order by i.ordinality), '[]'::jsonb)
                       from jsonb_array_elements(p_saved -> 'items') with ordinality i))
         || case when p_saved ->> 'kind' = 'recipe' then jsonb_build_object('servings', p_saved -> 'servings') else '{}'::jsonb end;
$$;

revoke execute on function private.saved_meal_fields(jsonb) from public, anon, authenticated;

-- The foods an edit asks for, each in the shape private.saved_meal_fields gives.
create or replace function private.mcp_saved_meal_foods(p_foods jsonb, p_saved jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  c_max_foods constant integer := 50;
  v_recipe constant boolean := p_saved ->> 'kind' = 'recipe';
  v_now jsonb := private.saved_meal_fields(p_saved) -> 'foods';
  v_foods jsonb := '[]'::jsonb;
  v_food jsonb;
  v_new jsonb;
  v_name text;
  v_n integer;
  v_where text;
begin
  if jsonb_typeof(p_foods) is distinct from 'array' or jsonb_array_length(p_foods) not between 1 and c_max_foods then
    raise exception 'change: foods must be a list of 1 to % foods', c_max_foods using errcode = 'MCPV1';
  end if;
  for v_food, v_n in select f.value, f.ordinality from jsonb_array_elements(p_foods) with ordinality f loop
    v_where := 'food ' || v_n;
    if jsonb_typeof(v_food) <> 'object' then
      raise exception '%: must be an object', v_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_gym_known_fields(v_food, v_where, array['food_id', 'item_name', 'calories', 'protein_g', 'carbs_g', 'fat_g',
      case when v_recipe then 'quantity' else 'meal_slot' end]);

    if v_food ->> 'food_id' is null then
      v_new := '{"id": null, "item_name": null, "calories": null, "protein_g": null, "carbs_g": null, "fat_g": null}'::jsonb
               || case when v_recipe then '{"quantity": 1}'::jsonb else '{"meal_slot": null}'::jsonb end;
    else
      select f.value into v_new from jsonb_array_elements(v_now) f where f.value ->> 'id' = lower(v_food ->> 'food_id');
      if not found then
        raise exception '%: this meal holds no food with that food_id; take it from get_saved_meal, or leave it out for a new food', v_where
          using errcode = 'MCPV1';
      end if;
      if exists (select 1 from jsonb_array_elements(v_foods) f where f.value ->> 'id' = v_new ->> 'id') then
        raise exception '%: the same food_id is there twice; leave it out for a second one', v_where using errcode = 'MCPV1';
      end if;
    end if;

    if v_food ? 'item_name' then
      v_name := private.mcp_plan_text(v_food -> 'item_name', v_where, 'item_name', 200);
      if private.mcp_mentions_heart_rate(v_name) then
        raise exception '%: a connected app cannot write heart rate into a name; leave it out', v_where using errcode = 'MCPV1';
      end if;
      v_new := v_new || jsonb_build_object('item_name', v_name);
    end if;
    if v_new ->> 'item_name' is null then
      raise exception '%: item_name is required', v_where using errcode = 'MCPV1';
    end if;
    if v_food ? 'calories' then
      v_new := v_new || jsonb_build_object('calories', private.mcp_food_amount(v_food -> 'calories', v_where, 'calories', 10000));
    end if;
    if v_food ? 'protein_g' then
      v_new := v_new || jsonb_build_object('protein_g', private.mcp_food_amount(v_food -> 'protein_g', v_where, 'protein_g', 1000));
    end if;
    if v_food ? 'carbs_g' then
      v_new := v_new || jsonb_build_object('carbs_g', private.mcp_food_amount(v_food -> 'carbs_g', v_where, 'carbs_g', 1000));
    end if;
    if v_food ? 'fat_g' then
      v_new := v_new || jsonb_build_object('fat_g', private.mcp_food_amount(v_food -> 'fat_g', v_where, 'fat_g', 1000));
    end if;
    if v_food ? 'meal_slot' then
      v_new := v_new || jsonb_build_object('meal_slot', private.mcp_food_slot(v_food -> 'meal_slot', v_where));
    end if;
    if v_food ? 'quantity' then
      v_new := v_new || jsonb_build_object('quantity', round(private.mcp_gym_number(v_food -> 'quantity', v_where, 'quantity', 0.01, 1000, false), 2));
      if v_new ->> 'quantity' is null then
        raise exception '%: quantity cannot be cleared; leave it out to keep it', v_where using errcode = 'MCPV1';
      end if;
    end if;
    v_foods := v_foods || jsonb_build_array(v_new);
  end loop;
  return v_foods;
end;
$$;

revoke execute on function private.mcp_saved_meal_foods(jsonb, jsonb) from public, anon, authenticated;

-- One serving of a meal with these fields, as logging it would write it.
create or replace function private.saved_meal_per_serving(p_kind text, p_fields jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
           'calories', sum((e ->> 'calories')::numeric), 'protein_g', sum((e ->> 'protein_g')::numeric),
           'carbs_g', sum((e ->> 'carbs_g')::numeric), 'fat_g', sum((e ->> 'fat_g')::numeric))
    from jsonb_array_elements(private.saved_meal_entries(jsonb_build_object(
           'kind', case p_kind when 'recipe' then 'recipe' else 'meal' end, 'servings', coalesce(p_fields -> 'servings', '1'),
           'name', p_fields -> 'name', 'items', p_fields -> 'foods'), 1, null)) e;
$$;

revoke execute on function private.saved_meal_per_serving(text, jsonb) from public, anon, authenticated;

create or replace function private.write_saved_meal_fields(p_kind text, p_id uuid, p_values jsonb)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  -- last_modified_at moves on so that a phone holding the older copy takes this one.
  if p_kind = 'recipe' then
    update public.recipes r
       set name = case when p_values ? 'name' then p_values ->> 'name' else r.name end,
           meal_slot = case when p_values ? 'meal_slot' then p_values ->> 'meal_slot' else r.meal_slot end,
           servings = case when p_values ? 'servings' then (p_values ->> 'servings')::numeric else r.servings end,
           ingredient_count = coalesce((p_values ->> 'food_count')::integer, r.ingredient_count),
           last_modified_at = greatest(now(), r.last_modified_at + interval '1 microsecond')
     where r.id = p_id;
  else
    update public.meal_templates t
       set name = case when p_values ? 'name' then p_values ->> 'name' else t.name end,
           meal_slot = case when p_values ? 'meal_slot' then p_values ->> 'meal_slot' else t.meal_slot end,
           item_count = coalesce((p_values ->> 'food_count')::integer, t.item_count),
           last_modified_at = greatest(now(), t.last_modified_at + interval '1 microsecond')
     where t.id = p_id;
  end if;
end;
$$;

-- A food kept under its own name keeps the product it was looked up from.
create or replace function private.apply_saved_meal_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id constant uuid := p_request.item_id;
  v_foods constant jsonb := p_request.after -> 'foods';
  v_original jsonb;
  v_rows jsonb;
begin
  if p_request.item_kind = 'recipe' then
    select jsonb_build_object('name', r.name, 'meal_slot', r.meal_slot, 'servings', r.servings, 'food_count', r.ingredient_count),
           (select coalesce(jsonb_agg(to_jsonb(i) order by i.position, i.id), '[]') from public.recipe_ingredients i where i.recipe_id = r.id)
      into v_original, v_rows from public.recipes r where r.id = v_id;
  else
    select jsonb_build_object('name', t.name, 'meal_slot', t.meal_slot, 'food_count', t.item_count),
           (select coalesce(jsonb_agg(to_jsonb(i) order by i.position, i.id), '[]') from public.meal_template_items i where i.template_id = t.id)
      into v_original, v_rows from public.meal_templates t where t.id = v_id;
  end if;
  if v_foods is null then
    perform private.write_saved_meal_fields(p_request.item_kind, v_id, p_request.after);
    return v_original;
  end if;

  perform private.write_saved_meal_fields(p_request.item_kind, v_id,
    p_request.after || jsonb_build_object('food_count', jsonb_array_length(v_foods)));
  if p_request.item_kind = 'recipe' then
    delete from public.recipe_ingredients i where i.recipe_id = v_id;
  else
    delete from public.meal_template_items i where i.template_id = v_id;
  end if;
  perform private.insert_saved_rows(case p_request.item_kind when 'recipe' then 'recipe_ingredients' else 'meal_template_items' end, (
    select jsonb_agg(f.value || jsonb_build_object(
             'id', coalesce(f.value ->> 'id', gen_random_uuid()::text),
             case p_request.item_kind when 'recipe' then 'recipe_id' else 'template_id' end, v_id,
             'position', f.ordinality - 1,
             'external_id', (select r.value -> 'external_id' from jsonb_array_elements(v_rows) r
                              where r.value ->> 'id' = f.value ->> 'id' and r.value ->> 'item_name' = f.value ->> 'item_name'))
           order by f.ordinality)
      from jsonb_array_elements(v_foods) with ordinality f));
  return v_original || jsonb_build_object('rows', v_rows);
end;
$$;

create or replace function private.undo_saved_meal_edit(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.write_saved_meal_fields(p_request.item_kind, p_request.item_id, p_request.original);
  if not p_request.original ? 'rows' then
    return;
  end if;
  if p_request.item_kind = 'recipe' then
    delete from public.recipe_ingredients i where i.recipe_id = p_request.item_id;
    perform private.insert_saved_rows('recipe_ingredients', p_request.original -> 'rows');
  else
    delete from public.meal_template_items i where i.template_id = p_request.item_id;
    perform private.insert_saved_rows('meal_template_items', p_request.original -> 'rows');
  end if;
end;
$$;

revoke execute on function private.write_saved_meal_fields(text, uuid, jsonb) from public, anon, authenticated, service_role;
revoke execute on function private.apply_saved_meal_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_saved_meal_edit(public.change_requests) from public, anon, authenticated, service_role;

-- ─────────────────────────── What differs between kinds of item ───────────────────────────

create or replace function private.lock_change_item(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  case p_request.item_kind
    when 'gym_workout' then
      perform 1 from public.gym_workouts g
        where g.id = p_request.item_id and g.user_id = p_request.user_id for update;
    when 'water_day' then
      perform 1 from public.water_intake w
        where w.user_id = p_request.user_id and w.day = (p_request.before ->> 'day')::date for update;
    when 'saved_meal' then
      perform 1 from public.meal_templates t
        where t.id = p_request.item_id and t.user_id = p_request.user_id for update;
    when 'recipe' then
      perform 1 from public.recipes r
        where r.id = p_request.item_id and r.user_id = p_request.user_id for update;
    else null;
  end case;
end;
$$;

-- What the item holds now, as one value to compare. Null when it is gone; a day
-- with no water logged is an item like any other.
create or replace function private.change_item_fingerprint(p_request public.change_requests)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind
    when 'gym_workout' then private.gym_workout_content_hash(p_request.item_id)
    when 'water_day' then coalesce(
      (select concat_ws('/', w.ml, w.app_ml, extract(epoch from w.updated_at)) from public.water_intake w
        where w.user_id = p_request.user_id and w.day = (p_request.before ->> 'day')::date), 'none')
    when 'saved_meal' then private.saved_meal_content_hash('saved_meal', p_request.item_id)
    when 'recipe' then private.saved_meal_content_hash('recipe', p_request.item_id)
  end;
end;
$$;

create or replace function private.apply_change_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind
    when 'gym_workout' then private.apply_gym_workout_edit(p_request)
    when 'water_day' then private.apply_water_day_edit(p_request)
    when 'saved_meal' then private.apply_saved_meal_edit(p_request)
    when 'recipe' then private.apply_saved_meal_edit(p_request)
  end;
end;
$$;

create or replace function private.undo_change_edit(p_request public.change_requests)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  case p_request.item_kind
    when 'gym_workout' then return private.undo_gym_workout_edit(p_request);
    when 'water_day' then perform private.undo_water_day_edit(p_request);
    when 'saved_meal', 'recipe' then perform private.undo_saved_meal_edit(p_request);
    -- No else: a kind with no undo here raises, and nothing is recorded as undone.
  end case;
  return true;
end;
$$;

-- From 20280430100000, plus `kind` and what names each. The fields are the ones
-- the app sent: per_serving is worked out here, and a day is not a change.
create or replace function private.change_request_reply(p_id uuid, p_repeated boolean)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'change_id', c.id,
           'kind', c.item_kind,
           'action', c.action,
           'fields', case when c.action = 'edit' then (
             select coalesce(jsonb_agg(k order by k), '[]') from jsonb_object_keys(c.before) k where k not in ('per_serving', 'day')) end,
           'status', case when c.status = 'waiting' and private.change_request_expires_at(c) <= now() then 'expired' else c.status end,
           'expires_at', private.change_request_expires_at(c),
           'repeated', p_repeated)
         || case c.item_kind
              when 'gym_workout' then jsonb_build_object('workout_id', c.item_id, 'started_at', c.item_date)
              when 'water_day' then jsonb_build_object('date', c.before -> 'day')
              else jsonb_build_object('saved_meal_id', c.item_id)
            end
    from public.change_requests c
   where c.id = p_id;
$$;

-- From 20280430100000, plus saved meals and recipes, which have no trash.
create or replace function private.drop_change_requests()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'deleted_items' then
    delete from public.change_requests c
     where c.item_id = old.item_id and c.user_id = old.user_id and c.item_kind = old.item_kind;
  else
    delete from public.change_requests c
     where c.item_id = old.id
       and c.item_kind = case tg_table_name when 'gym_workouts' then 'gym_workout' when 'recipes' then 'recipe' else 'saved_meal' end
       and not (c.action = 'delete' and c.status = 'applied');
  end if;
  return null;
end;
$$;

create trigger meal_templates_drop_change_requests
  after delete on public.meal_templates
  for each row execute function private.drop_change_requests();
create trigger recipes_drop_change_requests
  after delete on public.recipes
  for each row execute function private.drop_change_requests();

-- ─────────────────────────── Asking ───────────────────────────

-- payload: { request_id, date, amount, unit }
create or replace function public.mcp_request_water_total(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_id uuid;
  v_day date;
  v_ml integer;
  v_was integer;
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_water_write_enabled() then
    raise exception 'Changing water from a connected app is not switched on.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('water_write');
  if not private.mcp_food_log_enabled() or not private.mcp_page_lists('food') then
    raise exception 'This app cannot see the day''s water, so it cannot ask to change its total.' using errcode = 'MCPF1';
  end if;
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change', array['request_id', 'date', 'amount', 'unit']);
  if jsonb_typeof(payload -> 'date') is distinct from 'string'
     or (payload ->> 'date') !~ '^\d{4}-\d{2}-\d{2}$' or not pg_input_is_valid(payload ->> 'date', 'date') then
    raise exception 'change: date must be a real day, YYYY-MM-DD' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'amount') is distinct from 'number' then
    raise exception 'change: amount must be a number' using errcode = 'MCPV1';
  end if;
  v_ml := private.mcp_water_ml((payload ->> 'amount')::numeric, payload ->> 'unit');
  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('water' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  -- After the runner's lock, which a withdrawal of consent waits for.
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to let a connected app ask to change water.' using errcode = 'MCPF1';
  end if;
  v_day := private.mcp_water_day(v_uid, (payload ->> 'date')::date);

  select w.ml into v_was from public.water_intake w where w.user_id = v_uid and w.day = v_day for update;
  if coalesce(v_was, 0) = v_ml then
    raise exception 'change: nothing would change; the day already has that much' using errcode = 'MCPV1';
  end if;
  v_request.user_id := v_uid;
  v_request.item_kind := 'water_day';
  v_request.item_id := private.water_day_item_id(v_uid, v_day);
  v_request.action := 'edit';
  v_request.before := jsonb_build_object('day', v_day, 'water_ml', v_was);
  v_request.after := jsonb_build_object('day', v_day, 'water_ml', v_ml);
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

-- payload: { request_id, saved_meal_id, name?, meal_slot?, servings?, foods? }
-- A field left out stays as it is; meal_slot may be null, which clears it.
-- foods: [{ food_id?, item_name?, quantity? or meal_slot?, calories?, protein_g?,
--           carbs_g?, fat_g? }], every food the meal is to have, in order.
create or replace function public.mcp_request_saved_meal_edit(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_id uuid;
  v_meal uuid;
  v_saved jsonb;
  v_text text;
  v_servings numeric;
  v_old jsonb;
  v_new jsonb;
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_saved_meals_enabled() then
    raise exception 'Saved meals are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('saved_meals');
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change', array['request_id', 'saved_meal_id', 'name', 'meal_slot', 'servings', 'foods']);
  if jsonb_typeof(payload -> 'saved_meal_id') is distinct from 'string'
     or (payload ->> 'saved_meal_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'change: saved_meal_id is not a saved meal id; take it from list_saved_meals' using errcode = 'MCPV1';
  end if;
  v_meal := (payload ->> 'saved_meal_id')::uuid;
  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('saved_meal' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to let a connected app ask to change saved meals.' using errcode = 'MCPF1';
  end if;

  perform 1 from public.meal_templates t where t.id = v_meal and t.user_id = v_uid for update;
  perform 1 from public.recipes r where r.id = v_meal and r.user_id = v_uid for update;
  select m.saved into v_saved from private.saved_meals(v_uid, v_meal) m;
  if v_saved is null then
    raise exception 'The runner has no saved meal or recipe with that id; take it from list_saved_meals.' using errcode = 'MCPN1';
  end if;
  v_request.item_kind := case v_saved ->> 'kind' when 'recipe' then 'recipe' else 'saved_meal' end;
  v_old := private.saved_meal_fields(v_saved);
  v_new := v_old;

  if payload ? 'name' then
    v_text := private.mcp_plan_text(payload -> 'name', 'change', 'name', 120);
    if v_text is null then
      raise exception 'change: name cannot be cleared; leave it out to keep it' using errcode = 'MCPV1';
    end if;
    if private.mcp_mentions_heart_rate(v_text) then
      raise exception 'change: a connected app cannot write heart rate into the name; leave it out' using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('name', v_text);
  end if;
  if payload ? 'meal_slot' then
    v_new := v_new || jsonb_build_object('meal_slot', private.mcp_food_slot(payload -> 'meal_slot', 'change'));
  end if;
  if payload ? 'servings' then
    if v_request.item_kind <> 'recipe' then
      raise exception 'change: only a recipe has servings; a saved meal is one serving' using errcode = 'MCPV1';
    end if;
    v_servings := round(private.mcp_gym_number(payload -> 'servings', 'change', 'servings', 1, 99, false), 1);
    if v_servings is null then
      raise exception 'change: servings cannot be cleared; leave it out to keep it' using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('servings', v_servings);
  end if;
  if payload ? 'foods' then
    v_new := v_new || jsonb_build_object('foods', private.mcp_saved_meal_foods(payload -> 'foods', v_saved));
  end if;
  if v_new = v_old then
    raise exception 'change: nothing would change; the saved meal already has these values' using errcode = 'MCPV1';
  end if;

  v_old := v_old || jsonb_build_object('per_serving', private.saved_meal_per_serving(v_request.item_kind, v_old));
  v_new := v_new || jsonb_build_object('per_serving', private.saved_meal_per_serving(v_request.item_kind, v_new));
  select jsonb_object_agg(n.key, v_old -> n.key), jsonb_object_agg(n.key, n.value)
    into v_request.before, v_request.after
    from jsonb_each(v_new) n
   where n.value is distinct from v_old -> n.key;

  v_request.user_id := v_uid;
  v_request.item_id := v_meal;
  v_request.item_name := v_saved ->> 'name';
  v_request.action := 'edit';
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_water_total(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_request_saved_meal_edit(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_request_water_total(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_request_saved_meal_edit(jsonb) to mcp_connector, service_role;
