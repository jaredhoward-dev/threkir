-- Pins migration 20280728200000 (issue #1684 P3.3; decisions § 3563): the
-- chat question's two functions. What a request is and what approving it does
-- are change_requests_test.sql's and change_requests_food_entry_test.sql's;
-- this pins that the chat reaches the same approval and nothing wider.
--
--   1. Switch off: nothing to show, and no answer is taken.
--   2. Switch on: the question row is the stored request's own.
--   3. Only the asking app's own waiting food request, for its own runner.
--   4. Yes applies it exactly as the app's screen does; no refuses it.
--   5. The app's screen still answers, and still refuses a connector token.
begin;
select plan(24);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('8c000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@chatquestion.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '8c000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@chatquestion.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'recently_deleted', 'mcp_food_log', 'mcp_food_write']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('8c000000-0000-4000-8000-00000000005a', '8c000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '8c000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '8c000000-0000-4000-8000-0000000000a1', '8c000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '8c000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '8c000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('8c000000-0000-4000-8000-00000000' || p)::uuid $$;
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
create function pg_temp.other_app(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'mcp_connector',
    'session_id', pg_temp.id('005a'), 'client_id', pg_temp.id('00e2'))::text, true);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.edit(p_entry text, p_change jsonb) returns text language sql as $$
  select format('mcp_request_food_entry_edit(%L)', jsonb_build_object(
    'request_id', 'pgtap-chat-' || nextval('pg_temp.n'), 'entry_id', pg_temp.id(p_entry)) || p_change);
$$;
create function pg_temp.question(p jsonb) returns text language sql as $$
  select format('mcp_change_question(%L)', p ->> 'change_id');
$$;
create function pg_temp.answer(p jsonb, p_yes boolean) returns text language sql as $$
  select format('mcp_answer_change_request(%L, %L)', p ->> 'change_id', p_yes);
$$;
create function pg_temp.status(p jsonb) returns text language sql as $$
  select c.status from public.change_requests c where c.id = (p ->> 'change_id')::uuid;
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '8c000000-0000-4000-8000-0000000000e2', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Other',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), pg_temp.id('00a1'), pg_temp.id('00e2'), 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
values (pg_temp.id('00a1'), pg_temp.id('00e2'), 3, now() - interval '1 day');
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
values (pg_temp.id('00a1'), pg_temp.id('00e2'), 'edit', now() - interval '1 day');

insert into food_log (id, user_id, item_name, meal_slot, started_at, calories, protein_g, carbs_g, fat_g, logged_by_connector) values
  (pg_temp.id('0f01'), pg_temp.id('00a1'), 'Porridge', 'breakfast', now() - interval '1 hour', 300, 10, 50, 6, false),
  (pg_temp.id('0f02'), pg_temp.id('00a1'), 'Banana', 'snack', now() - interval '30 minutes', 100, null, null, null, false);
insert into t select 'ask', pg_temp.app(pg_temp.edit('0f01', '{"calories": 420}'));

-- ── 1. Switch off ──
delete from private.feature_flags where name = 'mcp_chat_question';
select is(pg_temp.app(pg_temp.question((select v from t where k = 'ask'))), null::jsonb, 'off: there is nothing to show');
select alike(pg_temp.app_error(pg_temp.answer((select v from t where k = 'ask'), true)), 'MCPF1 Answering a request in the chat is not switched on.%',
  'off: no answer is taken');
select is(pg_temp.status((select v from t where k = 'ask')), 'waiting', 'and the request still waits');
select is((select calories from food_log where id = pg_temp.id('0f01')), 300::numeric, 'with the entry as it was');
select ok(not (mcp_tool_flags() ? 'chat_question'), 'the switch gates no tool, so the flag list does not carry it');

-- ── 2. Switch on ──
insert into private.feature_flags (name, enabled) values ('mcp_chat_question', true)
  on conflict (name) do update set enabled = true, testers = false;
select is(pg_temp.app(pg_temp.question((select v from t where k = 'ask'))) - 'item_date',
  jsonb_build_object('item_kind', 'food', 'action', 'edit', 'item_name', 'Porridge',
    'before', '{"calories": 300}'::jsonb, 'after', '{"calories": 420}'::jsonb),
  'on: the question row is the stored request''s own name, before and after');

-- ── 3. Only the asking app's own waiting food request ──
select is(pg_temp.other_app(pg_temp.question((select v from t where k = 'ask'))), null::jsonb, 'another app is shown nothing');
select is(pg_temp.other_app(pg_temp.answer((select v from t where k = 'ask'), true)) ->> 'result', 'not_found', 'and cannot answer it');
select is(pg_temp.app(format('mcp_answer_change_request(%L, true)', gen_random_uuid())) ->> 'result', 'not_found', 'an unknown id answers nothing');
select is(pg_temp.status((select v from t where k = 'ask')), 'waiting', 'the request still waits');
select throws_ok($$ select public.mcp_answer_change_request(gen_random_uuid(), true) $$, 'MCPF1', null, 'no connector session, no answer');
select ok(not has_function_privilege('authenticated', 'public.mcp_answer_change_request(uuid, boolean)', 'execute')
  and not has_function_privilege('anon', 'public.mcp_change_question(uuid)', 'execute')
  and not has_function_privilege('mcp_connector', 'private.answer_change_request_as(uuid, uuid, boolean)', 'execute'),
  'neither function is the app''s or the public''s, and the shared body is nobody''s to call');

-- ── 4. Yes and no ──
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'ask'), true)) ->> 'result', 'applied', 'yes applies it');
select is((select calories from food_log where id = pg_temp.id('0f01')), 420::numeric, 'the entry holds the new value');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'ask'), true)) ->> 'result', 'not_found', 'a second yes finds nothing waiting');
select is(pg_temp.app(pg_temp.question((select v from t where k = 'ask'))), null::jsonb, 'an answered request has no question');
insert into t select 'ask2', pg_temp.app(pg_temp.edit('0f02', '{"calories": 90}'));
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'ask2'), false)) ->> 'result', 'refused', 'no refuses it');
select is((select calories from food_log where id = pg_temp.id('0f02')), 100::numeric, 'and the entry is as it was');

