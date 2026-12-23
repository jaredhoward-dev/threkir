-- Pins migration 20280503100000 (issue #1684 P5.7, decisions § 3228): a
-- connected app lists the runner's own saved meals and recipes and logs one.
--
--   1. The list holds the caller's own, with one serving's amounts, and never
--      a name that mentions heart rate.
--   2. A log writes the rows the app writes, column for column.
--   3. Servings, a meal the runner names, an estimate.
--   4. A retry never logs twice, and one request_id names one meal across
--      log_food too.
--   5. The entries are corrected and deleted by the food log tools.
--   6. Bad payloads, somebody else's meal, amounts past the food log's limits.
--   7. The daily cap is log_food's. Switches, consent, page, session, grants.
begin;
select plan(53);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpmeals.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpmeals.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now()
 where id in ('3f000000-0000-4000-8000-0000000000a1', '3f000000-0000-4000-8000-0000000000b2');
insert into private.feature_flags (name, enabled)
values ('mcp_saved_meals', true), ('mcp_food_log', true), ('mcp_food_write', true), ('recently_deleted', true)
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now());

create function pg_temp.id(p_n text) returns uuid language sql immutable as $$ select ('3f000000-0000-4000-8000-0000000001' || p_n)::uuid $$;

insert into meal_templates (id, user_id, name, meal_slot, item_count, last_modified_at)
select pg_temp.id(v.n), ('3f000000-0000-4000-8000-0000000000' || v.who)::uuid, v.name, v.slot, 0, timestamptz '2026-01-01' - (v.n::int || ' hours')::interval
  from (values ('01', 'a1', 'Oats', 'breakfast'), ('02', 'a1', 'Zone 2 HR snack', null), ('03', 'a1', 'Nothing in it', null),
               ('04', 'a1', 'Feast', null), ('05', 'a1', 'Buffet', null), ('06', 'b2', 'Someone else''s', null)) as v(n, who, name, slot);
insert into meal_template_items (template_id, position, item_name, meal_slot, calories, protein_g, carbs_g, fat_g, external_id)
values
  (pg_temp.id('01'), 1, 'Banana', 'snack', 105, 1.3, 27, null, null),
  (pg_temp.id('01'), 0, 'Rolled oats', null, 303.5, 10.6, 54, 5.3, 'off:5000000000001'),
  (pg_temp.id('02'), 0, 'Max heart rate gel', null, 100, null, null, null, null),
  (pg_temp.id('04'), 0, 'Roast', null, 6000, 200, null, null, null),
  (pg_temp.id('06'), 0, 'Private', null, 1, 1, 1, 1, null);
insert into meal_template_items (template_id, position, item_name, calories)
select pg_temp.id('05'), n, 'Dish ' || n, 10 from generate_series(0, 20) n;
insert into recipes (id, user_id, name, servings, meal_slot, last_modified_at)
values (pg_temp.id('11'), '3f000000-0000-4000-8000-0000000000a1', 'Chili', 4, 'dinner', timestamptz '2026-01-02'),
       (pg_temp.id('12'), '3f000000-0000-4000-8000-0000000000a1', 'Stew', 4, null, timestamptz '2026-01-03'),
       (pg_temp.id('13'), '3f000000-0000-4000-8000-0000000000b2', 'Their recipe', 1, null, now());
insert into recipe_ingredients (recipe_id, position, item_name, quantity, calories, protein_g, carbs_g, fat_g, external_id)
values
  (pg_temp.id('11'), 0, 'Mince', 2, 332, 26.1, 0, null, 'off:5000000000002'),
  (pg_temp.id('11'), 1, 'Beans', 1.5, 114.4, 7.3, null, null, null),
  (pg_temp.id('12'), 0, 'Stew', 1.5, 42.8, 49, 12.6, 7.9, null),
  (pg_temp.id('13'), 0, 'Private', 1, 1, 1, 1, 1, null);

create temporary table said (k text primary key, v jsonb) on commit drop;
grant all on said to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'revoked' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-0000000000ff","client_id":"c1"}'
    when 'a' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"authenticated"}'
  end, true);
