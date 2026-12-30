-- Pins migration 20280507100000 (issue #1684 P5.6, P5.7; decisions § 3235): a
-- connected app asks to change a day's water total, a saved meal or a recipe,
-- and only the runner's answer changes it. What every kind shares (who may ask
-- and answer, expiry, limits, purge) is change_requests_test.sql's.
--
--   1. Water: before and after, stale after a tap, a late tap adds on top, the
--      undo is exact, and no reply holds an amount.
--   2. A saved meal and a recipe: before and after with one serving worked out
--      as the log works it out, a withheld name survives, the undo is exact.
--   3. Refused, expired, sent again and a stale recipe change nothing.
--   4. What may be asked.
--   5. Switches, page, level, removal of the app, consent, the item deleted.
begin;
select plan(90);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7c000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@asks.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '7c000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@asks.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'mcp_water_write', 'mcp_food_log', 'mcp_saved_meals']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7c000000-0000-4000-8000-00000000005a', '7c000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '7c000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '7c000000-0000-4000-8000-0000000000a1', '7c000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '7c000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '7c000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('7c000000-0000-4000-8000-00000000' || p)::uuid $$;
create function pg_temp.day(p_ago integer) returns date language sql as $$ select (now() at time zone 'UTC')::date - p_ago $$;
create function pg_temp.app(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'mcp_connector',
    'session_id', pg_temp.id('005a'), 'client_id', pg_temp.id('00e1'))::text, true);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.runner(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute 'select to_jsonb(' || p_sql || ')' into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.app_error(p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.app(p_sql);
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;
create sequence pg_temp.n;
create function pg_temp.water(p_ago integer, p_ml numeric, p_unit text default 'ml') returns text language sql as $$
  select format('mcp_request_water_total(%L)', jsonb_build_object(
    'request_id', 'pgtap-water-' || nextval('pg_temp.n'), 'date', pg_temp.day(p_ago), 'amount', p_ml, 'unit', p_unit));
$$;
create function pg_temp.meal(p_id text, p_change jsonb) returns text language sql as $$
  select format('mcp_request_saved_meal_edit(%L)', jsonb_build_object(
    'request_id', 'pgtap-meals-' || nextval('pg_temp.n'), 'saved_meal_id', pg_temp.id(p_id)) || p_change);
$$;
create function pg_temp.answer(p jsonb, p_yes boolean default true) returns text language sql as $$
  select pg_temp.runner(format('answer_change_request(%L, %L)', p ->> 'change_id', p_yes)) #>> '{}';
$$;
create function pg_temp.undo(p jsonb) returns text language sql as $$
  select pg_temp.runner(format('undo_change_request(%L)', p ->> 'change_id')) #>> '{}';
$$;
create function pg_temp.listed() returns jsonb language sql as $$
  select pg_temp.runner('(select coalesce(jsonb_agg(l), ''[]'') from list_change_requests() l)');
$$;
create function pg_temp.tap(p_ago integer, p_ml integer) returns void language sql as $$
  select pg_temp.runner(format('adjust_water_intake(%L, %s, %L)', pg_temp.day(p_ago), p_ml, 'pgtap-tap-' || nextval('pg_temp.n')));
$$;
create function pg_temp.has(p_ago integer) returns text language sql as $$
  select ml || '/' || app_ml from public.water_intake where user_id = pg_temp.id('00a1') and day = pg_temp.day(p_ago);
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

-- ── 1. A day's water ──
select pg_temp.tap(1, 3000);
select pg_temp.app(format('mcp_add_water(%L)', jsonb_build_object('request_id', 'pgtap-added-1', 'amount', 500, 'unit', 'ml', 'date', pg_temp.day(1))));
insert into t select 'w', pg_temp.app(pg_temp.water(1, 300));
select is((select v - array['change_id', 'expires_at'] from t where k = 'w'),
  jsonb_build_object('kind', 'water_day', 'date', pg_temp.day(1), 'action', 'edit', 'fields', '["water_ml"]'::jsonb, 'status', 'waiting', 'repeated', false),
  'the app is told the day and that it is waiting, and no amount');
select is(pg_temp.has(1), '3500/500', 'asking changes nothing');
select is((pg_temp.listed() -> 0) - array['id', 'answered_in', 'item_id', 'created_at', 'expires_at'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'water_day', 'item_name', null, 'item_date', null, 'action', 'edit', 'status', 'waiting',
    'before', jsonb_build_object('day', pg_temp.day(1), 'water_ml', 3500), 'after', jsonb_build_object('day', pg_temp.day(1), 'water_ml', 300)),
  'the runner sees the day''s total before and after');
select unalike(pg_temp.app('mcp_waiting_changes()')::text, '%3500%', 'the list the app reads holds no amount either');
select is(pg_temp.answer((select v from t where k = 'w')), 'applied', 'the runner approves');
select is(pg_temp.has(1), '300/300', 'the day has the new total, and the apps'' part never passes it');
select is(pg_temp.undo((select v from t where k = 'w')), 'undone', 'and undoes it');
select is(pg_temp.has(1), '3500/500', 'which puts back the total and the apps'' part of it');

insert into t select 'tap', pg_temp.app(pg_temp.water(1, 1000));
select pg_temp.tap(1, 250);
select is(pg_temp.answer((select v from t where k = 'tap')), 'stale', 'a tap since the app asked makes the request stale');
select is(pg_temp.has(1), '3750/500', 'and the tap stands');
insert into t select 'late', pg_temp.app(pg_temp.water(1, 1000));
select is(pg_temp.answer((select v from t where k = 'late')), 'applied', 'asked again, it is made');
select pg_temp.tap(1, 250);
select is(pg_temp.has(1), '1250/500', 'a tap that reaches the account later adds on top');
select is(pg_temp.listed(), '[]'::jsonb, 'after which the undo is no longer offered');
select is(pg_temp.undo((select v from t where k = 'late')), 'stale', 'or made');
select is(pg_temp.has(1), '1250/500', 'so no tap is lost');

insert into t select 'none', pg_temp.app(pg_temp.water(5, 64, 'fl_oz'));
select is(pg_temp.listed() -> 0 -> 'before' -> 'water_ml', 'null'::jsonb, 'a day with nothing logged says so');
select is(pg_temp.answer((select v from t where k = 'none')), 'applied', 'and can be given a total');
select is(pg_temp.has(5), '1893/0', 'in ml, as the runner''s own');
select is(pg_temp.undo((select v from t where k = 'none')), 'undone', 'whose undo');
select is(pg_temp.has(5), null, 'leaves nothing logged again');
insert into t select 'none tap', pg_temp.app(pg_temp.water(5, 1000));
select pg_temp.tap(5, 250);
select is(pg_temp.answer((select v from t where k = 'none tap')), 'stale', 'a first tap on an empty day counts as a change too');
select is(pg_temp.has(5), '250/0', 'and is kept');
insert into t select 'first', pg_temp.app(pg_temp.water(5, 1000));
insert into t select 'second', pg_temp.app(pg_temp.water(5, 900));
select is(pg_temp.answer((select v from t where k = 'first')), 'not_found', 'a second request for one day replaces the first');
select is(pg_temp.answer((select v from t where k = 'second'), false), 'refused', 'and can be refused');
select is(pg_temp.has(5), '250/0', 'which changes nothing');

-- ── 2. A saved meal and a recipe ──
insert into meal_templates (id, user_id, name, meal_slot, item_count) values
  (pg_temp.id('0101'), pg_temp.id('00a1'), 'Oats', 'breakfast', 2), (pg_temp.id('0102'), pg_temp.id('00b2'), 'Theirs', null, 1);
insert into meal_template_items (id, template_id, position, item_name, meal_slot, calories, protein_g, carbs_g, fat_g, external_id) values
  (pg_temp.id('1101'), pg_temp.id('0101'), 0, 'Rolled oats', null, 303.5, 10.6, 54, 5.3, 'off:5000000000001'),
  (pg_temp.id('1102'), pg_temp.id('0101'), 1, 'Max heart rate gel', 'snack', 100, null, 25, null, 'off:5000000000009'),
  (pg_temp.id('1103'), pg_temp.id('0102'), 0, 'Private', null, 1, 1, 1, 1, null);
insert into recipes (id, user_id, name, servings, meal_slot, ingredient_count) values (pg_temp.id('0201'), pg_temp.id('00a1'), 'Stew', 2, 'dinner', 1);
insert into recipe_ingredients (id, recipe_id, position, item_name, quantity, calories, protein_g, carbs_g, fat_g, external_id) values
  (pg_temp.id('1201'), pg_temp.id('0201'), 0, 'Stew', 1.5, 42.8, 49, 12.6, 7.9, 'off:5000000000003');
create function pg_temp.saved() returns jsonb language sql as $$
  select jsonb_build_object(
    'meals', (select jsonb_agg(to_jsonb(m) - 'last_modified_at' order by m.id) from public.meal_templates m where m.user_id = pg_temp.id('00a1')),
    'items', (select jsonb_agg(to_jsonb(i) order by i.position) from public.meal_template_items i where i.template_id = pg_temp.id('0101')),
    'recipes', (select jsonb_agg(to_jsonb(r) - 'last_modified_at' order by r.id) from public.recipes r where r.user_id = pg_temp.id('00a1')),
    'ingredients', (select jsonb_agg(to_jsonb(i) order by i.position) from public.recipe_ingredients i where i.recipe_id = pg_temp.id('0201')));
$$;
insert into t values ('saved0', pg_temp.saved());

insert into t select 'read', pg_temp.app(format('mcp_get_saved_meal(%L)', pg_temp.id('0101')));
select is((select v -> 'food_list' from t where k = 'read'), jsonb_build_array(
  jsonb_build_object('food_id', pg_temp.id('1101'), 'item_name', 'Rolled oats', 'meal_slot', null, 'quantity', null, 'calories', 303.5, 'protein_g', 10.6, 'carbs_g', 54, 'fat_g', 5.3),
  jsonb_build_object('food_id', pg_temp.id('1102'), 'item_name', null, 'meal_slot', 'snack', 'quantity', null, 'calories', 100, 'protein_g', null, 'carbs_g', 25, 'fat_g', null)),
  'the app reads a meal''s foods with their ids, and not a name that mentions heart rate');
select is((select v - 'food_list' from t where k = 'read'), pg_temp.app('mcp_list_saved_meals()') #> '{saved_meals}' -> 0, 'with what the list says of it');
select alike(pg_temp.app_error(format('mcp_get_saved_meal(%L)', pg_temp.id('0102'))), 'MCPV1 no saved meal%', 'another runner''s is not found');
select alike(pg_temp.app_error('mcp_get_saved_meal(null)'), 'MCPV1 no saved meal%', 'nor is no id at all');

insert into t select 'meal', pg_temp.app(pg_temp.meal('0101', jsonb_build_object('name', 'Big oats', 'meal_slot', null, 'foods', jsonb_build_array(
  jsonb_build_object('food_id', pg_temp.id('1102')),
  jsonb_build_object('food_id', pg_temp.id('1101'), 'calories', 400),
  '{"item_name": "Whey", "calories": 120, "protein_g": 24}'::jsonb))));
select is((select v - array['change_id', 'expires_at'] from t where k = 'meal'),
  jsonb_build_object('kind', 'saved_meal', 'saved_meal_id', pg_temp.id('0101'), 'action', 'edit',
    'fields', '["foods", "meal_slot", "name"]'::jsonb, 'status', 'waiting', 'repeated', false),
  'the app is told which fields it asked for, not the totals worked out from them');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'and nothing is changed');
select is(pg_temp.listed() -> 0 -> 'before', jsonb_build_object('name', 'Oats', 'meal_slot', 'breakfast',
  'per_serving', '{"calories": 403.5, "protein_g": 10.6, "carbs_g": 79, "fat_g": 5.3}'::jsonb,
  'foods', jsonb_build_array(
    jsonb_build_object('id', pg_temp.id('1101'), 'item_name', 'Rolled oats', 'meal_slot', null, 'calories', 303.5, 'protein_g', 10.6, 'carbs_g', 54, 'fat_g', 5.3),
    jsonb_build_object('id', pg_temp.id('1102'), 'item_name', 'Max heart rate gel', 'meal_slot', 'snack', 'calories', 100, 'protein_g', null, 'carbs_g', 25, 'fat_g', null))),
  'the runner sees the meal as it is, the name the app may not read included');
select is(pg_temp.listed() -> 0 -> 'after', jsonb_build_object('name', 'Big oats', 'meal_slot', null,
  'per_serving', '{"calories": 620, "protein_g": 34.6, "carbs_g": 79, "fat_g": 5.3}'::jsonb,
  'foods', jsonb_build_array(
    jsonb_build_object('id', pg_temp.id('1102'), 'item_name', 'Max heart rate gel', 'meal_slot', 'snack', 'calories', 100, 'protein_g', null, 'carbs_g', 25, 'fat_g', null),
    jsonb_build_object('id', pg_temp.id('1101'), 'item_name', 'Rolled oats', 'meal_slot', null, 'calories', 400, 'protein_g', 10.6, 'carbs_g', 54, 'fat_g', 5.3),
    jsonb_build_object('id', null, 'item_name', 'Whey', 'meal_slot', null, 'calories', 120, 'protein_g', 24, 'carbs_g', null, 'fat_g', null))),
  'and as it would be');
select is(pg_temp.answer((select v from t where k = 'meal')), 'applied', 'the runner approves it');
select is((select row(name, meal_slot, item_count, last_modified_at >= now())::text from meal_templates where id = pg_temp.id('0101')), '("Big oats",,3,t)',
  'the meal, its count and its clock follow');
select is((select jsonb_agg(jsonb_build_array(position, item_name, calories, external_id) order by position) from meal_template_items where template_id = pg_temp.id('0101')),
  '[[0, "Max heart rate gel", 100, "off:5000000000009"], [1, "Rolled oats", 400, "off:5000000000001"], [2, "Whey", 120, null]]'::jsonb,
  'the foods are the ones asked for, in order, each kept one with its product');
select is(pg_temp.app(format('mcp_get_saved_meal(%L)', pg_temp.id('0101'))) -> 'per_serving', '{"calories": 620, "protein_g": 34.6, "carbs_g": 79, "fat_g": 5.3}'::jsonb,
  'one serving is what the runner was shown');
select is(pg_temp.undo((select v from t where k = 'meal')), 'undone', 'the runner undoes it');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'and every row is back, ids and products included');

insert into t select 'recipe', pg_temp.app(pg_temp.meal('0201', jsonb_build_object('servings', 4)));
select is(pg_temp.listed() -> 0 -> 'after', '{"servings": 4, "per_serving": {"calories": 16, "protein_g": 18.4, "carbs_g": 4.7, "fat_g": 3}}'::jsonb,
  'a recipe''s serving is worked out as the apps do, ties and all (16.05 is 16)');
select is(pg_temp.answer((select v from t where k = 'recipe')), 'applied', 'a new yield alone is applied');
select is(pg_temp.saved() -> 'ingredients', (select v -> 'ingredients' from t where k = 'saved0'), 'and leaves the ingredients alone');
select is(pg_temp.undo((select v from t where k = 'recipe')), 'undone', 'and undone');
insert into t select 'renamed', pg_temp.app(pg_temp.meal('0201', jsonb_build_object('foods', jsonb_build_array(
  jsonb_build_object('food_id', pg_temp.id('1201'), 'item_name', 'Beef stew', 'quantity', 2)))));
select is(pg_temp.answer((select v from t where k = 'renamed')), 'applied', 'an ingredient is renamed and its quantity changed');
select is((select row(item_name, quantity, calories, external_id)::text from recipe_ingredients where recipe_id = pg_temp.id('0201')), '("Beef stew",2.00,42.8,)',
  'under a new name it is no longer the product it was');
select is(pg_temp.undo((select v from t where k = 'renamed')), 'undone', 'the runner takes that back');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'and the recipe is as it was');

