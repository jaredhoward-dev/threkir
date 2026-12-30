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
--   6. A second runner's token, through the same app or another, reaches
--      nothing of the first runner's.
--   7. A yes to an entry changed since the app asked closes the request as
--      stale and leaves the entry.
--   8. A request a day old is answered by neither a yes nor a no.
--   9. A request answered on the app's screen is not answered again in the
--      chat, nor the other way round.
--  10. The food switches still stop it.
--  11. Withdrawing health-data consent stops it.
--  12. The other kinds (migration 20280730100000, decisions § 3575): a new
--      run title the app may not read is never approved unseen, so there is
--      no question and no chat answer until the runner lets the app read run
--      titles and notes; a workout's title and current notes that mention
--      heart rate are held back while the new notes are shown; a delete
--      carries no values; a setting the app can no longer read has no
--      question and takes no answer in the chat.
--  13. Shown whole and identified, or not asked: a gym routine, a saved meal,
--      a recipe, a day's water and a follow-along session are asked about
--      when every changed value can be shown; replaced sets, exercises or
--      foods are not; nor is the delete of an item whose name is held back
--      and that has no date; nor a run from a hidden source; nor a delete
--      once Recently deleted is off, where a late yes is told `delete_off`.
begin;
select plan(87);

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
select user_id, client_id, 5, granted_at from auth.oauth_consents where user_id::text like '8c000000-%';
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
create function pg_temp.second(p_client text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00b2'), 'role', 'mcp_connector',
    'session_id', pg_temp.id('005b'), 'client_id', pg_temp.id(p_client))::text, true);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.entry(p text) returns jsonb language sql as $$
  select to_jsonb(f) from public.food_log f where f.id = pg_temp.id(p);
$$;
create function pg_temp.request(p jsonb) returns jsonb language sql as $$
  select to_jsonb(c) from public.change_requests c where c.id = (p ->> 'change_id')::uuid;
$$;
-- Every request, entry and trashed item of both runners, whole rows.
create function pg_temp.everything() returns jsonb language sql as $$
  select jsonb_build_object(
    'requests', (select jsonb_agg(to_jsonb(c) order by c.id) from public.change_requests c where c.user_id::text like '8c000000-%'),
    'food', (select jsonb_agg(to_jsonb(f) order by f.id) from public.food_log f where f.user_id::text like '8c000000-%'),
    'trash', (select jsonb_agg(to_jsonb(d) order by d.item_id) from public.deleted_items d where d.user_id::text like '8c000000-%'));
$$;

insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '8c000000-0000-4000-8000-0000000000e2', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Other',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), pg_temp.id('00a1'), pg_temp.id('00e2'), 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
values (pg_temp.id('00a1'), pg_temp.id('00e2'), 5, now() - interval '1 day');
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
values (pg_temp.id('00a1'), pg_temp.id('00e2'), 'edit', now() - interval '1 day');
insert into auth.sessions (id, user_id, created_at, updated_at)
values (pg_temp.id('005b'), pg_temp.id('00b2'), now(), now());
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
select gen_random_uuid(), pg_temp.id('00b2'), pg_temp.id(c), 'openid', now() - interval '1 day' from unnest(array['00e1', '00e2']) c;
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select pg_temp.id('00b2'), pg_temp.id(c), 5, now() - interval '1 day' from unnest(array['00e1', '00e2']) c;
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select pg_temp.id('00b2'), pg_temp.id(c), 'edit', now() - interval '1 day' from unnest(array['00e1', '00e2']) c;

