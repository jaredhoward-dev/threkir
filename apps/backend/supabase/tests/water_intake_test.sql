-- Pins migration 20280318100000 (decisions § 3121): water intake on the
-- account.
--
--   1. A runner reads only their own rows and cannot write the table.
--   2. adjust_water_intake adds a change to the stored count, never below 0
--      or above 20 L, so an old device cannot overwrite a newer total.
--   3. import_device_water moves a device's counts across once: a new day
--      takes the device's count, a day already held keeps the larger.
--   4. mcp_water_intake answers the runner's own day only with the food log
--      flag, health-data consent and a live session, and is the connector's
--      only way in.
--   5. anon calls none of it; account deletion takes the rows.
begin;
select plan(28);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000003a1', 'authenticated', 'authenticated', 'a@water.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000003b2', 'authenticated', 'authenticated', 'b@water.local', '', now(), now());

select tests.confirm_consent();

update user_profiles set health_data_consent_at = now(), date_of_birth = date '1990-01-01'
 where id in ('3f000000-0000-4000-8000-0000000003a1', '3f000000-0000-4000-8000-0000000003b2');

insert into water_intake (user_id, day, ml) values
  ('3f000000-0000-4000-8000-0000000003b2', current_date, 1500);

-- ── 1. Owner-only, no direct writes ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000003a1","role":"authenticated"}';

select is((select count(*)::int from water_intake), 0, 'another runner''s water is not visible');
select throws_ok($$ insert into water_intake (user_id, day, ml) values ('3f000000-0000-4000-8000-0000000003a1', current_date, 250) $$,
  '42501', null, 'the table takes no direct insert');
select throws_ok($$ update water_intake set ml = 0 $$, '42501', null, 'nor a direct update');

-- ── 2. Changes, not totals ──
select is(adjust_water_intake(current_date, 250), 250, 'a first tap starts the day at 250 ml');
select is(adjust_water_intake(current_date, 250), 500, 'a second tap adds to it');
select is(adjust_water_intake(current_date, -250), 250, 'a removal takes 250 off');
select is(adjust_water_intake(current_date, -1000), 0, 'never below zero');
select is(adjust_water_intake(current_date - 1, 20000), 20000, 'a day can hold 20 L');
select is(adjust_water_intake(current_date - 1, 250), 20000, 'and no more');
select throws_ok($$ select adjust_water_intake(current_date, 20001) $$, '22023', null, 'a change past 20 L is refused');
select throws_ok($$ select adjust_water_intake(null, 250) $$, '22023', null, 'a day is needed');
select throws_ok($$ select adjust_water_intake(current_date + 30, 250) $$, '22023', null, 'a day far ahead is refused');
select is((select count(*)::int from water_intake), 2, 'the runner sees both their days');

-- ── 3. A device's counts move across once ──
select is(import_device_water(jsonb_build_object(
  (current_date)::text, 750,
  (current_date - 2)::text, 1000,
  (current_date - 3)::text, 0,
  'not-a-day', 500,
  (current_date - 4)::text, 'many'
)), 2, 'two days are imported; zero, bad keys and non-numbers are skipped');
select is(import_device_water(jsonb_build_object('2026-02-31', 500, '2026-13-01', 500, '0000-01-01', 500, (current_date - 5)::text, 250)), 1,
  'a key shaped like a day that is not one is skipped, and the rest still comes across');
select is((select ml from water_intake where day = current_date), 750, 'a day already held keeps the larger count');
select is((select ml from water_intake where day = current_date - 2), 1000, 'a new day takes the device''s count');
select is(import_device_water(jsonb_build_object((current_date)::text, 250)), 1, 'a smaller count is answered');
select is((select ml from water_intake where day = current_date), 750, 'but does not lower the day');
select throws_ok($$ select import_device_water('[1]'::jsonb) $$, '22023', null, 'only an object is taken');
select is((select count(*)::int from water_intake where user_id = '3f000000-0000-4000-8000-0000000003b2'), 0,
  'still none of the other runner''s rows');

-- ── 4. The connector's read ──
reset role;
insert into private.feature_flags (name, enabled) values ('mcp_food_log', true)
  on conflict (name) do update set enabled = true;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000035a', '3f000000-0000-4000-8000-0000000003a1', now(), now());

grant usage on schema extensions to mcp_connector;
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000003a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000035a","client_id":"c1"}';
select is(mcp_water_intake(current_date), jsonb_build_object('date', current_date, 'drunk_ml', 750), 'the runner''s own day');
select is(mcp_water_intake(current_date - 9) -> 'drunk_ml', 'null'::jsonb, 'a day with nothing logged reads null, not zero');
select throws_ok($$ select count(*) from water_intake $$, '42501', null, 'the connector cannot read the table itself');

reset role;
update private.feature_flags set enabled = false where name = 'mcp_food_log';
set local role mcp_connector;
select is(mcp_water_intake(current_date), null, 'nothing with the food log switched off');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_food_log';
update user_profiles set health_data_consent_at = null where id = '3f000000-0000-4000-8000-0000000003a1';
set local role mcp_connector;
select is(mcp_water_intake(current_date), null, 'nothing without health-data consent');

-- ── 5. anon and deletion ──
reset role;
select ok(not has_function_privilege('anon', 'public.adjust_water_intake(date, integer)', 'execute')
  and not has_function_privilege('anon', 'public.import_device_water(jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.mcp_water_intake(date)', 'execute')
  and not has_function_privilege('authenticated', 'public.mcp_water_intake(date)', 'execute'),
  'anon calls none of it, and only the connector reads through mcp_water_intake');

set local "request.jwt.claims" = '';
delete from auth.users where id = '3f000000-0000-4000-8000-0000000003b2';
select is((select count(*)::int from water_intake where user_id = '3f000000-0000-4000-8000-0000000003b2'), 0,
  'deleting the account takes its water');

select * from finish();
rollback;