insert into t select 'stale', pg_temp.app(pg_temp.meal('0101', '{"name": "Late"}'));
update meal_template_items set calories = 1 where id = pg_temp.id('1101');
select is(pg_temp.answer((select v from t where k = 'stale')), 'stale', 'one changed food is enough to refuse an edit');
update meal_template_items set calories = 303.5 where id = pg_temp.id('1101');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'and the meal keeps its name');

-- ── 3. Refused, expired, sent again ──
create function pg_temp.expire(p_k text) returns void language sql as $$
  update public.change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = p_k);
$$;
insert into t select 'old water sql', to_jsonb(pg_temp.water(1, 900));
insert into t select 'old water', pg_temp.app((select v #>> '{}' from t where k = 'old water sql'));
select pg_temp.expire('old water');
select is(pg_temp.answer((select v from t where k = 'old water')), 'expired', 'a water total unanswered for a day is not applied');
select is(pg_temp.answer((select v from t where k = 'old water'), false), 'expired', 'and a no comes too late as well');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'old water sql')) r),
  (select row(v ->> 'change_id', 'expired', 'true')::text from t where k = 'old water'), 'the app sending it again is told it expired and asks nothing new');
select is(pg_temp.has(1), '1250/500', 'the day keeps its total and the apps'' part of it');
insert into t select 'stale recipe', pg_temp.app(pg_temp.meal('0201', '{"servings": 3}'));
update recipe_ingredients set calories = 1 where id = pg_temp.id('1201');
select is(pg_temp.answer((select v from t where k = 'stale recipe')), 'stale', 'one changed ingredient is enough to refuse a recipe edit');
update recipe_ingredients set calories = 42.8 where id = pg_temp.id('1201');
insert into t select 'no sql', to_jsonb(pg_temp.meal('0101', '{"name": "Refused"}'));
insert into t select 'no', pg_temp.app((select v #>> '{}' from t where k = 'no sql'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner refuses a saved meal edit');
select is(pg_temp.answer((select v from t where k = 'no')), 'not_found', 'and a yes after the no finds nothing');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'no sql')) r),
  (select row(v ->> 'change_id', 'refused', 'true')::text from t where k = 'no'), 'the app sending it again is told it was refused and asks nothing new');