insert into food_log (id, user_id, item_name, meal_slot, started_at, calories, protein_g, carbs_g, fat_g, logged_by_connector) values
  (pg_temp.id('0f01'), pg_temp.id('00a1'), 'Porridge', 'breakfast', now() - interval '1 hour', 300, 10, 50, 6, false),
  (pg_temp.id('0f02'), pg_temp.id('00a1'), 'Banana', 'snack', now() - interval '30 minutes', 100, null, null, null, false),
  (pg_temp.id('0f03'), pg_temp.id('00a1'), 'Rice', 'lunch', now() - interval '2 hours', 200, null, null, null, false),
  (pg_temp.id('0f04'), pg_temp.id('00a1'), 'Soup', 'dinner', now() - interval '3 hours', 250, null, null, null, false),
  (pg_temp.id('0f05'), pg_temp.id('00a1'), 'Toast', 'breakfast', now() - interval '4 hours', 150, null, null, null, false),
  (pg_temp.id('0f06'), pg_temp.id('00a1'), 'Apple', 'snack', now() - interval '5 hours', 80, null, null, null, false),
  (pg_temp.id('0f07'), pg_temp.id('00a1'), 'Yogurt', 'snack', now() - interval '6 hours', 120, null, null, null, false),
  (pg_temp.id('0fb1'), pg_temp.id('00b2'), 'Their toast', 'breakfast', now() - interval '1 hour', 200, null, null, null, false);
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
  jsonb_build_object('item_kind', 'food', 'action', 'edit', 'item_name', 'Porridge', 'item_name_held_back', false,
    'before', '{"calories": 300}'::jsonb, 'after', '{"calories": 420}'::jsonb, 'time_zone', 'UTC'),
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

-- ── 6. A second runner's token ──
insert into t select 'mine', pg_temp.app(pg_temp.edit('0f03', '{"calories": 210}'));
insert into t select 'theirs', pg_temp.second('00e1', pg_temp.edit('0fb1', '{"calories": 210}'));
select is(pg_temp.second('00e1', pg_temp.question((select v from t where k = 'theirs'))) ->> 'item_name', 'Their toast',
  'a second runner''s connection is shown the question for its own request');
insert into t select 'world', pg_temp.everything();
select is(jsonb_build_array(
    pg_temp.second('00e1', pg_temp.question((select v from t where k = 'mine'))),
    pg_temp.second('00e2', pg_temp.question((select v from t where k = 'mine')))),
  '[null, null]'::jsonb, 'and nothing for the first runner''s request, through the app that asked or through another');
select is(jsonb_build_array(
    pg_temp.second('00e1', pg_temp.answer((select v from t where k = 'mine'), true)),
    pg_temp.second('00e1', pg_temp.answer((select v from t where k = 'mine'), false)),
    pg_temp.second('00e2', pg_temp.answer((select v from t where k = 'mine'), true)),
    pg_temp.second('00e2', pg_temp.answer((select v from t where k = 'mine'), false))),
  '[{"result": "not_found"}, {"result": "not_found"}, {"result": "not_found"}, {"result": "not_found"}]'::jsonb,
  'its yes and its no are told only that nothing was found, with no name and no value');
select is(pg_temp.everything(), (select v from t where k = 'world'), 'every request and entry of both runners is exactly as it was');
select is(pg_temp.status((select v from t where k = 'mine')), 'waiting', 'the first runner''s request still waits');
select is(pg_temp.app(pg_temp.question((select v from t where k = 'mine'))) ->> 'item_name', 'Rice', 'with its question still there for the app that asked');

-- ── 7. The entry changed after the app asked ──
insert into t select 'late', pg_temp.app(pg_temp.edit('0f04', '{"calories": 260}'));
update food_log set fat_g = 9, last_modified_at = now() + interval '1 second' where id = pg_temp.id('0f04');
insert into t select 'late-entry', pg_temp.entry('0f04');
insert into t select 'late-request', pg_temp.request((select v from t where k = 'late'));
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'late'), true)), '{"result": "stale"}'::jsonb,
  'a yes in the chat to an entry changed since the app asked is told it is stale');
