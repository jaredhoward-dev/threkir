-- Pins migration 20280729200000 (issue #1684 P3.3; decisions § 3566): a
-- request keeps where the runner answered it, and Waiting for you is given it.
-- What approving does is change_requests_food_entry_test.sql's, and who may
-- answer in the chat mcp_chat_question_test.sql's.
--
--   1. Waiting: nothing is recorded yet.
--   2. Yes in the chat: 'chat', and the runner's list says so.
--   3. Yes on Threkir's own screen: 'app'.
--   4. No, in either place, is recorded too.
--   5. An answer that finds nothing to answer records nothing.
--   6. The column takes those two values and no other.
begin;
select plan(15);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('8d000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a1@answeredin.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '8d000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@answeredin.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'recently_deleted', 'mcp_food_log', 'mcp_food_write', 'mcp_chat_question']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('8d000000-0000-4000-8000-00000000005a', '8d000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '8d000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '8d000000-0000-4000-8000-0000000000a1', '8d000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 5, granted_at from auth.oauth_consents where user_id::text like '8d000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '8d000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('8d000000-0000-4000-8000-00000000' || p)::uuid $$;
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
create sequence pg_temp.n;
create function pg_temp.edit(p_entry text, p_change jsonb) returns text language sql as $$
  select format('mcp_request_food_entry_edit(%L)', jsonb_build_object(
    'request_id', 'pgtap-answered-in-' || nextval('pg_temp.n'), 'entry_id', pg_temp.id(p_entry)) || p_change);
$$;
create function pg_temp.chat(p jsonb, p_yes boolean) returns text language sql as $$
  select pg_temp.app(format('mcp_answer_change_request(%L, %L)', p ->> 'change_id', p_yes)) ->> 'result';
$$;
create function pg_temp.screen(p jsonb, p_yes boolean) returns text language sql as $$
  select pg_temp.runner(format('answer_change_request(%L, %L)', p ->> 'change_id', p_yes)) #>> '{}';
$$;
create function pg_temp.answered_in(p jsonb) returns text language sql as $$
  select c.answered_in from public.change_requests c where c.id = (p ->> 'change_id')::uuid;
$$;
-- What the runner's list says of one request: null when it is not listed.
create function pg_temp.listed(p jsonb) returns jsonb language sql as $$
  select pg_temp.runner(format(
    '(select jsonb_build_object(''status'', l.status, ''answered_in'', l.answered_in) from list_change_requests() l where l.id = %L)',
    p ->> 'change_id'));
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

insert into food_log (id, user_id, item_name, meal_slot, started_at, calories, protein_g, carbs_g, fat_g, logged_by_connector) values
  (pg_temp.id('0f01'), pg_temp.id('00a1'), 'Porridge', 'breakfast', now() - interval '1 hour', 300, 10, 50, 6, false),
  (pg_temp.id('0f02'), pg_temp.id('00a1'), 'Banana', 'snack', now() - interval '30 minutes', 100, null, null, null, false),
  (pg_temp.id('0f03'), pg_temp.id('00a1'), 'Toast', 'breakfast', now() - interval '50 minutes', 200, null, null, null, false),
  (pg_temp.id('0f04'), pg_temp.id('00a1'), 'Soup', 'lunch', now() - interval '20 minutes', 250, null, null, null, false);

-- ── 1. Waiting ──
insert into t select 'chat_yes', pg_temp.app(pg_temp.edit('0f01', '{"calories": 420}'));
select is(pg_temp.answered_in((select v from t where k = 'chat_yes')), null::text, 'a waiting request has no answer place');
select is(pg_temp.listed((select v from t where k = 'chat_yes')), '{"status": "waiting", "answered_in": null}'::jsonb,
  'and the runner''s list gives none');

-- ── 2. Yes in the chat ──
select is(pg_temp.chat((select v from t where k = 'chat_yes'), true), 'applied', 'yes in the chat applies it');
select is(pg_temp.answered_in((select v from t where k = 'chat_yes')), 'chat', 'and the request says it was answered in the chat');
select is(pg_temp.listed((select v from t where k = 'chat_yes')), '{"status": "applied", "answered_in": "chat"}'::jsonb,
  'which Waiting for you is given with the applied change');

-- ── 3. Yes on Threkir's own screen ──
insert into t select 'screen_yes', pg_temp.app(pg_temp.edit('0f02', '{"calories": 90}'));
select is(pg_temp.screen((select v from t where k = 'screen_yes'), true), 'applied', 'yes on the runner''s own screen applies it');
select is(pg_temp.answered_in((select v from t where k = 'screen_yes')), 'app', 'and the request says it was answered in the app');
select is(pg_temp.listed((select v from t where k = 'screen_yes')), '{"status": "applied", "answered_in": "app"}'::jsonb,
  'which the list gives too');

-- ── 4. No ──
insert into t select 'chat_no', pg_temp.app(pg_temp.edit('0f03', '{"calories": 210}'));
select is(pg_temp.chat((select v from t where k = 'chat_no'), false), 'refused', 'no in the chat refuses it');
select is(pg_temp.answered_in((select v from t where k = 'chat_no')), 'chat', 'and is recorded as the chat''s');
insert into t select 'screen_no', pg_temp.app(pg_temp.edit('0f04', '{"calories": 260}'));
select is(pg_temp.screen((select v from t where k = 'screen_no'), false), 'refused', 'no on the runner''s own screen refuses it');
select is(pg_temp.answered_in((select v from t where k = 'screen_no')), 'app', 'and is recorded as the app''s');

-- ── 5. Nothing to answer ──
select is(pg_temp.screen((select v from t where k = 'chat_yes'), true), 'not_found', 'a request answered already is not answered again');
select is(pg_temp.answered_in((select v from t where k = 'chat_yes')), 'chat', 'and keeps where it was first answered');

-- ── 6. The two values ──
select throws_ok(
  format($$ update public.change_requests set answered_in = 'email' where id = %L $$, (select v ->> 'change_id' from t where k = 'chat_yes')),
  '23514', null, 'the column takes ''app'' and ''chat'' and no other value');

select * from finish();
rollback;
