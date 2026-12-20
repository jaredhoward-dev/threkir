-- Pins migration 20280305100000 (decisions § 3109): what the Claude
-- connector's food tools gained.
--
--   1. Estimates and the extended nutrients are stored and returned.
--   2. Calories that cannot fit the macros are refused; spirits, beer, fibre
--      foods and entries with a macro missing are not.
--   3. A request_id reused for another meal is refused and writes nothing,
--      while a true repeat still answers after the entry was corrected, and a
--      runner's own row carrying the same external_id is never returned.
--   4. Only the token user's own connector rows of the last 30 days change or
--      go, a null clears a value, and both calls return the row as it was.
--   5. mcp_nutrition_inputs counts excluded sources without measuring them,
--      and answers null without consent, the flag or a live session.
--   6. Neither `authenticated` nor `anon` can call any of it.
begin;
select plan(47);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpc.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpc.local', '', now(), now());

select tests.confirm_consent();

update user_profiles set health_data_consent_at = now(), height_cm = 170, gender = 'female', date_of_birth = date '1990-01-01'
 where id in ('3f000000-0000-4000-8000-0000000000a1', '3f000000-0000-4000-8000-0000000000b2');

insert into private.feature_flags (name, enabled) values ('mcp_food_log', true), ('mcp_food_write', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now());

insert into food_log (id, user_id, item_name, started_at, external_id) values
  ('3f000000-0000-4000-8000-00000000f001', '3f000000-0000-4000-8000-0000000000a1', 'App entry', now(), null),
  ('3f000000-0000-4000-8000-00000000f002', '3f000000-0000-4000-8000-0000000000b2', 'Their entry', now(), null);
insert into food_log (id, user_id, item_name, started_at, logged_by_connector) values
  ('3f000000-0000-4000-8000-00000000f003', '3f000000-0000-4000-8000-0000000000a1', 'Old entry', now() - interval '31 days', true);

grant usage on schema extensions to mcp_connector;
create temporary table t (k text primary key, v jsonb) on commit drop;
grant all on t to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Estimates and extended nutrients ──
insert into t select 'wrap', r.entry from mcp_log_food($j${"request_id":"req-wrap-01","meal_slot":"lunch","entries":[
  {"item_name":"Wrap","calories":450,"protein_g":28,"carbs_g":45,"fat_g":16,"fiber_g":5.04,"sugar_g":4,"sodium_mg":900,"saturated_fat_g":5,"cholesterol_mg":60,"is_estimate":true}]}$j$::jsonb) r;
select is((select v ->> 'is_estimate' from t where k = 'wrap'), 'true', 'an estimate comes back as one');
select is((select array[v ->> 'fiber_g', v ->> 'sugar_g', v ->> 'sodium_mg', v ->> 'saturated_fat_g', v ->> 'cholesterol_mg'] from t where k = 'wrap'),
  array['5.0', '4.0', '900.0', '5.0', '60.0'], 'the extended nutrients are stored and returned');
select is((select count(*)::int from food_log where is_estimate and logged_by_connector and fiber_g = 5.0), 1,
  'the role can read the new columns of its own rows');
select ok(not (select v ? 'external_id' or v ? 'user_id' or v ? 'is_public' from t where k = 'wrap'),
  'a returned row carries no external_id, user_id or is_public');
select throws_ok($$ select mcp_log_food('{"entries":[{"item_name":"A","is_estimate":"yes"}]}'::jsonb) $$,
  'MCPV1', 'entry 1: is_estimate must be true or false', 'is_estimate must be a boolean');
select throws_ok($$ select mcp_log_food('{"entries":[{"item_name":"A","sodium_mg":100001}]}'::jsonb) $$,
  'MCPV1', 'entry 1: sodium_mg must be from 0 to 100000', 'sodium past its ceiling is refused');

