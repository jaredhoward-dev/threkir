-- Pins 20280310140000 (issue #1672 K4, decisions § 3114): the Claude connector
-- is for adults, and the rule holds for a client calling the database with its
-- token as well as for the tools.
--
--   1. ok: 18 today, and a confirmed account with no birth date.
--   2. under_18: by the profile's date, or by the older settings mirror alone.
--   3. age_unconfirmed: no 16+ confirmation on record.
--   4. Anything but ok reads no row and spends, records and writes nothing.
--   5. Each caller learns only their own state; anon cannot ask.

begin;
select plan(18);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('3b000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpage.local', '', now(), now());
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('mcp_training_write', true)
  on conflict (name) do update set enabled = true;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3b000000-0000-4000-8000-00000000005a', '3b000000-0000-4000-8000-0000000000a1', now(), now());
insert into runs (id, user_id, started_at, distance_m, duration_s, source) values
  ('3b000000-0000-4000-8000-000000000001', '3b000000-0000-4000-8000-0000000000a1', now() - interval '1 day', 5000, 1500, 'app');
insert into user_settings (user_id, prefs) values ('3b000000-0000-4000-8000-0000000000a1', '{"week_start_day":"monday"}')
  on conflict (user_id) do update set prefs = excluded.prefs;

grant usage on schema extensions to mcp_connector;
set local "request.jwt.claims" = '{"sub":"3b000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3b000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Let in ──
set local role mcp_connector;
select is(connector_age_state(), 'ok', 'a confirmed account with no birth date may connect, as it may appear in people search');
select is((select count(*)::int from runs), 1, 'and its runs read');
reset role;
update user_profiles set date_of_birth = current_date - interval '18 years' where id = '3b000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select is(connector_age_state(), 'ok', 'a runner who is 18 today may connect');
select is((select count(*)::int from runs), 1, 'and their runs read');
select is((select count(*)::int from mcp_training_prefs()), 1, 'and their training preferences');

-- ── 2, 4. Under 18 ──
reset role;
update user_profiles set date_of_birth = current_date - interval '18 years' + interval '1 day' where id = '3b000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select is(connector_age_state(), 'under_18', 'a runner who is 18 tomorrow may not');
select is((select count(*)::int from runs), 0, 'and the token reads none of their runs');
select throws_ok($$ select * from mcp_spend_tool_call() $$, '42501', null, 'nor can it spend a tool call');
select throws_ok($$ select mcp_record_tool_call('list_recent_runs', '{}', 'ok') $$, '42501', null, 'nor record one');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500}') $$,
  'MCPF1', null, 'nor log a run by calling the function directly');
select is((select count(*)::int from mcp_training_prefs()), 0, 'nor read the training preferences');

reset role;
update user_profiles set date_of_birth = null where id = '3b000000-0000-4000-8000-0000000000a1';
insert into user_settings (user_id, prefs)
values ('3b000000-0000-4000-8000-0000000000a1', jsonb_build_object('date_of_birth', to_char(current_date - interval '16 years', 'YYYY-MM-DD')))
  on conflict (user_id) do update set prefs = excluded.prefs;
set local role mcp_connector;
select is(connector_age_state(), 'under_18', 'a birth date held only in the settings mirror counts');
reset role;
update user_settings set prefs = '{"date_of_birth":"not a date"}' where user_id = '3b000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select is(connector_age_state(), 'ok', 'a malformed one is no birth date, and fails nothing');

-- ── 3. Never confirmed ──
reset role;
delete from user_settings where user_id = '3b000000-0000-4000-8000-0000000000a1';
alter table public.user_profiles disable trigger user;
update user_profiles set age_confirmed_at = null where id = '3b000000-0000-4000-8000-0000000000a1';
alter table public.user_profiles enable trigger user;
set local role mcp_connector;
select is(connector_age_state(), 'age_unconfirmed', 'an account that never confirmed its age is told so');
select is((select count(*)::int from runs), 0, 'and reads nothing');

-- ── 5. Who may ask ──
reset role;
select is(
  array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r, 'public.connector_age_state()', 'execute')
         order by r),
  array['authenticated', 'mcp_connector', 'service_role'],
  'the consent page and the connector may ask, anon may not');
select is(
  array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r, 'private.connector_age_state(uuid)', 'execute')
         order by r),
  '{}'::text[],
  'nobody may ask about another runner');
select is(private.connector_age_state('3b000000-0000-4000-8000-0000000000ff'), 'age_unconfirmed',
  'an account with no profile row is not let in');

select * from finish();
rollback;