insert into t select 'old meal', pg_temp.app(pg_temp.meal('0101', '{"name": "Too late"}'));
select pg_temp.expire('old meal');
select is(pg_temp.answer((select v from t where k = 'old meal')), 'expired', 'a saved meal edit unanswered for a day is not applied');
insert into t select 'no recipe sql', to_jsonb(pg_temp.meal('0201', '{"servings": 3}'));
insert into t select 'no recipe', pg_temp.app((select v #>> '{}' from t where k = 'no recipe sql'));
select is(pg_temp.answer((select v from t where k = 'no recipe'), false), 'refused', 'the runner refuses a recipe edit');
insert into t select 'old recipe sql', to_jsonb(pg_temp.meal('0201', '{"servings": 5}'));
insert into t select 'old recipe', pg_temp.app((select v #>> '{}' from t where k = 'old recipe sql'));
select pg_temp.expire('old recipe');
select is(pg_temp.answer((select v from t where k = 'old recipe')), 'expired', 'nor is a recipe edit a day old');
create function pg_temp.recipe_closed() returns jsonb language sql as $$
  select jsonb_build_object(
    'recipe', (select to_jsonb(r) from public.recipes r where r.id = pg_temp.id('0201')),
    'ingredients', (select jsonb_agg(to_jsonb(i) order by i.position) from public.recipe_ingredients i where i.recipe_id = pg_temp.id('0201')),
    'requests', (select jsonb_agg(to_jsonb(c) order by c.request_id) from public.change_requests c
                  where c.user_id = pg_temp.id('00a1') and c.item_id = pg_temp.id('0201')),
    'spent', (select jsonb_agg(to_jsonb(l) order by l.bucket, l.window_start) from public.rate_limits l where l.user_id = pg_temp.id('00a1')));
$$;
insert into t values ('recipe closed', pg_temp.recipe_closed());
select is((select row(v #>> '{recipe,name}', jsonb_array_length(v -> 'ingredients'),
                      (select string_agg(c ->> 'status', ' ' order by c ->> 'status') from jsonb_array_elements(v -> 'requests') c
                        where c ->> 'id' in (select x.v ->> 'change_id' from t x where x.k in ('no recipe', 'old recipe'))))::text
             from t where k = 'recipe closed'),
  '(Stew,1,"refused waiting")', 'the recipe has one refused edit and one a day old');
select is(pg_temp.answer((select v from t where k = 'no recipe')), 'not_found', 'a yes after the no to a recipe edit finds nothing');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'no recipe sql')) r),
  (select row(v ->> 'change_id', 'refused', 'true')::text from t where k = 'no recipe'), 'the app sending the refused recipe edit again is told it was refused');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'old recipe sql')) r),
  (select row(v ->> 'change_id', 'expired', 'true')::text from t where k = 'old recipe'), 'and sending the one a day old again that it expired');
