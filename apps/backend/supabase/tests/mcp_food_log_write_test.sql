-- Pins migrations 20280221100000 (decisions § 3044) and 20280305100000
-- (decisions § 3109): the Claude connector's log_food write. The correction
-- tools and the targets read are mcp_food_corrections_test.sql's.
--
--   1. With a live grant session, both flags on and health-data consent, the
--      connector role logs a meal to its own user's food log, with the fields
--      the web's insert sets, and gets the rows back in payload order.
--   2. A user_id in the payload is ignored: the row is the token user's.
--   3. Each payload rule is refused with a message naming the entry, and a
--      bad entry anywhere in a batch writes nothing; a time without its
--      offset, or a bare date, is refused rather than read in the server's
--      zone.
--   3b. A repeated request_id returns the first call's entries and writes and
--      spends nothing.
--   4. The daily entry limit counts entries, refuses past 100, and spends
--      nothing when refused.
--   5. Either flag off, no health-data consent, or the session gone refuses
--      the write.
--   6. Neither `authenticated` nor `anon` can call the functions.
begin;
select plan(38);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpf.local', '', now(), now()),
  ('3e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpf.local', '', now(), now());

select tests.confirm_consent();

update user_profiles set health_data_consent_at = now()
 where id in ('3e000000-0000-4000-8000-0000000000a1', '3e000000-0000-4000-8000-0000000000b2');

insert into private.feature_flags (name, enabled) values ('mcp_food_log', true), ('mcp_food_write', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3e000000-0000-4000-8000-00000000005a', '3e000000-0000-4000-8000-0000000000a1', now(), now());

grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. A meal ──
select is(
  (select string_agg((r.entry ->> 'item_name') || '/' || coalesce(r.entry ->> 'meal_slot', '-') || '/' || coalesce(r.entry ->> 'calories', '-'), ',' order by r.n)
     from mcp_log_food($j${"request_id":"t018-request",
       "meal_slot": "lunch",
       "entries": [
         {"item_name": "  Rice  ", "calories": 205.25, "protein_g": 4.3, "carbs_g": 44.5, "fat_g": 0.4},
         {"item_name": "Apple", "meal_slot": "snack", "calories": 95}
       ]
     }$j$::jsonb || jsonb_build_object('started_at', to_char(now() - interval '2 hours', 'YYYY-MM-DD"T"HH24:MI:SSOF')))
       with ordinality as r(entry, repeated, n)),
  'Rice/lunch/205.3,Apple/snack/95.0',
  'log_food returns the entries in order, trimmed, slotted and rounded to one decimal');

reset role;
select is((select count(*)::int from food_log where user_id = '3e000000-0000-4000-8000-0000000000a1'), 2,
  'both entries are written to the token user''s food log');
select ok((select bool_and(not is_public and external_id like 'mcp:t%' and logged_by_connector and last_modified_at is not null)
             from food_log where user_id = '3e000000-0000-4000-8000-0000000000a1'),
  'entries are private, marked as the connector''s, carry their request''s external_id, and are stamped for sync');
select ok((select bool_and(started_at between now() - interval '2 hours 1 minute' and now() - interval '1 hour 59 minutes')
             from food_log where user_id = '3e000000-0000-4000-8000-0000000000a1'),
  'entries share the meal''s started_at');
select is((select protein_g from food_log where user_id = '3e000000-0000-4000-8000-0000000000a1' and item_name = 'Rice'),
  4.3::numeric, 'macros are stored');

-- No started_at: now.
set local role mcp_connector;
select lives_ok($$ select mcp_log_food('{"request_id":"t001-request","entries":[{"item_name":"Tea"}]}'::jsonb) $$,
  'a name-only entry with no time logs');
reset role;
select ok((select started_at between now() - interval '1 minute' and now() + interval '1 minute' and meal_slot is null
             from food_log where item_name = 'Tea'),
  'no started_at logs it now, with no meal slot');

-- ── 2. Another user's id is ignored ──
set local role mcp_connector;
select lives_ok(
  $$ select mcp_log_food('{"request_id":"t002-request","user_id":"3e000000-0000-4000-8000-0000000000b2","entries":[{"item_name":"Toast","user_id":"3e000000-0000-4000-8000-0000000000b2"}]}'::jsonb) $$,
  'a payload naming another user still logs');
reset role;
select is((select user_id from food_log where item_name = 'Toast'), '3e000000-0000-4000-8000-0000000000a1'::uuid,
  'the entry belongs to the token user, not the payload''s');
select is((select count(*)::int from food_log where user_id = '3e000000-0000-4000-8000-0000000000b2'), 0,
  'nothing is written for the other user');

-- ── 3. Payload rules ──
set local role mcp_connector;
select throws_ok($$ select mcp_log_food('{"request_id":"t003-request","entries":[]}'::jsonb) $$,
  'MCPV1', 'entries must list at least one food', 'no entries is refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t004-request","entries":[{"item_name":"  "}]}'::jsonb) $$,
  'MCPV1', 'entry 1: needs item_name', 'a blank name is refused');
