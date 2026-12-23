-- Pins migration 20280502100000 (issue #1684 P5.6, decisions § 3227): water
-- added and corrected by a connected app.
--
--   1. An addition counts once per request id, on the runner's own day, within
--      its bounds, and the reply gives the day's total only where
--      get_nutrition_targets does.
--   2. It adds up with taps made offline on a phone, sent through
--      adjust_water_intake before or after it, and with a phone's old counts
--      sent through import_device_water.
--   3. An app corrects or takes back only what it added, and never takes water
--      the runner has already taken off, or the runner's own.
--   4. Setting a day's total needs the edit level, a yes and the total shown.
--   5. The switch, the consent and the session are all needed. Withdrawal, the
--      purge and account deletion take the additions, and no client reads them.
begin;
select plan(69);
-- What each consent page opens is mcp_consent_page_test.sql's subject, and which
-- writes each level refuses mcp_app_levels_test.sql's.
select tests.connector_on_newest_page();
create or replace function private.mcp_app_level() returns text
  language sql stable security definer set search_path = '' as $$ select current_setting('test.level') $$;
set local test.level = 'add';

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@appwater.local', '', now(), now()),
  ('5f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@appwater.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now(), date_of_birth = date '1990-01-01'
 where id::text like '5f000000-%';
insert into user_settings (user_id, prefs) values
  ('5f000000-0000-4000-8000-0000000000a1', '{"time_zone": "UTC"}'),
  ('5f000000-0000-4000-8000-0000000000b2', '{}')
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled) values ('mcp_water_write', true), ('mcp_food_log', true)
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('5f000000-0000-4000-8000-00000000005a', '5f000000-0000-4000-8000-0000000000a1', now(), now()),
  ('5f000000-0000-4000-8000-00000000005b', '5f000000-0000-4000-8000-0000000000b2', now(), now());
grant usage on schema extensions to mcp_connector;

create function pg_temp.as_app(p_who text default 'a1', p_client text default 'app-one') returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', '5f000000-0000-4000-8000-0000000000' || p_who, 'role', 'mcp_connector',
    'session_id', '5f000000-0000-4000-8000-00000000005' || left(p_who, 1), 'client_id', p_client)::text, true);
$$;
create function pg_temp.as_phone(p_who text default 'a1') returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', '5f000000-0000-4000-8000-0000000000' || p_who, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.today() returns date language sql as $$ select (now() at time zone 'UTC')::date $$;
create function pg_temp.water(p_day date) returns text language sql security definer as $$
  select w.ml || '/' || w.app_ml from public.water_intake w
   where w.user_id = '5f000000-0000-4000-8000-0000000000a1' and w.day = p_day;
$$;
grant execute on all functions in schema pg_temp to public;
create temp table ids (k text primary key, id uuid);
grant all on ids to public;

-- ── 1. Adding ──
select pg_temp.as_app();
set local role mcp_connector;
select is(mcp_add_water('{"request_id":"drink-0001","amount":500,"unit":"ml"}') - 'addition_id',
  jsonb_build_object('date', pg_temp.today(), 'added_ml', 500, 'day_total_ml', 500, 'repeated', false),
  'an addition with no date lands on the runner''s today and answers the new total');
select is(mcp_add_water('{"request_id":"drink-0001","amount":500,"unit":"ml"}') -> 'repeated', 'true'::jsonb,
  'the same request again is a repeat');
select is(pg_temp.water(pg_temp.today()), '500/500', 'and adds nothing');
select throws_like($$ select mcp_add_water('{"request_id":"drink-0001","amount":300,"unit":"ml"}') $$,
  'This request_id already added a different amount%', 'the same id for another amount is refused');
select throws_like($$ select mcp_add_water(jsonb_build_object('request_id', 'drink-0001', 'amount', 500, 'unit', 'ml', 'date', pg_temp.today() - 1)) $$,
  'This request_id already added a different amount%', 'or for another day');