select is(pg_temp.entry('0f04'), (select v from t where k = 'late-entry'), 'the entry is exactly as the runner left it');
select is(pg_temp.request((select v from t where k = 'late')) - 'answered_at',
  (select v - 'answered_at' from t where k = 'late-request')
    || jsonb_build_object('status', 'stale', 'item_name', null, 'item_date', null, 'before', '{}'::jsonb, 'after', null, 'answered_in', 'chat'),
  'and the request is closed as stale, keeping no name and no value');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'late'), true)), '{"result": "not_found"}'::jsonb,
  'and a yes after that finds nothing waiting');

-- ── 8. Unanswered for a day ──
insert into t select 'old-call', to_jsonb(pg_temp.edit('0f05', '{"calories": 160}'));
insert into t select 'old', pg_temp.app((select v #>> '{}' from t where k = 'old-call'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
insert into t select 'old-world', pg_temp.everything();
select is(pg_temp.app(pg_temp.question((select v from t where k = 'old'))), null::jsonb, 'a request a day old has no question');
select is(jsonb_build_array(
    pg_temp.app(pg_temp.answer((select v from t where k = 'old'), true)),
    pg_temp.app(pg_temp.answer((select v from t where k = 'old'), false))),
  '[{"result": "expired"}, {"result": "expired"}]'::jsonb, 'a yes and then a no in the chat both come too late');
select is(pg_temp.everything(), (select v from t where k = 'old-world'), 'neither changes the entry or the request');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'old-call')) r),
  (select row(v ->> 'change_id', 'expired', 'true')::text from t where k = 'old'), 'and the app sending it again is told it expired');

-- ── 9. Answered already ──
insert into t select 'app-yes', pg_temp.app(pg_temp.edit('0f06', '{"calories": 85}'));
insert into t select 'app-no', pg_temp.app(pg_temp.edit('0f07', '{"calories": 125}'));
select is(jsonb_build_array(
    pg_temp.runner(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'app-yes'))),
    pg_temp.runner(format('answer_change_request(%L, false)', (select v ->> 'change_id' from t where k = 'app-no')))),
  '["applied", "refused"]'::jsonb, 'the runner says yes to one request and no to another on their own screen');
insert into t select 'app-world', pg_temp.everything();
select is(jsonb_build_array(
    pg_temp.app(pg_temp.answer((select v from t where k = 'app-yes'), false)),
    pg_temp.app(pg_temp.answer((select v from t where k = 'app-yes'), true)),
    pg_temp.app(pg_temp.answer((select v from t where k = 'app-no'), true)),
    pg_temp.app(pg_temp.answer((select v from t where k = 'app-no'), false))),
  '[{"result": "not_found"}, {"result": "not_found"}, {"result": "not_found"}, {"result": "not_found"}]'::jsonb,
  'an answer in the chat afterwards, either way, finds nothing waiting');
select is(pg_temp.everything(), (select v from t where k = 'app-world'), 'so the yes is not taken back and the no is not overturned');
insert into t select 'chat-yes', pg_temp.app(pg_temp.edit('0f06', '{"calories": 90}'));
insert into t select 'chat-no', pg_temp.app(pg_temp.edit('0f07', '{"calories": 130}'));
select is(jsonb_build_array(
    pg_temp.app(pg_temp.answer((select v from t where k = 'chat-yes'), true)),
    pg_temp.app(pg_temp.answer((select v from t where k = 'chat-no'), false))),
  '[{"result": "applied"}, {"result": "refused"}]'::jsonb, 'the runner says yes to one request and no to another in the chat');
insert into t select 'chat-world', pg_temp.everything();
select is(jsonb_build_array(
    pg_temp.runner(format('answer_change_request(%L, false)', (select v ->> 'change_id' from t where k = 'chat-yes'))),
    pg_temp.runner(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'chat-yes'))),
    pg_temp.runner(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'chat-no'))),
    pg_temp.runner(format('answer_change_request(%L, false)', (select v ->> 'change_id' from t where k = 'chat-no')))),
  '["not_found", "not_found", "not_found", "not_found"]'::jsonb, 'an answer on their own screen afterwards, either way, finds nothing waiting');