-- ── 2. Calories against macros ──
select throws_like($$ select mcp_log_food('{"entries":[{"item_name":"Banana","calories":9000,"protein_g":1,"carbs_g":27,"fat_g":0}]}'::jsonb) $$,
  'entry 1: 9000 kcal is too many for the macros sent, which hold about 112 kcal.%', 'a banana at 9000 kcal is refused');
select throws_like($$ select mcp_log_food('{"entries":[{"item_name":"Banana","calories":9000,"carbs_g":27}]}'::jsonb) $$,
  'entry 1: 9000 kcal is too many%', 'and with only its carbs sent');
select throws_like($$ select mcp_log_food('{"entries":[{"item_name":"Oil","calories":90,"protein_g":0,"carbs_g":0,"fat_g":100}]}'::jsonb) $$,
  'entry 1: 90 kcal is too few for the macros sent, which hold about 900 kcal.%', '100 g of fat at 90 kcal is refused');
select lives_ok($$ select mcp_log_food('{"entries":[
  {"item_name":"Wine, 750 ml","calories":620,"protein_g":0.5,"carbs_g":19,"fat_g":0},
  {"item_name":"Whisky, 50 ml","calories":110,"protein_g":0,"carbs_g":0,"fat_g":0},
  {"item_name":"Beer, 2.5 l","calories":1075,"protein_g":11,"carbs_g":90,"fat_g":0},
  {"item_name":"Psyllium husk","calories":20,"protein_g":0,"carbs_g":80,"fat_g":0,"fiber_g":70},
  {"item_name":"Erythritol","calories":0,"protein_g":0,"carbs_g":100,"fat_g":0},
  {"item_name":"Butter","calories":717,"protein_g":0.9,"carbs_g":0.1,"fat_g":81},
  {"item_name":"Long day, all food","calories":5200,"protein_g":150},
  {"item_name":"Unlabelled feast","calories":4500}]}'::jsonb) $$,
  'alcohol, fibre, sweeteners, fats and partly known entries pass');

-- ── 3. request_id ──
select throws_like($$ select mcp_log_food('{"request_id":"req-wrap-01","entries":[{"item_name":"Pizza","calories":800}]}'::jsonb) $$,
  'this request_id already logged a different meal%', 'a reused request_id with another meal is refused');
select throws_like($$ select mcp_log_food($j${"request_id":"req-wrap-01","meal_slot":"dinner","entries":[
  {"item_name":"Wrap","calories":450,"protein_g":28,"carbs_g":45,"fat_g":16,"fiber_g":5.04,"sugar_g":4,"sodium_mg":900,"saturated_fat_g":5,"cholesterol_mg":60,"is_estimate":true}]}$j$::jsonb) $$,
  'this request_id already logged a different meal%', 'a different meal slot alone is different content');
select is((select count(*)::int from food_log where item_name = 'Pizza'), 0, 'the refused meal wrote nothing');

-- ── 4. Change and delete ──
insert into t select 'upd', mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'),
  '{"calories":520,"sugar_g":null,"is_estimate":false}'::jsonb);