select is(pg_temp.recipe_closed(), (select v from t where k = 'recipe closed'),
  'the recipe, its ingredients, every request about it and the day''s allowance are exactly as they were, with no request added');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'the meal and the recipe are exactly as they were');
select is((select string_agg(c.status, ' ' order by t.k collate "C") from t join change_requests c on c.id = (t.v ->> 'change_id')::uuid
            where t.k in ('no', 'no recipe', 'old meal', 'old recipe', 'old water')),
  'refused refused waiting waiting waiting', 'none of the five is recorded as a change the app made');

-- ── 4. What may be asked ──
create function pg_temp.meal_error(p_change jsonb, p_id text default '0101') returns text language sql as $$
  select pg_temp.app_error(pg_temp.meal(p_id, p_change));
$$;
select alike(pg_temp.app_error(pg_temp.water(1, 1250)), 'MCPV1 change: nothing would change%', 'the total it has already is no change');
select alike(pg_temp.app_error(pg_temp.water(1, 20001)), 'MCPV1 amount must be%', 'a day holds up to 20 litres');
select alike(pg_temp.app_error(pg_temp.water(31, 100)), 'MCPV1 A connected app can change water at most 30 days back%', 'and only 30 days back');
select alike(pg_temp.app_error(pg_temp.water(-1, 100)), 'MCPV1 That day has not started%', 'not ahead');
select alike(pg_temp.app_error($q$ mcp_request_water_total('{"request_id": "pgtap-yes-1", "date": "2026-01-01", "amount": 1, "unit": "ml", "runner_agreed": true}') $q$),
  'MCPV1 change: unknown field "runner_agreed"%', 'the app''s word that the runner agreed is not taken');