select throws_ok($$ select mcp_log_food(jsonb_build_object('request_id', 't019-request', 'entries', jsonb_build_array(jsonb_build_object('item_name', repeat('x', 201))))) $$,
  'MCPV1', 'entry 1: item_name is longer than 200 characters', 'a name past 200 characters is refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t005-request","entries":[{"item_name":"A","calories":10001}]}'::jsonb) $$,
  'MCPV1', 'entry 1: calories must be from 0 to 10000', 'calories past 10000 are refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t006-request","entries":[{"item_name":"A","protein_g":-1}]}'::jsonb) $$,
  'MCPV1', 'entry 1: protein_g must be from 0 to 1000', 'a negative macro is refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t007-request","entries":[{"item_name":"A","fat_g":"10"}]}'::jsonb) $$,
  'MCPV1', 'entry 1: fat_g must be a number', 'a macro as text is refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t008-request","entries":[{"item_name":"A","meal_slot":"brunch"}]}'::jsonb) $$,
  'MCPV1', 'entry 1: meal_slot must be breakfast, lunch, dinner or snack', 'an unknown meal slot is refused');
select throws_ok($$ select mcp_log_food(jsonb_build_object('request_id', 't020-request', 'started_at', (now() + interval '25 hours')::text, 'entries', '[{"item_name":"A"}]'::jsonb)) $$,
  'MCPV1', 'started_at is more than a day ahead', 'a time more than a day ahead is refused');
select throws_ok($$ select mcp_log_food(jsonb_build_object('request_id', 't021-request', 'started_at', (now() - interval '31 days')::text, 'entries', '[{"item_name":"A"}]'::jsonb)) $$,
  'MCPV1', 'started_at is more than 30 days ago; log older meals in Threkir', 'a time more than 30 days back is refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t009-request","started_at":"yesterday lunchtime","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPV1', 'started_at must be a date and time, e.g. 2026-12-18T12:30:00Z', 'an unreadable time is refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t010-request","started_at":"2026-12-18T07:30:00","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPV1', 'started_at must be a date and time with its offset, e.g. 2026-12-18T12:30:00-05:00',
  'a time without an offset is refused, not read in the server''s zone');