$$;
create function pg_temp.log(p_n text, p_request text, p_more jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('entries', jsonb_agg(l.entry order by l.n), 'repeated', bool_or(l.repeated))
    from mcp_log_saved_meal(jsonb_build_object('saved_meal_id', pg_temp.id(p_n), 'request_id', p_request) || p_more)
         with ordinality as l(entry, repeated, n);
$$;
create function pg_temp.refusal(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'not refused';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;
-- What a diary row says, without what names one write: its id, its times, and
-- the two marks that say an app logged it.
create function pg_temp.content(p_connector boolean) returns jsonb language sql as $$
  select jsonb_agg(c order by c::text)
    from (select to_jsonb(f) - 'id' - 'started_at' - 'created_at' - 'last_modified_at' - 'external_id' - 'logged_by_connector' as c
            from food_log f
           where f.user_id = '3f000000-0000-4000-8000-0000000000a1' and f.logged_by_connector = p_connector) x;
$$;

-- ── 1. The list ──
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said select 'list', mcp_list_saved_meals();
reset role;
select is((select array_agg(m ->> 'saved_meal_id' order by o) from said, jsonb_array_elements(v -> 'saved_meals') with ordinality as x(m, o) where k = 'list'),
  array(select pg_temp.id(n)::text from unnest(array['12', '11', '01', '02', '03', '04', '05']) n),
  'every saved meal and recipe of the runner''s, last changed first, and nobody else''s');
select is((select v -> 'saved_meals' -> 2 from said where k = 'list'),
  jsonb_build_object('saved_meal_id', pg_temp.id('01'), 'kind', 'meal', 'name', 'Oats', 'meal_slot', 'breakfast', 'foods', 2,
    'makes_servings', null, 'missing', array['fat_g'], 'is_estimate', false,
    'per_serving', '{"calories": 408.5, "protein_g": 11.9, "carbs_g": 81, "fat_g": 5.3}'::jsonb),
  'a saved meal is one serving of all its foods, and says which nutrient a food lacks');
select is((select v -> 'saved_meals' -> 1 from said where k = 'list'),
  jsonb_build_object('saved_meal_id', pg_temp.id('11'), 'kind', 'recipe', 'name', 'Chili', 'meal_slot', 'dinner', 'foods', 2,
    'makes_servings', 4, 'missing', array['carbs_g', 'fat_g'], 'is_estimate', false,
    'per_serving', '{"calories": 208.9, "protein_g": 15.8, "carbs_g": 0, "fat_g": null}'::jsonb),
  'a recipe is its foods times their quantity over its servings, blank where no food has the nutrient');
select is((select v -> 'saved_meals' -> 0 -> 'per_serving' ->> 'calories' from said where k = 'list'), '16',
  'a tie is rounded as the apps round it (16.05 is 16)');
select is((select v -> 'saved_meals' -> 3 -> 'name' from said where k = 'list'), 'null', 'a name that mentions heart rate is held back');
select unalike((select v::text from said where k = 'list'), '%Private%', 'and nothing of another runner''s is in it');
select unalike((select v::text from said where k = 'list'), '%heart%', 'nor is a food''s name');

-- ── 2. The same rows as the app ──
-- What logMealTemplate() and logRecipe() send for these three
-- (fixtures/saved_meal_log_cases.json holds the clients to the arithmetic).
select pg_temp.act_as('a');
set local role authenticated;
insert into food_log (user_id, item_name, meal_slot, calories, protein_g, carbs_g, fat_g, started_at, product_ref, last_modified_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'Rolled oats', 'breakfast', 303.5, 10.6, 54, 5.3, now(), 'off:5000000000001', now()),
  ('3f000000-0000-4000-8000-0000000000a1', 'Banana', 'snack', 105, 1.3, 27, null, now(), null, now()),
  ('3f000000-0000-4000-8000-0000000000a1', 'Chili', 'dinner', 208.9, 15.8, 0, null, now(), null, now()),
  ('3f000000-0000-4000-8000-0000000000a1', 'Stew', null, 16, 18.4, 4.7, 3, now(), null, now());
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said select 'oats', pg_temp.log('01', 'meals-req-0001');
insert into said select 'chili', pg_temp.log('11', 'meals-req-0002');
insert into said select 'stew', pg_temp.log('12', 'meals-req-0003');
reset role;
select is(pg_temp.content(true), pg_temp.content(false), 'a meal and two recipes are the app''s own rows, column for column');
select is((select count(*)::int from food_log where user_id = '3f000000-0000-4000-8000-0000000000a1' and logged_by_connector), 4,
  'one entry a food of a meal and one a recipe');
select is((select array_agg(e ->> 'item_name' order by o) from said, jsonb_array_elements(v -> 'entries') with ordinality x(e, o) where k = 'oats'),
  array['Rolled oats', 'Banana'], 'the reply lists them in the meal''s own order');
select ok((select bool_and(started_at = now() and last_modified_at = now() and external_id ~ '^mcp:meals-req-000\d:[0-9a-f]{32}:\d$' and not is_public)
             from food_log where user_id = '3f000000-0000-4000-8000-0000000000a1' and logged_by_connector),
  'they are private, logged now, and carry the request''s key');
select is((select array_agg(distinct f order by f) from said, jsonb_array_elements(v -> 'entries') e, jsonb_object_keys(e) f where k = 'oats'),
  (select array_agg(f order by f) from food_log l, jsonb_object_keys(private.mcp_food_row(l)) f
    where l.id = (select (v -> 'entries' -> 0 ->> 'id')::uuid from said where k = 'oats')),
  'an entry comes back with log_food''s fields and no other');

-- ── 3. Servings, the meal, an estimate ──
set local role mcp_connector;
insert into said select 'half', pg_temp.log('01', 'meals-req-0004', '{"servings": 0.5, "meal_slot": "dinner"}');
insert into said select 'twice', pg_temp.log('11', 'meals-req-0005', '{"servings": 2}');
insert into said select 'hr', pg_temp.log('02', 'meals-req-0006');
reset role;
select is((select jsonb_agg(jsonb_build_array(e -> 'meal_slot', e -> 'calories', e -> 'protein_g', e -> 'carbs_g', e -> 'fat_g') order by o)
             from said, jsonb_array_elements(v -> 'entries') with ordinality x(e, o) where k = 'half'),
  '[["dinner", 151.8, 5.3, 27, 2.7], ["dinner", 52.5, 0.7, 13.5, null]]'::jsonb,
  'half a meal is half of each food, in the meal the runner named, with the blank left blank');
select is((select (e ->> 'calories')::numeric from said, jsonb_array_elements(v -> 'entries') e where k = 'twice'), 417.8,
  'two servings are twice what one tap writes');
select is((select v -> 'entries' -> 0 -> 'item_name' from said where k = 'hr'), 'null', 'the reply holds back a food name that mentions heart rate');
select is((select count(*)::int from food_log where user_id = '3f000000-0000-4000-8000-0000000000a1' and item_name = 'Max heart rate gel'), 1,
  'which the diary has in full');
insert into food_log (user_id, item_name, calories, protein_g, carbs_g, fat_g, started_at, is_estimate)
values ('3f000000-0000-4000-8000-0000000000a1', 'Beans ', 114.4, 7.3, null, null, now() - interval '90 days', true),
       ('3f000000-0000-4000-8000-0000000000a1', 'Banana', 106, 1.3, 27, null, now(), true),
       ('3f000000-0000-4000-8000-0000000000b2', 'Rolled oats', 303.5, 10.6, 54, 5.3, now(), true);
set local role mcp_connector;
insert into said select 'guess', pg_temp.log('11', 'meals-req-0007');
insert into said select 'sure', pg_temp.log('01', 'meals-req-0008');
insert into said select 'relist', mcp_list_saved_meals();
reset role;
select is((select v -> 'entries' -> 0 -> 'is_estimate' from said where k = 'guess'), 'true',
  'a recipe with a food the diary marks as a guess is logged as an estimate, as the phone logs it');
select is((select jsonb_agg(distinct e -> 'is_estimate') from said, jsonb_array_elements(v -> 'entries') e where k = 'sure'), '[false]'::jsonb,
  'other amounts, or another runner''s guess, do not mark one');
select is((select jsonb_agg(m -> 'is_estimate' order by o) from said, jsonb_array_elements(v -> 'saved_meals') with ordinality x(m, o) where k = 'relist'),
  '[false, true, false, false, false, false, false]'::jsonb, 'and the list says which are');

-- ── 4. Retries ──
create function pg_temp.entries() returns integer language sql as $$
  select count(*)::int from food_log where user_id = '3f000000-0000-4000-8000-0000000000a1' and logged_by_connector $$;
insert into said select 'before', to_jsonb(pg_temp.entries());
set local role mcp_connector;
insert into said select 'oats again', pg_temp.log('01', 'meals-req-0001');
reset role;
select is((select v from said where k = 'oats again'), (select jsonb_set(v, '{repeated}', 'true') from said where k = 'oats'),
  'the same request answers with the same entries');
update meal_template_items set calories = 1 where template_id = pg_temp.id('01');
delete from recipes where id = pg_temp.id('12');
select pg_temp.act_as('a');
set local role authenticated;
update food_log set calories = 20 where id = (select (v -> 'entries' -> 0 ->> 'id')::uuid from said where k = 'stew');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select is(pg_temp.log('01', 'meals-req-0001') -> 'repeated', 'true', 'also after the saved meal was changed');
select is(pg_temp.log('12', 'meals-req-0003') #> '{entries,0,calories}', '20', 'or deleted, and after the runner corrected the entry');
select is(pg_temp.log('01', 'meals-req-0004', '{"servings": 0.50, "meal_slot": "dinner"}') -> 'repeated', 'true', '0.50 servings is 0.5');
select matches(pg_temp.refusal($$ select pg_temp.log('01', 'meals-req-0001', '{"servings": 2}') $$), '^MCPV1 this request_id already logged a different meal',
  'the same request_id with other servings is refused');
select matches(pg_temp.refusal($$ select mcp_log_food('{"request_id": "meals-req-0001", "entries": [{"item_name": "Tea", "is_estimate": false}]}') $$),
  '^MCPV1 this request_id already logged a different meal', 'as is log_food with it');
select lives_ok($$ select mcp_log_food('{"request_id": "meals-req-0100", "entries": [{"item_name": "Tea", "is_estimate": false}]}') $$, 'a meal goes in through log_food');
select matches(pg_temp.refusal($$ select pg_temp.log('01', 'meals-req-0100') $$), '^MCPV1 this request_id already logged a different meal',
  'and its request_id is not one for a saved meal');
reset role;
select is(pg_temp.entries(), (select v::int from said where k = 'before'), 'none of the retries logged anything: one entry is the runner''s now and one is the tea');

-- ── 5. Undo ──
set local role mcp_connector;
select is(mcp_update_food_entry((select (v -> 'entries' -> 0 ->> 'id')::uuid from said where k = 'chili'), '{"calories": 210}') #> '{entry,calories}', '210.0',
  'update_food_entry corrects an entry');
select is(mcp_delete_food_entry((select (v -> 'entries' -> 0 ->> 'id')::uuid from said where k = 'chili')) -> 'repeated', 'false',
  'and delete_food_entry takes it out');
select matches(pg_temp.refusal($$ select pg_temp.log('11', 'meals-req-0002') $$), '^MCPV1 this request_id already logged a meal, which was deleted since',
  'a late retry does not bring back what was deleted');
reset role;
select is((select name from recipes where id = pg_temp.id('11')), 'Chili', 'the saved recipe is untouched');

-- ── 6. What is refused ──
create temporary table spent on commit drop as
  select sum(count)::int as n from rate_limits where user_id = '3f000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day';
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.log('06', 'meals-req-0200') $$), '^MCPV1 no saved meal', 'another runner''s meal is not there');
select matches(pg_temp.refusal($$ select pg_temp.log('13', 'meals-req-0200') $$), '^MCPV1 no saved meal', 'nor is their recipe');
select matches(pg_temp.refusal($$ select pg_temp.log('03', 'meals-req-0200') $$), '^MCPV1 that saved meal holds no foods', 'an empty meal logs nothing');
select matches(pg_temp.refusal($$ select pg_temp.log('05', 'meals-req-0200') $$), '^MCPV1 that saved meal holds 21 foods, and at most 20', 'log_food''s limit a call holds');
select matches(pg_temp.refusal($$ select pg_temp.log('04', 'meals-req-0200', '{"servings": 2}') $$), '^MCPV1 food 1 of that many servings: calories must be from 0 to 10000',
  'and so does its limit an entry');
select is(array(select s from unnest(array['0', '-1', '20.01', '"2"', 'true']) s
                 where pg_temp.refusal(format($$ select pg_temp.log('01', 'meals-req-0200', '{"servings": %s}') $$, s)) !~ '^MCPV1 servings must be'), '{}'::text[],
  'servings are a number from 0.01 to 20');
select matches(pg_temp.refusal($$ select pg_temp.log('01', 'meals-req-0200', '{"meal_slot": "brunch"}') $$), '^MCPV1 the meal: meal_slot must be', 'a meal is one of the four');
select matches(pg_temp.refusal($$ select pg_temp.log('01', 'meals-req-0200', '{"started_at": "2020-01-01T08:00:00Z"}') $$), '^MCPV1 started_at is more than 30 days ago', 'log_food''s window holds');
select matches(pg_temp.refusal($$ select pg_temp.log('01', 'meals-req-0200', '{"calories": 1}') $$), '^MCPV1 this takes only', 'amounts cannot be sent');
select matches(pg_temp.refusal($$ select pg_temp.log('01', 'undo-3f00000000004000800000000000aaaa') $$), '^MCPV1 request_id is required', 'an undo''s request_id is not one for a meal');
select matches(pg_temp.refusal($$ select mcp_log_saved_meal('{"saved_meal_id": "oats", "request_id": "meals-req-0200"}') $$), '^MCPV1 saved_meal_id is required', 'an id is an id');
reset role;
select is((select sum(count)::int from rate_limits where user_id = '3f000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day'),
  (select n from spent), 'no refusal spends the day''s entries');

-- ── 7. The cap and the gates ──
update rate_limits set count = 99 where user_id = '3f000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day';
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.log('01', 'meals-req-0300') $$), '^MCPL1 Connected apps can log at most 100 food entries a day; nothing was logged',
  'a two-food meal does not fit in the one entry log_food left');