select is(mcp_add_water('{"request_id":"drink-0002","amount":16,"unit":"fl_oz"}') -> 'day_total_ml', '973'::jsonb,
  '16 US fl oz is 473 ml');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":0,"unit":"ml"}') $$, 'MCPV1', null, 'nothing is no drink');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":-250,"unit":"ml"}') $$, 'MCPV1', null, 'nor less than nothing');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":5001,"unit":"ml"}') $$, 'MCPV1', null, 'at most 5 litres a call');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":500,"unit":"fl_oz"}') $$, 'MCPV1', null, 'in either unit');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":1,"unit":"cup"}') $$, 'MCPV1', null, 'a unit it does not know is refused');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":1}') $$, 'MCPV1', null, 'and no unit');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":"500","unit":"ml"}') $$, 'MCPV1', null, 'the amount is a number');
select throws_ok($$ select mcp_add_water('{"request_id":"short","amount":500,"unit":"ml"}') $$, 'MCPV1', null, 'the request id has a shape');
select throws_ok($$ select mcp_add_water('{"amount":500,"unit":"ml"}') $$, 'MCPV1', null, 'and is needed');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":500,"unit":"ml","user_id":"x"}') $$, 'MCPV1', null, 'an unknown field is refused');
select throws_ok($$ select mcp_add_water('{"request_id":"drink-0003","amount":500,"unit":"ml","date":"2026-02-31"}') $$, 'MCPV1', null, 'and a day that does not exist');
select throws_ok($$ select mcp_add_water(null) $$, 'MCPV1', null, 'and no payload');
select throws_ok($$ select mcp_add_water(jsonb_build_object('request_id', 'drink-0003', 'amount', 500, 'unit', 'ml', 'date', pg_temp.today() + 1)) $$,
  'MCPV1', 'That day has not started yet for the runner.', 'water is not added ahead');
select throws_like($$ select mcp_add_water(jsonb_build_object('request_id', 'drink-0003', 'amount', 500, 'unit', 'ml', 'date', pg_temp.today() - 31)) $$,
  '%at most 30 days back%', 'nor more than 30 days back');
select is(pg_temp.water(pg_temp.today()), '973/973', 'no refusal left anything');
reset role;

-- The two zones are 26 hours apart, so their days always differ.
update user_settings set prefs = '{"time_zone": "Etc/GMT-14"}' where user_id = '5f000000-0000-4000-8000-0000000000b2';
select pg_temp.as_app('b2');
select is((mcp_add_water('{"request_id":"zone-00001","amount":100,"unit":"ml"}') ->> 'date')::date,
  (now() at time zone 'Etc/GMT-14')::date, 'the day is the runner''s, east of UTC');
update user_settings set prefs = '{"time_zone": "Etc/GMT+12"}' where user_id = '5f000000-0000-4000-8000-0000000000b2';
select is((mcp_add_water('{"request_id":"zone-00002","amount":100,"unit":"ml"}') ->> 'date')::date,
  (now() at time zone 'Etc/GMT+12')::date, 'and west of it');
select is((mcp_add_water('{"request_id":"zone-00001","amount":100,"unit":"ml"}') ->> 'date')::date,
  (now() at time zone 'Etc/GMT-14')::date, 'a retry once the day has changed is still the first call');
update user_settings set prefs = '{}' where user_id = '5f000000-0000-4000-8000-0000000000b2';
select throws_like($$ select mcp_add_water('{"request_id":"zone-00003","amount":100,"unit":"ml"}') $$,
  'Threkir does not know the runner''s time zone%', 'with no zone set the day has to be named');
select lives_ok($$ select mcp_add_water(jsonb_build_object('request_id', 'zone-00003', 'amount', 100, 'unit', 'ml', 'date', current_date)) $$,
  'and then it is taken');

-- The limits of a day.
select pg_temp.as_app();
select lives_ok($$ select mcp_add_water(jsonb_build_object('request_id', 'limit-' || n, 'amount', 5000, 'unit', 'ml', 'date', pg_temp.today() - 20))
  from generate_series(100, 101) n $$, 'apps can add 10 litres to a day');
select throws_ok($$ select mcp_add_water(jsonb_build_object('request_id', 'limit-102', 'amount', 1, 'unit', 'ml', 'date', pg_temp.today() - 20)) $$,
  'MCPL1', null, 'and no more');