select is(pg_temp.everything(), (select v from t where k = 'chat-world'), 'and changes nothing');

-- ── 10. The food switches still stop it ──
insert into t select 'ask4', pg_temp.app(pg_temp.edit('0f02', '{"calories": 96}'));
update private.feature_flags set enabled = false where name = 'mcp_food_write';
select alike(pg_temp.app_error(pg_temp.answer((select v from t where k = 'ask4'), true)), 'MCPF1 Changing food from a connected app is not switched on.%',
  'food writes off: no answer is taken in the chat');
select alike(pg_temp.app_error(pg_temp.question((select v from t where k = 'ask4'))), 'MCPF1 Changing food from a connected app is not switched on.%',
  'and no question is shown');
select is(pg_temp.status((select v from t where k = 'ask4')), 'waiting', 'the request still waits for the runner''s own screen');

-- ── 11. Health-data consent withdrawn ──
update private.feature_flags set enabled = true where name = 'mcp_food_write';
update user_profiles set health_data_consent_at = null where id = pg_temp.id('00a1');
select is(pg_temp.app(pg_temp.question((select v from t where k = 'ask4'))), null::jsonb, 'without health-data consent no question is shown');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'ask4'), true)), '{"result": "not_found"}'::jsonb,
  'the request went when consent was withdrawn, so a yes in the chat finds nothing');

-- ── 12. The other kinds ──
update user_profiles set health_data_consent_at = now() where id = pg_temp.id('00a1');
delete from change_requests where user_id = pg_temp.id('00a1');
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_settings', 'mcp_run_notes']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  (pg_temp.id('0a01'), pg_temp.id('00a1'), now() - interval '3 days', 8000, 2700, 'app',
   '{"title": "Sore knee tempo", "notes": "Took ibuprofen before"}'),
  (pg_temp.id('0a02'), pg_temp.id('00a1'), now() - interval '6 days', 5000, 1800, 'app', '{"title": "Long run"}');
insert into gym_workouts (id, user_id, title, notes, started_at, duration_s, last_modified_at, metadata) values
  (pg_temp.id('0b01'), pg_temp.id('00a1'), 'Heart rate zone 2 lifts', 'Heart rate stayed low', now() - interval '2 days', 3600, now() - interval '1 hour', '{}');

insert into t select 'run', pg_temp.app(format('mcp_request_run_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-run-1', 'run_id', pg_temp.id('0a01'), 'title', 'Tempo')));
select is(pg_temp.app(pg_temp.question((select v from t where k = 'run'))), null::jsonb,
  'a run: the app may not read run titles, so a new title is not put to the runner unseen and there is no question');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'run'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer to the unseen title is taken in the chat');
select is(pg_temp.status((select v from t where k = 'run')), 'waiting', 'the request waits for the runner''s own screen');
insert into t select 'kind', pg_temp.app(format('mcp_request_run_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-run-2', 'run_id', pg_temp.id('0a02'), 'activity_type', 'walk')));
insert into t select 'kind-q', pg_temp.app(pg_temp.question((select v from t where k = 'kind')));
select is(
  (select jsonb_build_array(v -> 'item_kind', v -> 'item_name', v -> 'item_name_held_back', v -> 'before', v -> 'after',
            v::text like '%Long run%') from t where k = 'kind-q'),
  '["run", null, true, {"activity_type": "run"}, {"activity_type": "walk"}, false]'::jsonb,
  'a change to nothing but the activity is asked about, with the run''s title held back');