select alike(pg_temp.meal_error(c), 'MCPV1 ' || e, e) from (values
  ('{"user_id": "x"}'::jsonb, 'change: unknown field "user_id"%'),
  ('{"name": null}', 'change: name cannot be cleared%'),
  ('{"name": "HR shake"}', 'change: a connected app cannot write heart rate into the name%'),
  ('{"servings": 2}', 'change: only a recipe has servings%'),
  ('{"name": "Oats"}', 'change: nothing would change%'),
  ('{"foods": []}', 'change: foods must be a list of 1 to 50%'),
  ('{"foods": [{"calories": 5}]}', 'food 1: item_name is required%'),
  ('{"foods": [{"item_name": "x", "calories": 10001}]}', 'food 1: calories must be from 0 to 10000%'),
  ('{"foods": [{"item_name": "x", "quantity": 2}]}', 'food 1: unknown field "quantity"%'),
  ('{"foods": [{"food_id": "7c000000-0000-4000-8000-000000001103"}]}', 'food 1: this meal holds no food with that food_id%'),
  ('{"foods": [{"food_id": "7c000000-0000-4000-8000-000000001101"}, {"food_id": "7c000000-0000-4000-8000-000000001101"}]}', 'food 2: the same food_id is there twice%')) v(c, e);
select alike(pg_temp.meal_error('{"servings": 0}', '0201'), 'MCPV1 change: servings must be a number from 1 to 99%', 'a recipe makes at least one serving');
select alike(pg_temp.meal_error('{"name": "x"}', '0102'), 'MCPN1 The runner has no saved meal%', 'another runner''s meal cannot be asked about');