select pg_temp.as_app('a1', 'app-two');
select throws_ok($$ select mcp_add_water(jsonb_build_object('request_id', 'limit-102', 'amount', 1, 'unit', 'ml', 'date', pg_temp.today() - 20)) $$,
  'MCPL1', null, 'counting every app');
insert into water_intake (user_id, day, ml) values ('5f000000-0000-4000-8000-0000000000a1', pg_temp.today() - 21, 19900);
select throws_like($$ select mcp_add_water(jsonb_build_object('request_id', 'limit-103', 'amount', 101, 'unit', 'ml', 'date', pg_temp.today() - 21)) $$,
  '%more than 20 litres%', 'a day past 20 litres is refused rather than cut short');

-- ── 2. With a phone's waiting taps, in every order ──
create function pg_temp.tap(p_day date, p_ml integer) returns integer language plpgsql as $$
begin
  perform pg_temp.as_phone();
  return public.adjust_water_intake(p_day, p_ml, gen_random_uuid()::text);
end $$;
create function pg_temp.app_adds(p_day date, p_ml integer) returns uuid language plpgsql as $$
begin
  perform pg_temp.as_app();
  return (public.mcp_add_water(jsonb_build_object('request_id', gen_random_uuid(), 'amount', p_ml, 'unit', 'ml', 'date', p_day)) ->> 'addition_id')::uuid;
end $$;
create function pg_temp.app_sets(p_id uuid, p_ml integer) returns jsonb language plpgsql as $$
begin
  perform pg_temp.as_app();
  return public.mcp_correct_added_water(p_id, p_ml, 'ml');
end $$;

-- 250 ml already there; the phone holds +250, -250, +250; the app adds 500
-- before the tap numbered p_at.
create function pg_temp.add_among_taps(p_day date, p_at integer) returns text language plpgsql as $$
declare
  v_taps integer[] := array[250, 250, -250, 250];
begin
  for i in 1 .. 5 loop
    if i = p_at then perform pg_temp.app_adds(p_day, 500); end if;
    if i <= 4 then perform pg_temp.tap(p_day, v_taps[i]); end if;
  end loop;
  return pg_temp.water(p_day);
end $$;
select results_eq($$ select pg_temp.add_among_taps(pg_temp.today() - n, n) from generate_series(1, 5) n $$,
  $$ select '1000/500' from generate_series(1, 5) $$, 'taps sent before, between or after an addition all count, with it');

-- The runner has 250 of their own and the app's 500. On the phone they take off
-- two glasses, one of them the app's water, and add one; the app takes its 500
-- back before the tap numbered p_at.
create function pg_temp.undo_among_taps(p_day date, p_at integer) returns text language plpgsql as $$
declare
  v_taps integer[] := array[-250, -250, 250];
  v_id uuid;
begin
  perform pg_temp.tap(p_day, 250);
  v_id := pg_temp.app_adds(p_day, 500);
  for i in 1 .. 4 loop
    if i = p_at then perform pg_temp.app_sets(v_id, 0); end if;
    if i <= 3 then perform pg_temp.tap(p_day, v_taps[i]); end if;
  end loop;
  return pg_temp.water(p_day);
end $$;
select results_eq($$ select pg_temp.undo_among_taps(pg_temp.today() - 5 - n, n) from generate_series(1, 4) n $$,
  $$ select '250/0' from generate_series(1, 4) $$, 'and the app taking its water back leaves the runner''s last glass, in any order');

-- A phone's counts from before water moved to the account.
select pg_temp.app_adds(pg_temp.today() - 10, 500);
select pg_temp.as_phone();
select import_device_water(jsonb_build_object((pg_temp.today() - 10)::text, 750));
select is(pg_temp.water(pg_temp.today() - 10), '1250/500', 'a phone''s old count goes under what an app added, and does not swallow it');
select import_device_water(jsonb_build_object((pg_temp.today() - 10)::text, 750));
select is(pg_temp.water(pg_temp.today() - 10), '1250/500', 'sent twice it changes nothing');
select import_device_water(jsonb_build_object((pg_temp.today() - 10)::text, 500));
select is(pg_temp.water(pg_temp.today() - 10), '1250/500', 'and a smaller count does not lower the day');
select import_device_water(jsonb_build_object((pg_temp.today() - 11)::text, 750));
select pg_temp.app_adds(pg_temp.today() - 11, 500);
select is(pg_temp.water(pg_temp.today() - 11), '1250/500', 'the other way round comes to the same');