select is(pg_temp.other_app(pg_temp.question((select v from t where k = 'run'))), null::jsonb, 'another app is shown nothing of the run request');
insert into t select 'allow', pg_temp.runner(format('set_connector_run_notes(%L, true) is null', pg_temp.id('00e1')));
insert into t select 'run-q2', pg_temp.app(pg_temp.question((select v from t where k = 'run')));
select is(
  (select jsonb_build_array(v -> 'item_name', v -> 'item_name_held_back', v -> 'before', v -> 'after') from t where k = 'run-q2'),
  '["Sore knee tempo", false, {"title": "Sore knee tempo"}, {"title": "Tempo"}]'::jsonb,
  'once the runner lets the app read run titles and notes, the question shows both');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'run'), true)) ->> 'result', 'applied', 'a yes in the chat applies the run request');
select is((select metadata ->> 'title' from runs where id = pg_temp.id('0a01')), 'Tempo', 'and the run holds the new title');
select is(pg_temp.app(format('mcp_change_request_status(%L)', (select v ->> 'change_id' from t where k = 'run'))) ->> 'status', 'applied',
  'and the status read answers for a run request');

insert into t select 'gym', pg_temp.app(format('mcp_request_gym_workout_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-gym-1', 'workout_id', pg_temp.id('0b01'), 'notes', 'Felt strong')));
insert into t select 'gym-q', pg_temp.app(pg_temp.question((select v from t where k = 'gym')));
select is(
  (select jsonb_build_array(v -> 'item_kind', v -> 'item_name', v -> 'item_name_held_back', v -> 'before', v -> 'after',
            v::text ilike '%heart rate%') from t where k = 'gym-q'),
  '["gym_workout", null, true, {"notes": {"held_back": true}}, {"notes": "Felt strong"}, false]'::jsonb,
  'a workout: the new notes are shown, and the title and current notes that mention heart rate are held back as its reads hold them back');
insert into t select 'gym-del', pg_temp.app(format('mcp_request_gym_workout_delete(%L, %L)', pg_temp.id('0b01'), 'pgtap-chat-gym-2'));
select is(pg_temp.app(pg_temp.question((select v from t where k = 'gym-del'))) - 'item_date',
  jsonb_build_object('item_kind', 'gym_workout', 'action', 'delete', 'item_name', null, 'item_name_held_back', true,
    'before', '{}'::jsonb, 'after', '{}'::jsonb, 'time_zone', 'UTC'),
  'a delete carries no values at all');

insert into t select 'setting', pg_temp.app(format('mcp_request_setting_change(%L)',
  '{"request_id": "pgtap-chat-setting-1", "setting": "default_activity_type", "value": "walk"}'));
insert into t select 'setting-q', pg_temp.app(pg_temp.question((select v from t where k = 'setting')));
select is(
  (select jsonb_build_array(v -> 'item_kind', v -> 'action', v -> 'after') from t where k = 'setting-q'),
  '["setting", "edit", {"setting": "default_activity_type", "value": "walk"}]'::jsonb,
  'a setting: the question shows the setting and the value asked for');
update private.feature_flags set enabled = false where name = 'mcp_settings';
select is(pg_temp.app(pg_temp.question((select v from t where k = 'setting'))), null::jsonb,
  'settings switched off for connected apps: the app cannot read the setting, so there is no question');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'setting'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer about the setting is taken in the chat');
select is(pg_temp.status((select v from t where k = 'setting')), 'waiting', 'the setting request still waits for the runner''s own screen');

-- ── 13. Shown whole and identified, or not asked ──
delete from change_requests where user_id = pg_temp.id('00a1');
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_settings', 'mcp_water_write', 'mcp_saved_meals']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into gym_routines (id, author_id, club_id, is_public_template, title, notes, exercise_count) values
  (pg_temp.id('0401'), pg_temp.id('00a1'), null, false, 'Leg day', 'After the knee operation', 2),
  (pg_temp.id('0406'), pg_temp.id('00a1'), null, false, 'Heart rate circuit', null, 1),
  (pg_temp.id('0407'), pg_temp.id('00a1'), null, false, 'To delete', null, 1);