reset role;
select is((select count(*)::int from food_log where external_id like 'mcp:meals-req-0300:%'), 0, 'and none of it is logged');
create function pg_temp.both() returns text language sql as $$
  select pg_temp.refusal('select mcp_list_saved_meals()') || ' | ' || pg_temp.refusal($r$ select pg_temp.log('01', 'meals-req-0400') $r$) $$;
update private.feature_flags set enabled = false where name = 'mcp_saved_meals';
select is(pg_temp.both(), 'MCPF1 Saved meals are not switched on for connected apps. | MCPF1 Saved meals are not switched on for connected apps.', 'off, neither works');
update private.feature_flags set enabled = true where name = 'mcp_saved_meals';
update private.feature_flags set enabled = false where name = 'mcp_food_write';
select is(pg_temp.both(), 'not refused | MCPF1 Logging food from a connected app is not switched on.', 'without the food tools there is a list and no log');
update private.feature_flags set enabled = true where name = 'mcp_food_write';
select set_config('request.jwt.claims', '', true);
update user_profiles set health_data_consent_at = null where id = '3f000000-0000-4000-8000-0000000000a1';
select pg_temp.act_as('app');
select matches(pg_temp.both(), '^MCPF1 Turn on health data consent.* \| MCPF1 Turn on health data consent', 'both need health data consent');
select set_config('request.jwt.claims', '', true);
update user_profiles set health_data_consent_at = now() where id = '3f000000-0000-4000-8000-0000000000a1';
select pg_temp.act_as('revoked');
select matches(pg_temp.both(), '^MCPF1 Access to Threkir was revoked.* \| MCPF1 Access to Threkir was revoked', 'and a live connection');
select pg_temp.act_as('app');
create or replace function private.mcp_consent_page() returns integer language sql stable security definer set search_path = '' as $$ select 2 $$;
select matches(pg_temp.both(), '^MCPF1 The Threkir page the runner approved.* \| MCPF1 The Threkir page the runner approved', 'and the page that listed them');
select is(array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
                 where has_function_privilege(r, 'public.mcp_list_saved_meals()', 'execute')
                    or has_function_privilege(r, 'public.mcp_log_saved_meal(jsonb)', 'execute')
                    or has_table_privilege(r, 'public.meal_templates', 'select') and r = 'mcp_connector'
                    or has_table_privilege(r, 'public.recipes', 'select') and r = 'mcp_connector'),
  array['mcp_connector', 'service_role'], 'only the connector''s role and the service role may call them');
select ok(not exists (select 1 from unnest(array['meal_templates', 'meal_template_items', 'recipes', 'recipe_ingredients']) t
                       where has_any_column_privilege('mcp_connector', 'public.' || t, 'select, insert, update')),
  'and the connector''s role reaches none of the tables');

select * from finish();
rollback;
