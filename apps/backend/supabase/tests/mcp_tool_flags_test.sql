-- Pins migration 20280221130000 (decisions § 3046): the connector's feature
-- flags in one read, public.mcp_tool_flags().
--
--   1. Every key is present and a missing row reads false.
--   2. Each key follows its own private.feature_flags row.
--   3. Only booleans, only the known keys.
--   4. Only mcp_connector and service_role may call it; the per-flag public
--      wrappers it replaced are gone, the private readers the policies use
--      are not.

begin;
select plan(9);

delete from private.feature_flags where name in ('mcp_food_log', 'mcp_food_write', 'mcp_plan_write', 'mcp_training_write', 'mcp_gym_write', 'mcp_goal_write', 'mcp_gear', 'mcp_gear_edit', 'mcp_gym_log_write', 'mcp_training_load_read', 'mcp_plan_upkeep', 'mcp_saved_routes', 'mcp_own_data_write', 'mcp_race_write', 'mcp_saved_meals', 'mcp_water_write', 'mcp_settings', 'mcp_run_notes');

-- pgTAP lives in `extensions`, which the role is (rightly) not granted;
-- this grant lasts only for the test's own transaction.
grant usage on schema extensions to mcp_connector;

-- ── 1. Missing rows ──
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","client_id":"c1"}';
select is(mcp_tool_flags(), '{"food_log": false, "food_write": false, "gear": false, "gear_edit": false, "goal_write": false, "gym_log_write": false, "gym_write": false, "own_data_write": false, "plan_upkeep": false, "plan_write": false, "race_write": false, "run_notes": false, "saved_meals": false, "saved_routes": false, "settings": false, "training_load_read": false, "training_write": false, "water_write": false}'::jsonb,
  'with no flag rows every key is present and false');

-- ── 2. Each key its own row ──
reset role;
insert into private.feature_flags (name, enabled) values ('mcp_food_log', true), ('mcp_plan_write', false);
set local role mcp_connector;
select is(mcp_tool_flags(), '{"food_log": true, "food_write": false, "gear": false, "gear_edit": false, "goal_write": false, "gym_log_write": false, "gym_write": false, "own_data_write": false, "plan_upkeep": false, "plan_write": false, "race_write": false, "run_notes": false, "saved_meals": false, "saved_routes": false, "settings": false, "training_load_read": false, "training_write": false, "water_write": false}'::jsonb, 'food_log on alone');

reset role;
update private.feature_flags set enabled = (name = 'mcp_plan_write') where name in ('mcp_food_log', 'mcp_plan_write');
set local role mcp_connector;
select is(mcp_tool_flags(), '{"food_log": false, "food_write": false, "gear": false, "gear_edit": false, "goal_write": false, "gym_log_write": false, "gym_write": false, "own_data_write": false, "plan_upkeep": false, "plan_write": true, "race_write": false, "run_notes": false, "saved_meals": false, "saved_routes": false, "settings": false, "training_load_read": false, "training_write": false, "water_write": false}'::jsonb, 'plan_write on alone');

-- ── 3. Shape ──
reset role;
insert into private.feature_flags (name, enabled) values ('mcp_unrelated_gate', true);
set local role mcp_connector;
select is(
  (select array_agg(k order by k) from jsonb_object_keys(mcp_tool_flags()) k),
  array['food_log', 'food_write', 'gear', 'gear_edit', 'goal_write', 'gym_log_write', 'gym_write', 'own_data_write', 'plan_upkeep', 'plan_write', 'race_write', 'run_notes', 'saved_meals', 'saved_routes', 'settings', 'training_load_read', 'training_write', 'water_write'],
  'only the connector flags it names, not every mcp_ row');
select is(
  (select count(*)::int from jsonb_each(mcp_tool_flags()) e where jsonb_typeof(e.value) <> 'boolean'),
  0,
  'every value is a boolean');

-- ── 4. Grants ──
reset role;
select is(
  array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r, 'public.mcp_tool_flags()', 'execute')
         order by r),
  array['mcp_connector', 'service_role'],
  'mcp_tool_flags is callable by mcp_connector and service_role only');
select ok(to_regprocedure('public.mcp_food_log_enabled()') is null, 'public.mcp_food_log_enabled is gone');
select ok(to_regprocedure('public.mcp_plan_write_enabled()') is null, 'public.mcp_plan_write_enabled is gone');
select ok(
  to_regprocedure('private.mcp_food_log_enabled()') is not null
    and to_regprocedure('private.mcp_plan_write_enabled()') is not null,
  'the private readers the food_log policy and the plan write gate call remain');

select * from finish();
rollback;