insert into gym_routine_exercises (id, routine_id, exercise_name, position, superset_group, superset_order) values
  (pg_temp.id('0e01'), pg_temp.id('0401'), 'Back squat', 0, 1, 0),
  (pg_temp.id('0e02'), pg_temp.id('0401'), 'Row', 1, 1, 1),
  (pg_temp.id('0e03'), pg_temp.id('0406'), 'Plank', 0, null, null),
  (pg_temp.id('0e04'), pg_temp.id('0407'), 'Plank', 0, null, null);
insert into gym_routine_sets (routine_exercise_id, set_index, target_reps_min, target_reps_max, target_weight_kg, tempo) values
  (pg_temp.id('0e01'), 0, 5, 5, 80, '3110'),
  (pg_temp.id('0e01'), 1, 5, 5, 85, null),
  (pg_temp.id('0e02'), 0, 8, 8, 40, null);
insert into gym_routine_sets (routine_exercise_id, set_index, target_duration_s) values
  (pg_temp.id('0e03'), 0, 60), (pg_temp.id('0e04'), 0, 60);
insert into meal_templates (id, user_id, name, meal_slot, item_count) values
  (pg_temp.id('0101'), pg_temp.id('00a1'), 'Oats', 'breakfast', 2), (pg_temp.id('0103'), pg_temp.id('00a1'), 'Heart rate fuel', null, 1);
insert into meal_template_items (id, template_id, position, item_name, meal_slot, calories, protein_g, carbs_g, fat_g, external_id) values
  (pg_temp.id('1101'), pg_temp.id('0101'), 0, 'Rolled oats', null, 303.5, 10.6, 54, 5.3, 'off:5000000000001'),
  (pg_temp.id('1102'), pg_temp.id('0101'), 1, 'Max heart rate gel', 'snack', 100, null, 25, null, 'off:5000000000009'),
  (pg_temp.id('1104'), pg_temp.id('0103'), 0, 'Gel', null, 100, null, 25, null, null);
insert into recipes (id, user_id, name, servings, meal_slot, ingredient_count) values (pg_temp.id('0201'), pg_temp.id('00a1'), 'Stew', 2, 'dinner', 1);
insert into recipe_ingredients (id, recipe_id, position, item_name, quantity, calories, protein_g, carbs_g, fat_g, external_id) values
  (pg_temp.id('1201'), pg_temp.id('0201'), 0, 'Stew', 1.5, 42.8, 49, 12.6, 7.9, 'off:5000000000003');
insert into gym_workouts (id, user_id, title, started_at, duration_s, last_modified_at, metadata) values
  (pg_temp.id('0b02'), pg_temp.id('00a1'), 'pilates', date_trunc('day', now()) - interval '9 days' + interval '7 hours', 900, now() - interval '1 hour',
   '{"session_plan_id": "8c000000-0000-4000-8000-000000000301", "session_adherence": "partial",
     "session_step_results": [{"item_id": "8c000000-0000-4000-8000-00000000030a", "movement_name": "Side plank", "kind": "hold", "target_duration_s": 30, "status": "completed"}]}');
insert into gym_sets (workout_id, set_index, exercise_name, set_type, duration_s) values (pg_temp.id('0b02'), 0, 'Side plank', 'working', 30);
insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  (pg_temp.id('0a03'), pg_temp.id('00a1'), now() - interval '12 days', 5000, 1800, 'app', '{}');
create function pg_temp.shown(p_key text) returns jsonb language sql as $$
  select jsonb_build_array(q -> 'item_kind', q -> 'action', q -> 'item_name', q -> 'item_name_held_back', q -> 'before', q -> 'after')
    from (select pg_temp.app(pg_temp.question((select v from t where k = p_key))) q) x;
$$;

insert into t select 'routine', pg_temp.app(format('mcp_request_gym_routine_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-routine-1', 'routine_id', pg_temp.id('0401'), 'title', 'Legs')));
select is(pg_temp.shown('routine'), '["gym_routine", "edit", "Leg day", false, {"title": "Leg day"}, {"title": "Legs"}]'::jsonb,
  'a gym routine: a new title is asked about by the routine''s name, with the title now and after');
