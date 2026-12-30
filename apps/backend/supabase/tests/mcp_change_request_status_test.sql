-- Pins migrations 20280729300000 and 20280729300100 (issue #1684; decisions
-- § 3567): reading how a request stands by its id, and the runner's time zone
-- on the chat question's row.
--
--   1. Switch off: no status is read.
--   2. Switch on: one word, the request tools' own, and nothing else.
--   3. Only the asking app's own request, for its own runner.
--   4. The word follows the request: applied, refused, expired, gone.
--   5. Reading it writes nothing and files nothing.
--   6. The question's row carries the runner's own time zone.
begin;
select plan(22);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('8d000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@requeststatus.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '8d000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "America/New_York"}' from auth.users where email like '%@requeststatus.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'recently_deleted', 'mcp_food_log', 'mcp_food_write']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('8d000000-0000-4000-8000-00000000005a', '8d000000-0000-4000-8000-0000000000a1', now(), now()),
  ('8d000000-0000-4000-8000-00000000005b', '8d000000-0000-4000-8000-0000000000b2', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '8d000000-0000-4000-8000-0000000000' || k, 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper ' || k,
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*
  from unnest(array['e1', 'e2']) k;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
select gen_random_uuid(), u.id, c.id, 'openid', now() - interval '1 day'
  from auth.users u, auth.oauth_clients c
 where u.id::text like '8d000000-%' and c.id::text like '8d000000-%';
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 5, granted_at from auth.oauth_consents where user_id::text like '8d000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '8d000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('8d000000-0000-4000-8000-00000000' || p)::uuid $$;
-- Runs p_sql as the connector for one runner ('a1' or 'b2') and one app.
create function pg_temp.app_as(p_runner text, p_app text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00' || p_runner), 'role', 'mcp_connector',
    'session_id', pg_temp.id(case p_runner when 'a1' then '005a' else '005b' end), 'client_id', pg_temp.id('00' || p_app))::text, true);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.app(p_sql text) returns jsonb language sql as $$ select pg_temp.app_as('a1', 'e1', p_sql) $$;