-- ── 3. Correcting ──
select pg_temp.tap(pg_temp.today() - 12, 1000);
insert into ids select 'mine', pg_temp.app_adds(pg_temp.today() - 12, 500);
select pg_temp.as_app();
set local role mcp_connector;
select is(mcp_correct_added_water((select id from ids where k = 'mine'), 750, 'ml') - 'addition_id',
  jsonb_build_object('date', pg_temp.today() - 12, 'added_ml', 750, 'previous_ml', 500, 'day_total_ml', 1750,
                     'changed', true, 'already_taken_off_ml', 0), 'an app raises what it added');
select is(mcp_correct_added_water((select id from ids where k = 'mine'), 750, 'ml') -> 'changed', 'false'::jsonb, 'sent again it changes nothing');
select is(mcp_correct_added_water((select id from ids where k = 'mine'), 250, 'ml') -> 'day_total_ml', '1250'::jsonb, 'lowers it');
select is(mcp_correct_added_water((select id from ids where k = 'mine'), 0, 'ml') -> 'day_total_ml', '1000'::jsonb,
  'and takes it back, leaving the runner''s own');
select is(mcp_correct_added_water((select id from ids where k = 'mine'), 500, 'ml') -> 'day_total_ml', '1500'::jsonb, 'which can be undone');
select throws_ok($$ select mcp_correct_added_water((select id from ids where k = 'mine'), 5001, 'ml') $$, 'MCPV1', null, 'within the same bounds');
select throws_ok($$ select mcp_correct_added_water((select id from ids where k = 'mine'), null, 'ml') $$, 'MCPV1', null, 'an amount is needed');
select throws_ok($$ select mcp_correct_added_water((select id from ids where k = 'mine'), 'NaN', 'ml') $$, 'MCPV1', null, 'and has to be one');
select pg_temp.as_app('a1', 'app-two');
select throws_ok($$ select mcp_correct_added_water((select id from ids where k = 'mine'), 0, 'ml') $$, 'MCPN1', null, 'another app cannot change it');
select pg_temp.as_app('b2');
select throws_ok($$ select mcp_correct_added_water((select id from ids where k = 'mine'), 0, 'ml') $$, 'MCPN1', null, 'nor the same app for another runner');
reset role;
select pg_temp.tap(pg_temp.today() - 12, -1500);
select pg_temp.tap(pg_temp.today() - 12, 250);
select is(pg_temp.app_sets((select id from ids where k = 'mine'), 0) - 'addition_id' - 'date',
  '{"added_ml":0,"previous_ml":500,"day_total_ml":250,"changed":true,"already_taken_off_ml":500}'::jsonb,
  'water the runner already took off is not taken twice, and the reply says so');

-- ── 4. The day's total ──
select pg_temp.as_app();
set local role mcp_connector;
select throws_like($$ select mcp_set_water_total(true, pg_temp.today() - 12, 250, 2000, 'ml') $$,
  'The runner has not allowed this app%', 'at the add level the total is the runner''s');
set local test.level = 'edit';
select throws_like($$ select mcp_set_water_total(false, pg_temp.today() - 12, 250, 2000, 'ml') $$, 'Show the runner the change%', 'their yes is needed');
select throws_like($$ select mcp_set_water_total(true, pg_temp.today() - 12, 500, 2000, 'ml') $$, '%not the current_ml you sent%', 'and the total as it stands');
select throws_like($$ select mcp_set_water_total(true, pg_temp.today() - 13, 0, 2000, 'ml') $$, '%not the current_ml you sent%', 'nothing logged is not 0');
select is(mcp_set_water_total(true, pg_temp.today() - 12, 250, 2000, 'ml'),
  jsonb_build_object('date', pg_temp.today() - 12, 'previous_ml', 250, 'day_total_ml', 2000, 'changed', true), 'then it is set');