insert into t select 'routine-sets', pg_temp.app(format('mcp_request_gym_routine_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-routine-2', 'routine_id', pg_temp.id('0401')) || $${"unit": "lb", "exercises": [
  {"name": "Back squat", "sets": [{"reps": 5, "load": 200}, {"reps": 3, "reps_max": 5, "load": 210, "rest_s": 180}]},
  {"name": "Row", "notes": "Slow", "sets": [{"reps": 8, "load": 90}]}]}$$::jsonb));
select is(pg_temp.app(pg_temp.question((select v from t where k = 'routine-sets'))), null::jsonb,
  'a gym routine whose exercises would be replaced: they could only be counted, so there is no question');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'routine-sets'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer to the replaced exercises is taken in the chat');
select is(pg_temp.status((select v from t where k = 'routine-sets')), 'waiting', 'the routine request waits for the runner''s own screen');
insert into t select 'routine-del', pg_temp.app(format('mcp_request_gym_routine_delete(%L, %L)', pg_temp.id('0406'), 'pgtap-chat-routine-3'));
select is(pg_temp.app(pg_temp.question((select v from t where k = 'routine-del'))), null::jsonb,
  'a gym routine whose name is held back has no date to go by, so its delete is not asked about');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'routine-del'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer to the unnamed routine''s delete is taken in the chat');
select is((select count(*)::integer from gym_routines where id = pg_temp.id('0406')), 1, 'the unnamed routine is still there');

insert into t select 'meal', pg_temp.app(format('mcp_request_saved_meal_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-meal-1', 'saved_meal_id', pg_temp.id('0101'), 'name', 'Big oats')));
select is(pg_temp.shown('meal'), '["saved_meal", "edit", "Oats", false, {"name": "Oats"}, {"name": "Big oats"}]'::jsonb,
  'a saved meal: a new name is asked about, with the name now and after');
update private.feature_flags set enabled = false where name = 'mcp_saved_meals';
select is(pg_temp.app(pg_temp.question((select v from t where k = 'meal'))), null::jsonb,
  'saved meals switched off for connected apps: the app cannot read the meal, so there is no question');
update private.feature_flags set enabled = true where name = 'mcp_saved_meals';
insert into t select 'meal-foods', pg_temp.app(format('mcp_request_saved_meal_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-meal-2', 'saved_meal_id', pg_temp.id('0101'), 'foods', jsonb_build_array(
    jsonb_build_object('food_id', pg_temp.id('1102')),
    jsonb_build_object('food_id', pg_temp.id('1101'), 'calories', 400),
    '{"item_name": "Whey", "calories": 120, "protein_g": 24}'::jsonb))));
select is(pg_temp.app(pg_temp.question((select v from t where k = 'meal-foods'))), null::jsonb,
  'a saved meal whose foods would be replaced: they could only be counted, so there is no question');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'meal-foods'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer to the replaced foods is taken in the chat');
insert into t select 'recipe', pg_temp.app(format('mcp_request_saved_meal_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-recipe-1', 'saved_meal_id', pg_temp.id('0201'), 'servings', 4)));
select is(pg_temp.shown('recipe') - 4,
  '["recipe", "edit", "Stew", false, {"servings": 4, "per_serving": {"calories": 16, "protein_g": 18.4, "carbs_g": 4.7, "fat_g": 3}}]'::jsonb,
  'a recipe: a new yield is asked about with one serving''s four amounts in full');

delete from change_requests where user_id = pg_temp.id('00a1');
insert into t select 'meal-del', pg_temp.app(format('mcp_request_saved_meal_delete(%L, %L)', pg_temp.id('0103'), 'pgtap-chat-meal-3'));
select is(pg_temp.app(pg_temp.question((select v from t where k = 'meal-del'))), null::jsonb,
  'a saved meal whose name is held back has no date to go by, so its delete is not asked about');