create function pg_temp.app_error(p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.app(p_sql);
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;
create sequence pg_temp.n;
create function pg_temp.edit(p_entry text, p_change jsonb) returns text language sql as $$
  select format('mcp_request_food_entry_edit(%L)', jsonb_build_object(
    'request_id', 'pgtap-status-' || nextval('pg_temp.n'), 'entry_id', pg_temp.id(p_entry)) || p_change);
$$;
create function pg_temp.read(p jsonb) returns text language sql as $$
  select format('mcp_change_request_status(%L)', p ->> 'change_id');
$$;
create function pg_temp.answer(p jsonb, p_yes boolean) returns text language sql as $$
  select format('mcp_answer_change_request(%L, %L)', p ->> 'change_id', p_yes);
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

insert into food_log (id, user_id, item_name, meal_slot, started_at, calories, protein_g, carbs_g, fat_g, logged_by_connector) values
  (pg_temp.id('0f01'), pg_temp.id('00a1'), 'Porridge', 'breakfast', now() - interval '1 hour', 300, 10, 50, 6, false),
  (pg_temp.id('0f02'), pg_temp.id('00a1'), 'Banana', 'snack', now() - interval '30 minutes', 100, null, null, null, false),
  (pg_temp.id('0f03'), pg_temp.id('00a1'), 'Toast', 'breakfast', now() - interval '20 minutes', 150, null, null, null, false);
insert into t select 'ask', pg_temp.app(pg_temp.edit('0f01', '{"calories": 420}'));

-- ── 1. Switch off ──
delete from private.feature_flags where name = 'mcp_chat_question';
select alike(pg_temp.app_error(pg_temp.read((select v from t where k = 'ask'))), 'MCPF1 Answering a request in the chat is not switched on.%',
  'off: no status is read');

-- ── 2. Switch on ──
insert into private.feature_flags (name, enabled) values ('mcp_chat_question', true)
  on conflict (name) do update set enabled = true, testers = false;
select is(pg_temp.app(pg_temp.read((select v from t where k = 'ask'))), '{"status": "waiting"}'::jsonb,
  'on: the status is one word and nothing else');

-- ── 3. Only the asking app's own request, for its own runner ──
select is(pg_temp.app_as('a1', 'e2', pg_temp.read((select v from t where k = 'ask'))), null::jsonb, 'another app of the same runner is told nothing');
select is(pg_temp.app_as('b2', 'e1', pg_temp.read((select v from t where k = 'ask'))), null::jsonb, 'the same app for another runner is told nothing');
select is(pg_temp.app_as('b2', 'e2', pg_temp.read((select v from t where k = 'ask'))), null::jsonb, 'another runner''s other app is told nothing');
select is(pg_temp.app(format('mcp_change_request_status(%L)', gen_random_uuid())), null::jsonb, 'an unknown id answers nothing');
select is(pg_temp.app('mcp_change_request_status(null)'), null::jsonb, 'and so does no id');
select throws_ok($$ select public.mcp_change_request_status(gen_random_uuid()) $$, 'MCPF1', null, 'no connector session, no status');
select ok(has_function_privilege('mcp_connector', 'public.mcp_change_request_status(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.mcp_change_request_status(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.mcp_change_request_status(uuid)', 'execute'),
  'the connector may call it; the app and the public may not');
select ok((select p.provolatile = 's' and p.prosecdef and 'search_path=""' = any (p.proconfig) from pg_proc p
            where p.oid = 'public.mcp_change_request_status(uuid)'::regprocedure),
  'it is stable, SECURITY DEFINER and has its search_path pinned');

-- ── 4. The word follows the request ──
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'ask'), true)) ->> 'result', 'applied', 'a yes in the chat applies it');
select is(pg_temp.app(pg_temp.read((select v from t where k = 'ask'))), '{"status": "applied"}'::jsonb, 'and the status says applied');
insert into t select 'ask2', pg_temp.app(pg_temp.edit('0f02', '{"calories": 90}'));
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'ask2'), false)) ->> 'result', 'refused', 'a no refuses it');
select is(pg_temp.app(pg_temp.read((select v from t where k = 'ask2'))), '{"status": "refused"}'::jsonb, 'and the status says refused');
insert into t select 'old', pg_temp.app(pg_temp.edit('0f03', '{"calories": 160}'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
select is(pg_temp.app(pg_temp.read((select v from t where k = 'old'))), '{"status": "expired"}'::jsonb,
  'a request left a day says expired, as the request tool says it');
select is((select status from change_requests where id = (select (v ->> 'change_id')::uuid from t where k = 'old')), 'waiting',
  'and reading it closed nothing');

-- ── 5. Reading writes nothing and files nothing ──
insert into t select 'ask3', pg_temp.app(pg_temp.edit('0f02', '{"calories": 95}'));
create temporary table before_read on commit drop as select c.* from change_requests c where c.user_id = pg_temp.id('00a1');
select is(pg_temp.app(pg_temp.read((select v from t where k = 'ask3'))), '{"status": "waiting"}'::jsonb, 'a waiting request says waiting');
delete from change_requests where id = (select (v ->> 'change_id')::uuid from t where k = 'ask3');
select is(pg_temp.app(pg_temp.read((select v from t where k = 'ask3'))), null::jsonb, 'a request that is gone answers nothing');
select is((select count(*)::int from change_requests c where c.user_id = pg_temp.id('00a1')),
  (select count(*)::int - 1 from before_read), 'and it was not filed again');
select is((select count(*)::int from change_requests c join before_read b using (id) where to_jsonb(c) is distinct from to_jsonb(b)), 0,
  'no request was changed by a read');

-- ── 6. The question's row carries the runner's time zone ──
insert into t select 'ask4', pg_temp.app(pg_temp.edit('0f02', '{"calories": 96}'));
select is(pg_temp.app(format('mcp_change_question(%L)', (select v ->> 'change_id' from t where k = 'ask4'))) - 'item_date',
  jsonb_build_object('item_kind', 'food', 'action', 'edit', 'item_name', 'Banana',
    'before', '{"calories": 100}'::jsonb, 'after', '{"calories": 96}'::jsonb, 'time_zone', 'America/New_York', 'item_name_held_back', false),
  'the question row is as it was, plus the runner''s own zone');
update user_settings set prefs = prefs - 'time_zone' where user_id = pg_temp.id('00a1');
select is(pg_temp.app(format('mcp_change_question(%L)', (select v ->> 'change_id' from t where k = 'ask4'))) -> 'time_zone', 'null'::jsonb,
  'a runner with no zone set has none on the row');

select * from finish();
rollback;