-- ── 5. What it needs ──
create function pg_temp.refused(p_flag text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  update private.feature_flags set enabled = false where name = p_flag;
  r := pg_temp.app_error(p_sql);
  update private.feature_flags set enabled = true where name = p_flag;
  return r;
end;
$$;
select is((select string_agg(left(pg_temp.refused(f, q), 5), ' ') from (values
    ('mcp_own_data_write', pg_temp.water(1, 5)), ('mcp_water_write', pg_temp.water(1, 5)), ('mcp_food_log', pg_temp.water(1, 1250)),
    ('mcp_own_data_write', pg_temp.meal('0101', '{"name": "x"}')), ('mcp_saved_meals', pg_temp.meal('0101', '{"name": "x"}'))) v(f, q)),
  'MCPF1 MCPF1 MCPF1 MCPF1 MCPF1', 'each needs its switches; one that cannot read the total is not told whether it guessed it');
insert into t select 'gone', pg_temp.app(pg_temp.water(1, 5));
insert into t select 'gone meal', pg_temp.app(pg_temp.meal('0101', '{"name": "x"}'));
update auth.oauth_consents set revoked_at = now() where user_id = pg_temp.id('00a1');
select is(pg_temp.answer((select v from t where k = 'gone')) || ' ' || pg_temp.answer((select v from t where k = 'gone meal')), 'not_found not_found',
  'removing the app closes both kinds');
update auth.oauth_consents set revoked_at = null where user_id = pg_temp.id('00a1');
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id = pg_temp.id('00a1');
insert into t select 'deleted', pg_temp.app(pg_temp.meal('0201', '{"name": "x"}'));
delete from recipes where id = pg_temp.id('0201');
select is((select count(*)::int from change_requests where item_kind = 'recipe'), 0, 'deleting the recipe takes its requests and old values along');
insert into t select 'withdrawn', pg_temp.app(pg_temp.water(1, 5));
update user_profiles set health_data_consent_at = null where id = pg_temp.id('00a1');
select is((select count(*)::int from change_requests where user_id = pg_temp.id('00a1')), 0, 'withdrawing health-data consent takes every request');
select alike(pg_temp.app_error(pg_temp.water(1, 5)) || pg_temp.meal_error('{"name": "x"}'), 'MCPF1 Turn on health data consent%MCPF1 Turn on health data consent%',
  'and neither can be asked for without it');

select * from finish();
rollback;
