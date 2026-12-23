-- Pins migration 20280318100000 (decisions § 3121): water intake on the
-- account.
--
--   1. A runner reads only their own rows and cannot write the table.
--   2. adjust_water_intake adds a change to the stored count, never below 0
--      or above 20 L, so an old device cannot overwrite a newer total. A
--      tap sent again with its request id counts once; the ids are kept 90
--      days, longer than a client keeps a waiting tap.
--   3. import_device_water moves a device's counts across once: a new day
--      takes the device's count, a day already held keeps the larger.
--   4. mcp_water_intake answers the runner's own day only with the food log
--      flag, health-data consent and a live session, and is the connector's
--      only way in.
--   5. anon calls none of it; account deletion takes the rows.
begin;
select plan(46);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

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
select is(adjust_water_intake(current_date, 250, 'tap-000001'), 250, 'a first tap starts the day at 250 ml');
select is(adjust_water_intake(current_date, 250, 'tap-000002'), 500, 'a second tap adds to it');
select is(adjust_water_intake(current_date, -250, 'tap-000003'), 250, 'a removal takes 250 off');
select is(adjust_water_intake(current_date, -1000, 'tap-000004'), 0, 'never below zero');
select is(adjust_water_intake(current_date - 1, 20000, 'tap-000005'), 20000, 'a day can hold 20 L');
select is(adjust_water_intake(current_date - 1, 250, 'tap-000006'), 20000, 'and no more');
select throws_ok($$ select adjust_water_intake(current_date, 20001, 'tap-000007') $$, '22023', null, 'a change past 20 L is refused');
select throws_ok($$ select adjust_water_intake(null, 250, 'tap-000008') $$, '22023', null, 'a day is needed');
select throws_ok($$ select adjust_water_intake(current_date + 30, 250, 'tap-000009') $$, '22023', null, 'a day far ahead is refused');
select is((select count(*)::int from water_intake), 2, 'the runner sees both their days');

-- A tap whose reply was lost is sent again with the same id.
select is(adjust_water_intake(current_date - 60, 250, 'retry-0001'), 250, 'a tap for a day weeks ago is taken');
select is(adjust_water_intake(current_date - 60, 500, 'retry-0002'), 750, 'another tap follows');
select is(adjust_water_intake(current_date - 60, 250, 'retry-0001'), 750, 'the first sent again adds nothing and answers the current total');
select is((select ml from water_intake where day = current_date - 60), 750, 'and the day is unchanged');
select throws_ok($$ select adjust_water_intake(current_date - 59, 250, 'retry-0001') $$, '22023',
  'adjust_water_intake: this request id was used for another day or change', 'the same id for another day is refused');
select throws_ok($$ select adjust_water_intake(current_date - 60, -250, 'retry-0001') $$, '22023',
  'adjust_water_intake: this request id was used for another day or change', 'or for another change');
select is((select count(*)::int from water_intake where day = current_date - 59), 0, 'a refused tap adds nothing');
select throws_ok($$ select adjust_water_intake(current_date, 250, null) $$, '22023',
  'adjust_water_intake: the request id must be 8 to 64 letters, digits, - or _', 'a request id is needed');
select throws_ok($$ select adjust_water_intake(current_date, 250, 'short') $$, '22023',
  'adjust_water_intake: the request id must be 8 to 64 letters, digits, - or _', 'a short one is refused');
select throws_ok($$ select adjust_water_intake(current_date, 250, 'has a space') $$, '22023',
  'adjust_water_intake: the request id must be 8 to 64 letters, digits, - or _', 'and one with other characters');
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000003b2","role":"authenticated"}';
select is(adjust_water_intake(current_date - 60, 1000, 'retry-0001'), 1000, 'another runner may use the same id');
select throws_ok($$ select count(*) from private.water_intake_requests $$, '42501', null, 'no client reads the ids');
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000003a1","role":"authenticated"}';

reset role;
insert into private.water_intake_requests (user_id, request_id, day, delta_ml, created_at) values
  ('3f000000-0000-4000-8000-0000000003a1', 'purge-day-89', current_date - 89, 250, now() - interval '89 days'),
  ('3f000000-0000-4000-8000-0000000003a1', 'purge-day-91', current_date - 91, 250, now() - interval '91 days');
select is(private.purge_stale_water_intake_requests(), 1, 'the purge takes the id past 90 days');
select is((select array_agg(request_id) from private.water_intake_requests where request_id like 'purge-day-%'), array['purge-day-89'],
  'and keeps the one from day 89');
select is((select command from cron.job where jobname = 'purge-stale-water-intake-requests'),
  'select private.purge_stale_water_intake_requests()', 'the purge runs on its own schedule');
set local role authenticated;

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
select ok(not has_function_privilege('anon', 'public.adjust_water_intake(date, integer, text)', 'execute')
  and not has_function_privilege('anon', 'public.import_device_water(jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.mcp_water_intake(date)', 'execute')
  and not has_function_privilege('authenticated', 'public.mcp_water_intake(date)', 'execute'),
  'anon calls none of it, and only the connector reads through mcp_water_intake');
select ok(has_function_privilege('authenticated', 'public.adjust_water_intake(date, integer, text)', 'execute')
  and not has_function_privilege('authenticated', 'private.purge_stale_water_intake_requests()', 'execute')
  and not has_function_privilege('service_role', 'private.purge_stale_water_intake_requests()', 'execute'),
  'a signed-in runner can tap, and no API role can run the purge');
select is((select count(*)::int from pg_proc where proname = 'adjust_water_intake'), 1, 'there is no form without a request id');

set local "request.jwt.claims" = '';
delete from auth.users where id = '3f000000-0000-4000-8000-0000000003b2';
select is((select count(*)::int from water_intake where user_id = '3f000000-0000-4000-8000-0000000003b2'), 0,
  'deleting the account takes its water');
select is((select count(*)::int from private.water_intake_requests where user_id = '3f000000-0000-4000-8000-0000000003b2'), 0,
  'and its request ids');

select * from finish();
rollback;