select is((select array[v #>> '{entry,calories}', v #>> '{entry,sugar_g}', v #>> '{entry,is_estimate}', v #>> '{entry,protein_g}', v #>> '{entry,meal_slot}'] from t where k = 'upd'),
  array['520.0', null, 'false', '28.0', 'lunch'], 'an update sets what it names, clears a null and leaves the rest');
select is((select v -> 'previous' from t where k = 'upd'), (select v from t where k = 'wrap'), 'and returns the row as it was');
select is((select array_agg(r.repeated::text || '/' || (r.entry ->> 'calories')) from mcp_log_food($j${"request_id":"req-wrap-01","meal_slot":"lunch","entries":[
  {"item_name":"Wrap","calories":450.0,"protein_g":28,"carbs_g":45,"fat_g":16,"fiber_g":5,"sugar_g":4,"sodium_mg":900,"saturated_fat_g":5,"cholesterol_mg":60,"is_estimate":true}]}$j$::jsonb) r),
  array['true/520.0'], 'the same meal sent again after a correction is a repeat, not a conflict');
select lives_ok($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'), (select (v -> 'previous') - 'id' - 'logged_by_connector' from t where k = 'upd')) $$,
  'sending the previous row back is accepted');
select is((select calories || '/' || sugar_g || '/' || is_estimate from food_log where item_name = 'Wrap'), '450.0/4.0/true', 'and undoes the change');
select throws_ok($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'), '{}'::jsonb) $$,
  'MCPV1', 'send at least one field to change', 'an empty change is refused');
select throws_ok($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'), '{"user_id":"3f000000-0000-4000-8000-0000000000b2","logged_by_connector":false}'::jsonb) $$,
  'MCPV1', 'send at least one field to change', 'fields outside the food itself are not changes');
select throws_ok($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'), '{"item_name":null}'::jsonb) $$,
  'MCPV1', 'the entry: needs item_name', 'a name cannot be cleared');
select throws_like($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'), '{"calories":9000}'::jsonb) $$,
  'the entry: 9000 kcal is too many%', 'the calorie check runs on the changed entry');
select throws_ok($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'), jsonb_build_object('started_at', (now() - interval '31 days')::text)) $$,
  'MCPV1', 'started_at is more than 30 days ago; log older meals in Threkir', 'an entry cannot be moved out of the window');
select lives_ok($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'), jsonb_build_object('started_at', (now() - interval '2 days')::text)) $$,
  'an entry can move to another day');

select throws_like($$ select mcp_update_food_entry('3f000000-0000-4000-8000-00000000f001', '{"calories":1}'::jsonb) $$,
  'That entry was logged in Threkir%', 'an entry the runner logged cannot be changed');
select throws_like($$ select mcp_delete_food_entry('3f000000-0000-4000-8000-00000000f001') $$,
  'That entry was logged in Threkir%', 'or deleted');
select throws_like($$ select mcp_update_food_entry('3f000000-0000-4000-8000-00000000f002', '{"calories":1}'::jsonb) $$,
  'There is no food log entry with that id.%', 'another user''s entry reads as missing');
select throws_like($$ select mcp_delete_food_entry('3f000000-0000-4000-8000-00000000f002') $$,
  'There is no food log entry with that id.%', 'for a delete too');
select throws_like($$ select mcp_delete_food_entry('3f000000-0000-4000-8000-00000000f003') $$,
  'That entry is more than 30 days old%', 'an entry too old to log again stays');

insert into t select 'del', mcp_delete_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap'));
select is((select array[v ->> 'item_name', v ->> 'calories', v ->> 'is_estimate'] from t where k = 'del'), array['Wrap', '450.0', 'true'],
  'a delete returns the whole row');
select is((select count(*)::int from food_log where item_name = 'Wrap'), 0, 'and the row is gone');
select throws_like($$ select mcp_delete_food_entry((select (v ->> 'id')::uuid from t where k = 'wrap')) $$,
  'There is no food log entry with that id.%', 'deleting it again says so');

reset role;
select is((select count(*)::int from food_log where id in ('3f000000-0000-4000-8000-00000000f001', '3f000000-0000-4000-8000-00000000f002', '3f000000-0000-4000-8000-00000000f003')), 3,
  'the refused entries are all still there');
-- The runner's own row carrying a connector external_id, as a saved meal
-- logged again would.
insert into food_log (user_id, item_name, external_id) values
  ('3f000000-0000-4000-8000-0000000000a1', 'Saved meal copy', 'mcp:req-copy-01:00000000000000000000000000000000:1');
set local role mcp_connector;
select is((select array_agg((r.entry ->> 'item_name') || '/' || r.repeated) from mcp_log_food('{"request_id":"req-copy-01","entries":[{"item_name":"Tea"}]}'::jsonb) r),
  array['Tea/false'], 'a runner''s own row under an mcp: external_id is not taken for the request''s');

-- ── 5. Targets ──
reset role;
insert into body_metrics (user_id, weight_kg, recorded_at) values
  ('3f000000-0000-4000-8000-0000000000a1', 70, now() - interval '9 days'),
  ('3f000000-0000-4000-8000-0000000000a1', 60, now() - interval '1 day'),
  ('3f000000-0000-4000-8000-0000000000b2', 99, now());
insert into runs (user_id, started_at, duration_s, distance_m, source) values
  ('3f000000-0000-4000-8000-0000000000a1', now() - interval '1 hour', 1800, 5000, 'app'),
  ('3f000000-0000-4000-8000-0000000000a1', now() - interval '3 hours', 3600, 11111, 'garmin'),
  ('3f000000-0000-4000-8000-0000000000b2', now() - interval '1 hour', 1800, 7777, 'app');
set local role mcp_connector;
insert into t select 'inputs', mcp_nutrition_inputs(current_date, now() - interval '12 hours', now() + interval '12 hours');
select is((select array[v ->> 'weight_kg', v ->> 'height_cm', v ->> 'sex'] from t where k = 'inputs'), array['60.00', '170', 'female'],
  'the latest weight, height and sex of the token user');
select is((select (v ->> 'age_years')::int from t where k = 'inputs'), extract(year from age((now() at time zone 'UTC')::date, date '1990-01-01'))::int, 'the age in whole years');
select ok(not (select v::text like '%1990%' from t where k = 'inputs'), 'the date of birth never leaves');
select is((select jsonb_array_length(v -> 'run_distances_m') from t where k = 'inputs'), 1, 'one eligible run');
select is((select (v ->> 'hidden_activities')::int from t where k = 'inputs'), 1, 'the Garmin run is counted');
select ok(not (select v::text like '%11111%' or v::text like '%7777%' from t where k = 'inputs'), 'its distance is not returned, nor another user''s run');
select is((select v -> 'plan_assignments' from t where k = 'inputs'), '[]'::jsonb, 'no nutrition plan is an empty list');

reset role;
update private.feature_flags set enabled = false where name = 'mcp_food_log';
set local role mcp_connector;
-- refusal: the inputs are health data behind the flag
select is(mcp_nutrition_inputs(current_date, now() - interval '12 hours', now()), null, 'null with the food log flag off');
select throws_ok($$ select mcp_delete_food_entry('3f000000-0000-4000-8000-00000000f001') $$,
  'MCPF1', 'Logging food from Claude is not switched on.', 'no delete with the flag off');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_food_log';
alter table public.user_profiles disable trigger user;
update user_profiles set health_data_consent_at = null where id = '3f000000-0000-4000-8000-0000000000a1';
alter table public.user_profiles enable trigger user;
set local role mcp_connector;
-- refusal: the inputs are health data behind the runner's consent
select is(mcp_nutrition_inputs(current_date, now() - interval '12 hours', now()), null, 'null without health-data consent');
select throws_ok($$ select mcp_update_food_entry('3f000000-0000-4000-8000-00000000f001', '{"calories":1}'::jsonb) $$,
  'MCPF1', 'Turn on health data consent in Threkir to log food from Claude.', 'no update without consent');
reset role;
delete from auth.sessions where id = '3f000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok($$ select mcp_delete_food_entry('3f000000-0000-4000-8000-00000000f001') $$,
  'MCPF1', 'Access to Threkir was revoked or has expired; reconnect the connector.', 'no delete once the session is gone');

-- ── 6. Not for first-party sessions ──
reset role;
select is_empty(
  $$ select r.r || ' ' || f.f
       from unnest(array['anon', 'authenticated']) as r(r),
            unnest(array['public.mcp_log_food(jsonb)', 'public.mcp_update_food_entry(uuid, jsonb)',
                         'public.mcp_delete_food_entry(uuid)', 'public.mcp_nutrition_inputs(date, timestamptz, timestamptz)',
                         'private.mcp_food_write_gate()', 'private.mcp_food_own_entry(uuid)']) as f(f)
      where has_function_privilege(r.r, f.f, 'execute') $$,
  'anon and authenticated can call none of the connector''s food functions');

select * from finish();
rollback;