select throws_ok($$ select mcp_log_food('{"request_id":"t011-request","started_at":"2026-12-18","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPV1', 'started_at must be a date and time with its offset, e.g. 2026-12-18T12:30:00-05:00',
  'a bare date is refused');
select throws_ok($$ select mcp_log_food('{"entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPV1', 'request_id is required: send a new UUID for this meal, and the same one only to retry this call',
  'a call without a request_id is refused, so a direct call cannot skip the retry safety');
select throws_ok($$ select mcp_log_food('{"request_id":"x","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPV1', 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID', 'a malformed request_id is refused');
select throws_ok(
  $$ select mcp_log_food(jsonb_build_object('request_id', 't022-request', 'entries', (select jsonb_agg(jsonb_build_object('item_name', 'F' || g)) from generate_series(1, 21) g))) $$,
  'MCPV1', 'at most 20 entries a call; log the rest in another call', 'more than 20 entries a call is refused');
select throws_ok($$ select mcp_log_food('{"request_id":"t012-request","entries":[{"item_name":"Good"},{"item_name":"Bad","carbs_g":5000}]}'::jsonb) $$,
  'MCPV1', 'entry 2: carbs_g must be from 0 to 1000', 'a bad second entry is refused');
reset role;
select is((select count(*)::int from food_log where item_name = 'Good'), 0,
  'a refused batch writes none of its entries');

-- ── 3b. Idempotent by request_id ──
create temporary table mcpf (k text, item_name text, repeated boolean, n bigint) on commit drop;
grant all on mcpf to mcp_connector;
set local role mcp_connector;
insert into mcpf
select 'first', r.entry ->> 'item_name', r.repeated, r.n
  from mcp_log_food('{"request_id":"7c1d-req-0001","entries":[{"item_name":"Soup"},{"item_name":"Bread"}]}'::jsonb)
  with ordinality as r(entry, repeated, n);
insert into mcpf
select 'again', r.entry ->> 'item_name', r.repeated, r.n
  from mcp_log_food('{"request_id":"7c1d-req-0001","entries":[{"item_name":"Soup"},{"item_name":"Bread"}]}'::jsonb)
  with ordinality as r(entry, repeated, n);
reset role;
select is((select string_agg(item_name, ',' order by n) from mcpf where k = 'again'), 'Soup,Bread',
  'a call repeating a request_id returns the first call''s entries, in order');
select ok((select bool_and(not repeated) from mcpf where k = 'first') and (select bool_and(repeated) from mcpf where k = 'again'),
  'the first call reports new entries, the repeat reports repeated');
select is((select string_agg(regexp_replace(external_id, ':[0-9a-f]{32}:', ':fp:'), ',' order by external_id) from food_log
            where user_id = '3e000000-0000-4000-8000-0000000000a1' and item_name in ('Soup', 'Bread')),
  'mcp:7c1d-req-0001:fp:1,mcp:7c1d-req-0001:fp:2',
  'the meal was written once, each entry under mcp:<request_id>:<fingerprint>:<n>');

-- ── 4. Daily entry limit ──
-- Six entries so far (Rice, Apple, Tea, Toast, Soup, Bread); refused calls
-- and the repeat spent nothing.
select is((select sum(count)::int from rate_limits
            where user_id = '3e000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day'), 6,
  'each entry spends one slot of the day, and a refused or repeated call spends none');
update rate_limits set count = 99
 where user_id = '3e000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day';
set local role mcp_connector;
select throws_like($$ select mcp_log_food('{"request_id":"t013-request","entries":[{"item_name":"A"},{"item_name":"B"}]}'::jsonb) $$,
  'Connected apps can log at most 100 food entries a day; nothing was logged.%',
  'a batch that would pass 100 entries in the day is refused whole');
reset role;
select is((select sum(count)::int from rate_limits
            where user_id = '3e000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day'), 99,
  'the refused batch spent nothing');

-- ── 5. Gates ──
update private.feature_flags set enabled = false where name = 'mcp_food_write';
set local role mcp_connector;
select throws_ok($$ select mcp_log_food('{"request_id":"t014-request","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPF1', 'Logging food from a connected app is not switched on.', 'refused with mcp_food_write off');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_food_write';
update private.feature_flags set enabled = false where name = 'mcp_food_log';
set local role mcp_connector;
select throws_ok($$ select mcp_log_food('{"request_id":"t015-request","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPF1', 'Logging food from a connected app is not switched on.', 'refused with mcp_food_log off, even with mcp_food_write on');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_food_log';
-- Withdrawal goes through its RPC in the app, which also erases the food
-- log; this case only needs the stamp gone, so the guard trigger is off for
-- the one update (as mcp_connector_role_test.sql does).
alter table public.user_profiles disable trigger user;
update user_profiles set health_data_consent_at = null where id = '3e000000-0000-4000-8000-0000000000a1';
alter table public.user_profiles enable trigger user;
set local role mcp_connector;
select throws_ok($$ select mcp_log_food('{"request_id":"t016-request","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPF1', 'Turn on health data consent in Threkir to log food from a connected app.', 'refused without health-data consent');
reset role;
alter table public.user_profiles disable trigger user;
update user_profiles set health_data_consent_at = now() where id = '3e000000-0000-4000-8000-0000000000a1';
alter table public.user_profiles enable trigger user;
delete from auth.sessions where id = '3e000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok($$ select mcp_log_food('{"request_id":"t017-request","entries":[{"item_name":"A"}]}'::jsonb) $$,
  'MCPF1', 'Access to Threkir was revoked or has expired; reconnect the connector.', 'refused once the session is gone');

-- ── 6. Not for first-party sessions ──
reset role;
select ok(not has_function_privilege('authenticated', 'public.mcp_log_food(jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.mcp_log_food(jsonb)', 'execute')
          and not has_function_privilege('mcp_connector', 'private.mcp_food_write_enabled()', 'execute'),
  'authenticated and anon cannot call the connector''s food write');

select * from finish();
rollback;