-- ── 5. The app's screen ──
insert into t select 'ask3', pg_temp.app(pg_temp.edit('0f02', '{"calories": 95}'));
select is(pg_temp.runner(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'ask3'))) #>> '{}', 'applied',
  'the runner''s own screen answers as before');

-- ── 6. The food switches still stop it ──
insert into t select 'ask4', pg_temp.app(pg_temp.edit('0f02', '{"calories": 96}'));
update private.feature_flags set enabled = false where name = 'mcp_food_write';
select alike(pg_temp.app_error(pg_temp.answer((select v from t where k = 'ask4'), true)), 'MCPF1 Changing food from a connected app is not switched on.%',
  'food writes off: no answer is taken in the chat');
select alike(pg_temp.app_error(pg_temp.question((select v from t where k = 'ask4'))), 'MCPF1 Changing food from a connected app is not switched on.%',
  'and no question is shown');
select is(pg_temp.status((select v from t where k = 'ask4')), 'waiting', 'the request still waits for the runner''s own screen');

-- ── 7. Health-data consent withdrawn ──
update private.feature_flags set enabled = true where name = 'mcp_food_write';
update user_profiles set health_data_consent_at = null where id = pg_temp.id('00a1');
select is(pg_temp.app(pg_temp.question((select v from t where k = 'ask4'))), null::jsonb, 'without health-data consent no question is shown');
select alike(pg_temp.app_error(pg_temp.answer((select v from t where k = 'ask4'), true)), 'MCPF1 Turn on health data consent%',
  'and no answer is taken in the chat');

select * from finish();
rollback;
