-- Pins migration 20280328100000 (issue #1684 P0.3, decisions § 3158): a switch
-- can be off, on for testers, or on for everyone.
--
--   1. Off: a tester and a non-tester both see it off.
--   2. On for testers: the tester's tools/list flags, all seven gates, a write
--      and mcp_list_food_log open; the non-tester's do not, though the
--      non-tester calls the database directly with a live session and consent.
--   3. An account taken off the tester list loses it at once, on the same
--      token.
--   4. On for everyone: both.
--   5. Fail closed: an unknown switch, a null name, a null account, a row that
--      somehow holds both states. A gate that reads `enabled` alone sees a
--      testers row as off.
--   6. Nobody can read who the testers are, or ask about another account.
begin;
select plan(37);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

-- A: a tester. B: not one.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3a580000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@testerswitch.local', '', now(), now()),
  ('3a580000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@testerswitch.local', '', now(), now());

select tests.confirm_consent();

update user_profiles set health_data_consent_at = now()
 where id in ('3a580000-0000-4000-8000-0000000000a1', '3a580000-0000-4000-8000-0000000000b2');

insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('3a580000-0000-4000-8000-00000000005a', '3a580000-0000-4000-8000-0000000000a1', now(), now()),
  ('3a580000-0000-4000-8000-00000000005b', '3a580000-0000-4000-8000-0000000000b2', now(), now());

insert into app_admins (user_id) values ('3a580000-0000-4000-8000-0000000000a1');

insert into food_log (user_id, item_name, meal_slot, calories, started_at, is_public) values
  ('3a580000-0000-4000-8000-0000000000a1', 'Oats', 'breakfast', 350, now(), false),
  ('3a580000-0000-4000-8000-0000000000b2', 'Oats', 'breakfast', 350, now(), false);

delete from private.feature_flags
 where name in ('mcp_food_log', 'mcp_food_write', 'mcp_gear', 'mcp_gear_edit', 'mcp_goal_write', 'mcp_gym_log_write', 'mcp_gym_write', 'mcp_plan_upkeep', 'mcp_plan_write',
                'mcp_own_data_write', 'mcp_race_write', 'mcp_run_notes', 'mcp_saved_meals', 'mcp_saved_routes', 'mcp_settings',
                'mcp_training_load_read', 'mcp_training_write', 'mcp_water_write');
insert into private.feature_flags (name, enabled)
  select 'mcp_' || k, false
    from unnest(array['food_log', 'food_write', 'gear', 'gear_edit', 'goal_write', 'gym_log_write', 'gym_write', 'own_data_write', 'plan_upkeep', 'plan_write',
                      'race_write', 'run_notes', 'saved_meals', 'saved_routes', 'settings', 'training_load_read', 'training_write', 'water_write']) k;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'tester' then '{"sub":"3a580000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3a580000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'other' then '{"sub":"3a580000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"3a580000-0000-4000-8000-00000000005b","client_id":"c1"}'
  end, true);
$$;

-- What each gate the write functions and mcp_list_food_log call answers for
-- the account in the claims, in the order mcp_tool_flags() keys them.
create function pg_temp.gates() returns boolean[] language sql as $$
  select array[
    private.mcp_food_log_enabled(), private.mcp_food_write_enabled(), private.mcp_gear_enabled(), private.mcp_gear_edit_enabled(),
    private.mcp_goal_write_enabled(),
    private.mcp_gym_log_write_enabled(), private.mcp_gym_write_enabled(), private.mcp_own_data_write_enabled(), private.mcp_plan_upkeep_enabled(),
    private.mcp_plan_write_enabled(), private.mcp_race_write_enabled(), private.mcp_run_notes_enabled(), private.mcp_saved_meals_enabled(), private.mcp_saved_routes_enabled(),
    private.mcp_settings_enabled(), private.mcp_training_load_read_enabled(), private.mcp_training_write_enabled(), private.mcp_water_write_enabled()];
$$;

-- pgTAP lives in `extensions`, which the role is (rightly) not granted;
-- this grant lasts only for the test's own transaction.
grant usage on schema extensions to mcp_connector;

-- ── 1. Off ──
select pg_temp.act_as('tester');
select is(pg_temp.gates(), array_fill(false, array[18]), 'off: every gate is shut for a tester');
set local role mcp_connector;
select is(mcp_tool_flags(),
  '{"food_log": false, "food_write": false, "gear": false, "gear_edit": false, "goal_write": false, "gym_log_write": false, "gym_write": false, "own_data_write": false, "plan_upkeep": false, "plan_write": false, "race_write": false, "run_notes": false, "saved_meals": false, "saved_routes": false, "settings": false, "training_load_read": false, "training_write": false, "water_write": false}'::jsonb,
  'off: a tester sees no gated tool');
select throws_ok(
  $$ select mcp_create_gym_routine('{"request_id": "pgtap-tst-0001", "title": "T", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'MCPF1', 'Creating gym routines from a connected app is not switched on.', 'off: a tester''s write is refused');
reset role;
select pg_temp.act_as('other');
select is(pg_temp.gates(), array_fill(false, array[18]), 'off: every gate is shut for a non-tester');

-- ── 2. On for testers ──
update private.feature_flags set testers = true where name like 'mcp\_%';

select pg_temp.act_as('tester');
select is(pg_temp.gates(), array_fill(true, array[18]), 'testers: every gate is open for a tester');
set local role mcp_connector;
select is(mcp_tool_flags(),
  '{"food_log": true, "food_write": true, "gear": true, "gear_edit": true, "goal_write": true, "gym_log_write": true, "gym_write": true, "own_data_write": true, "plan_upkeep": true, "plan_write": true, "race_write": true, "run_notes": true, "saved_meals": true, "saved_routes": true, "settings": true, "training_load_read": true, "training_write": true, "water_write": true}'::jsonb,
  'testers: a tester sees every gated tool');
select lives_ok(
  $$ select mcp_create_gym_routine('{"request_id": "pgtap-tst-0002", "title": "T", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'testers: a tester''s write goes through');
select is((select count(*)::int from mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)), 1,
  'testers: a tester reads their own food log');

reset role;
select is((select count(*)::int from gym_routines where author_id = '3a580000-0000-4000-8000-0000000000a1'), 1,
  'testers: the tester''s routine is stored');
select pg_temp.act_as('other');
select is(pg_temp.gates(), array_fill(false, array[18]), 'testers: every gate is shut for a non-tester');
set local role mcp_connector;
select is(mcp_tool_flags(),
  '{"food_log": false, "food_write": false, "gear": false, "gear_edit": false, "goal_write": false, "gym_log_write": false, "gym_write": false, "own_data_write": false, "plan_upkeep": false, "plan_write": false, "race_write": false, "run_notes": false, "saved_meals": false, "saved_routes": false, "settings": false, "training_load_read": false, "training_write": false, "water_write": false}'::jsonb,
  'testers: a non-tester sees no gated tool');
select throws_ok(
  $$ select mcp_create_gym_routine('{"request_id": "pgtap-tst-0003", "title": "T", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'MCPF1', 'Creating gym routines from a connected app is not switched on.',
  'testers: a non-tester calling the function directly is refused');
select is((select count(*)::int from mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)), 0,
  'testers: a non-tester reads no food log, with consent and a live session');

-- One switch on for testers opens only itself.
reset role;
update private.feature_flags set testers = (name = 'mcp_gym_write') where name like 'mcp\_%';
select pg_temp.act_as('tester');
select is(pg_temp.gates(), array[false, false, false, false, false, false, true, false, false, false, false, false, false, false, false, false, false, false], 'each switch has its own state');

-- ── 6. Nobody can read who the testers are ──
set local role mcp_connector;
select throws_ok($$ select user_id from app_admins $$, '42501', null, 'a connected app cannot read the tester list');
select throws_ok($$ select testers from private.feature_flags $$, '42501', null, 'or a switch''s state');
select throws_ok($$ select private.is_feature_tester('3a580000-0000-4000-8000-0000000000a1') $$, '42501', null,
  'or ask whether an account is a tester');
select throws_ok($$ select private.feature_flag_on_for('mcp_gym_write', '3a580000-0000-4000-8000-0000000000a1') $$, '42501', null,
  'or ask the shared check about another account');
reset role;
set local "request.jwt.claims" = '{"sub":"3a580000-0000-4000-8000-0000000000b2","role":"authenticated"}';
set local role authenticated;
select is((select count(*)::int from app_admins where user_id = '3a580000-0000-4000-8000-0000000000a1'), 0,
  'a signed-in non-tester reads no tester row');
select throws_ok($$ select testers from private.feature_flags $$, '42501', null, 'nor a switch''s state');
reset role;
select is(
  array(select f || ' ' || r
          from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r,
               unnest(array['private.is_feature_tester(uuid)', 'private.feature_flag_on_for(text, uuid)']) f
         where has_function_privilege(r, f, 'execute')),
  '{}'::text[],
  'no role may execute either function that takes an account id');

-- ── 3. Taken off the list ──
delete from app_admins where user_id = '3a580000-0000-4000-8000-0000000000a1';
select pg_temp.act_as('tester');
select is(pg_temp.gates(), array_fill(false, array[18]), 'removed: every gate shuts at once');
set local role mcp_connector;
select is(mcp_tool_flags() -> 'gym_write', 'false'::jsonb, 'removed: the tool is no longer listed on the same token');
select throws_ok(
  $$ select mcp_create_gym_routine('{"request_id": "pgtap-tst-0004", "title": "T", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'MCPF1', 'Creating gym routines from a connected app is not switched on.', 'removed: a write is refused');

-- ── 4. On for everyone ──
reset role;
update private.feature_flags set testers = false, enabled = true where name = 'mcp_gym_write';
select pg_temp.act_as('other');
select is(pg_temp.gates(), array[false, false, false, false, false, false, true, false, false, false, false, false, false, false, false, false, false, false], 'everyone: the gate is open for a non-tester');
set local role mcp_connector;
select is(mcp_tool_flags() -> 'gym_write', 'true'::jsonb, 'everyone: a non-tester sees the tool');
select lives_ok(
  $$ select mcp_create_gym_routine('{"request_id": "pgtap-tst-0005", "title": "T", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'everyone: a non-tester''s write goes through');
reset role;
select is((select count(*)::int from gym_routines where author_id = '3a580000-0000-4000-8000-0000000000b2'), 1,
  'everyone: the non-tester''s routine is stored, and it is the only one: the earlier refusal wrote nothing');

-- ── 5. Fail closed ──
insert into app_admins (user_id) values ('3a580000-0000-4000-8000-0000000000a1');
select ok(private.feature_flag_on_for('mcp_gym_write', '3a580000-0000-4000-8000-0000000000a1'),
  'the shared check answers true for a switch on for everyone');
select is(private.feature_flag_on_for('mcp_no_such_switch', '3a580000-0000-4000-8000-0000000000a1'), false,
  'an unknown switch is off, even for a tester');
select is(private.feature_flag_on_for(null, '3a580000-0000-4000-8000-0000000000a1'), false, 'a null name is off');
select is(private.feature_flag_on_for('mcp_gym_write', null), false, 'a null account gets nothing, even when on for everyone');
update private.feature_flags set enabled = false, testers = true where name = 'mcp_gym_write';
select is(private.feature_flag_on_for('mcp_gym_write', null), false, 'or when on for testers');
select throws_ok($$ update private.feature_flags set enabled = true where name = 'mcp_gym_write' $$, '23514', null,
  'turning on enabled over testers is refused');
alter table private.feature_flags drop constraint feature_flags_one_state;
update private.feature_flags set enabled = true where name = 'mcp_gym_write';
select is(private.feature_flag_on_for('mcp_gym_write', '3a580000-0000-4000-8000-0000000000a1'), false,
  'a row that holds both states is off, even for a tester');

-- Every gate outside the connector reads `enabled` alone.
insert into private.feature_flags (name, enabled, testers) values ('audience_sharing', false, true)
  on conflict (name) do update set enabled = false, testers = true;
select pg_temp.act_as('tester');
select is(private.audience_sharing_enabled(), false, 'a gate that reads enabled alone sees a testers row as off');

select set_config('request.jwt.claims', '', true);
select is(
  (select bool_or(e.value::boolean) from jsonb_each_text(mcp_tool_flags()) e), false,
  'with no account in the token every flag is off');

select * from finish();
rollback;