select is(mcp_set_water_total(true, pg_temp.today() - 12, 250, 2000, 'ml') -> 'changed', 'false'::jsonb, 'a repeat changes nothing');
select is(mcp_set_water_total(true, pg_temp.today() - 13, null, 1000, 'ml') -> 'day_total_ml', '1000'::jsonb, 'a day with nothing logged can be set');
select throws_ok($$ select mcp_set_water_total(true, pg_temp.today() - 13, 1000, 20001, 'ml') $$, 'MCPV1', null, 'up to 20 litres');
reset role;
select pg_temp.tap(pg_temp.today() - 12, 250);
select is(pg_temp.water(pg_temp.today() - 12), '2250/0', 'a tap still waiting on the phone is added to it');
insert into ids select 'under', pg_temp.app_adds(pg_temp.today() - 14, 500);
select mcp_set_water_total(true, pg_temp.today() - 14, 500, 200, 'ml');
select is(pg_temp.water(pg_temp.today() - 14), '200/200', 'the apps'' part never passes the total');

-- ── 5. What it needs, and what is left ──
set local test.level = 'add';
update private.feature_flags set enabled = false where name = 'mcp_food_log';
select is(mcp_add_water('{"request_id":"gate-00001","amount":100,"unit":"ml"}') -> 'day_total_ml', 'null'::jsonb,
  'where the food log is switched off the water is added and the total is not told');
set local test.level = 'edit';
select throws_ok($$ select mcp_set_water_total(true, pg_temp.today(), 1, 2, 'ml') $$, 'MCPF1', null, 'and it cannot be set');
update private.feature_flags set enabled = false where name = 'mcp_water_write';
select throws_ok($$ select mcp_add_water('{"request_id":"gate-00002","amount":100,"unit":"ml"}') $$, 'MCPF1',
  'Adding water from a connected app is not switched on.', 'the switch is needed');
update private.feature_flags set enabled = true where name = 'mcp_water_write';

select pg_temp.as_phone();
set local role authenticated;
select throws_ok($$ select count(*) from water_app_additions $$, '42501', null, 'no client reads the additions');
reset role;
select ok(not has_table_privilege('mcp_connector', 'public.water_app_additions', 'select')
  and not has_function_privilege('authenticated', 'public.mcp_add_water(jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'public.mcp_correct_added_water(uuid, numeric, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.mcp_set_water_total(boolean, date, integer, numeric, text)', 'execute')
  and not has_function_privilege('service_role', 'private.purge_stale_water_app_additions()', 'execute'),
  'nor the connector, whose functions are its own');

update water_app_additions set created_at = now() - interval '31 days' where id = (select id from ids where k = 'mine');
select throws_ok($$ select pg_temp.app_sets((select id from ids where k = 'mine'), 0) $$, 'MCPN1', null, 'after 30 days an addition cannot be changed');
select is(private.purge_stale_water_app_additions() || ' ' || (select command from cron.job where jobname = 'purge-stale-water-app-additions'),
  '1 select private.purge_stale_water_app_additions()', 'and the daily purge takes it');

update user_profiles set health_data_consent_at = null where id = '5f000000-0000-4000-8000-0000000000a1';
select is((select count(*)::int from water_app_additions where user_id = '5f000000-0000-4000-8000-0000000000a1'), 0,
  'withdrawing health-data consent erases the additions');
select is(pg_temp.water(pg_temp.today() - 10), '1250/500', 'and leaves the day''s water, as for the runner''s own taps');
select pg_temp.as_app();
select throws_ok($$ select mcp_add_water('{"request_id":"gate-00003","amount":100,"unit":"ml"}') $$, 'MCPF1',
  'Turn on health data consent in Threkir to add water from a connected app.', 'nothing is added without it');
delete from auth.sessions where id = '5f000000-0000-4000-8000-00000000005b';
select pg_temp.as_app('b2');
select throws_ok($$ select mcp_add_water('{"request_id":"gate-00004","amount":100,"unit":"ml"}') $$, 'MCPF1', null, 'nor once the app is disconnected');
delete from auth.users where id = '5f000000-0000-4000-8000-0000000000b2';
select is((select count(*)::int from water_app_additions where user_id = '5f000000-0000-4000-8000-0000000000b2'), 0,
  'deleting the account takes them too');

select * from finish();
rollback;