insert into t select 'water', pg_temp.app(format('mcp_request_water_total(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-water-1', 'date', (now() at time zone 'UTC')::date - 1, 'amount', 750, 'unit', 'ml')));
insert into t select 'water-q', pg_temp.app(pg_temp.question((select v from t where k = 'water')));
select is(
  (select jsonb_build_array(v -> 'item_kind', v -> 'action', v -> 'after' -> 'day', (v -> 'after' ->> 'water_ml')::numeric = 750) from t where k = 'water-q'),
  jsonb_build_array('water_day', 'edit', (now() at time zone 'UTC')::date - 1, true),
  'a day''s water: the question shows the day and the total asked for');
update user_profiles set health_data_consent_at = null where id = pg_temp.id('00a1');
select is(pg_temp.app(pg_temp.question((select v from t where k = 'water'))), null::jsonb,
  'without health-data consent no question about water is shown');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'water'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer about water is taken in the chat');
update user_profiles set health_data_consent_at = now() where id = pg_temp.id('00a1');

insert into t select 'session', pg_temp.app(format('mcp_request_gym_workout_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-session-1', 'workout_id', pg_temp.id('0b02'), 'title', 'Morning pilates')));
select is(pg_temp.shown('session'), '["gym_workout", "edit", "pilates", false, {"title": "pilates"}, {"title": "Morning pilates"}]'::jsonb,
  'a follow-along session: a new title is asked about, with the title now and after');

insert into t select 'hidden', pg_temp.app(format('mcp_request_run_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-run-3', 'run_id', pg_temp.id('0a03'), 'activity_type', 'walk')));
select isnt(pg_temp.app(pg_temp.question((select v from t where k = 'hidden'))), null::jsonb, 'a run the app recorded in Threkir is asked about');
update runs set source = 'strava' where id = pg_temp.id('0a03');
select is(pg_temp.app(pg_temp.question((select v from t where k = 'hidden'))), null::jsonb,
  'a run from a source connected apps never see has no question');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'hidden'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer about the hidden run is taken in the chat');

delete from change_requests where user_id = pg_temp.id('00a1');
insert into t select 'gym-sets', pg_temp.app(format('mcp_request_gym_workout_edit(%L)', jsonb_build_object(
  'request_id', 'pgtap-chat-gym-3', 'workout_id', pg_temp.id('0b01')) || '{"unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 5}]}]}'::jsonb));
select is(pg_temp.app(pg_temp.question((select v from t where k = 'gym-sets'))), null::jsonb,
  'a workout whose sets would be replaced: they could only be counted, so there is no question');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'gym-sets'), true)), '{"result": "not_found"}'::jsonb,
  'and no answer to the replaced sets is taken in the chat');
select is(pg_temp.status((select v from t where k = 'gym-sets')), 'waiting', 'the workout request waits for the runner''s own screen');

insert into t select 'named-del', pg_temp.app(format('mcp_request_gym_routine_delete(%L, %L)', pg_temp.id('0407'), 'pgtap-chat-routine-4'));
select is(pg_temp.shown('named-del'), '["gym_routine", "delete", "To delete", false, {}, {}]'::jsonb,
  'a gym routine''s delete is asked about by its name');
update private.feature_flags set enabled = false where name = 'recently_deleted';
select is(pg_temp.app(pg_temp.question((select v from t where k = 'named-del'))), null::jsonb,
  'Recently deleted switched off: a delete could not be restored, so it is not asked about');
select is(pg_temp.app(pg_temp.answer((select v from t where k = 'named-del'), true)), '{"result": "delete_off"}'::jsonb,
  'and a yes that arrives after it was switched off is told so');
select is((select count(*)::integer from gym_routines where id = pg_temp.id('0407')), 1, 'the routine was not deleted');
select is(pg_temp.status((select v from t where k = 'named-del')), 'waiting', 'and its request is left as it was');

select * from finish();
rollback;
