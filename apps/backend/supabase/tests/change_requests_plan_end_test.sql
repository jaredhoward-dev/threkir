-- Pins migration 20280730200000 (issue #1684; decisions § 3579): a connected
-- app asks to end a training plan, and only the runner's answer ends it. What
-- every kind shares (who may answer, the purge) is change_requests_test.sql's,
-- and the question's rules for the other kinds are mcp_chat_question_test.sql's.
--
--   1. Asking: nothing changes, the reply holds no name, and the runner is
--      shown which plan, its dates and how it would end.
--   2. Approve: the plan ends, the request keeps nothing and nothing undoes it.
--   3. Completed only for an active plan past its last day.
--   4. A plan changed since the app asked is not ended; refused and expired
--      requests end nothing; deleting the plan drops its requests.
--   5. What may be asked: another runner's plan, the switches and the level.
--   6. The question in the chat: asked with the plan's name and dates, never
--      for a name the app's reads hold back.
--   7. Five ended plans a day, apart from the edits and the deletes.
begin;
select plan(44);
set local timezone = 'UTC';

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7f000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@planends.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@planends.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'mcp_plan_upkeep', 'connected_app_levels', 'mcp_chat_question']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7f000000-0000-4000-8000-00000000005a', '7f000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '7f000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '7f000000-0000-4000-8000-0000000000a1', '7f000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, private.mcp_newest_consent_page(), granted_at from auth.oauth_consents where user_id::text like '7f000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '7f000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('7f000000-0000-4000-8000-00000000' || p)::uuid $$;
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
create function pg_temp.ask(p_plan text, p_end_as text default 'abandoned', p_request text default null) returns text language sql as $$
  select format('mcp_request_plan_end(%L, %L, %L)', pg_temp.id(p_plan), p_end_as, coalesce(p_request, 'pgtap-planend-' || nextval('pg_temp.n')));
$$;
create function pg_temp.answer(p jsonb, p_yes boolean default true) returns text language sql as $$
  select pg_temp.runner(format('answer_change_request(%L, %L)', p ->> 'change_id', p_yes)) #>> '{}';
$$;
create function pg_temp.listed() returns jsonb language sql as $$
  select pg_temp.runner('(select coalesce(jsonb_agg(l), ''[]'') from list_change_requests() l)');
$$;
create function pg_temp.status(p_plan text) returns text language sql as $$
  select p.status::text from public.training_plans p where p.id = pg_temp.id(p_plan);
$$;
create function pg_temp.new_day() returns void language sql as $$
  delete from public.rate_limits where user_id = pg_temp.id('00a1') and bucket = 'mcp_plan_end_request_day';
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

-- 1001 runs now, 1002 is past its last day, 1004's name mentions heart rate,
-- 1005 is still to come, and 1003 is another runner's.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status) values
  (pg_temp.id('1001'), pg_temp.id('00a1'), 'Autumn 10k', 'distance_10k', 10000, current_date - 21, current_date + 20, 3, 'active'),
  (pg_temp.id('1002'), pg_temp.id('00a1'), 'Spring 5k', 'distance_5k', 5000, current_date - 90, current_date - 30, 3, 'active'),
  (pg_temp.id('1003'), pg_temp.id('00b2'), 'Theirs', 'distance_5k', 5000, current_date - 21, current_date + 20, 3, 'active'),
  (pg_temp.id('1004'), pg_temp.id('00a1'), 'Zone 2 heart rate block', 'distance_5k', 5000, current_date + 30, current_date + 60, 3, 'active'),
  (pg_temp.id('1005'), pg_temp.id('00a1'), 'Summer base', 'distance_5k', 5000, current_date + 70, current_date + 100, 3, 'active');

-- ── 1. Asking ──
insert into t select 'ask', pg_temp.app(pg_temp.ask('1001', 'abandoned', 'pgtap-planend-first'));
select is((select v - array['change_id', 'expires_at'] from t where k = 'ask'),
  jsonb_build_object('kind', 'training_plan', 'plan_id', pg_temp.id('1001'), 'end_as', 'abandoned', 'action', 'end', 'fields', null,
    'status', 'waiting', 'repeated', false),
  'the app is told the plan and that its end is waiting');
select ok((select v::text !~* 'autumn' from t where k = 'ask'), 'and not the plan''s name');
select is(pg_temp.status('1001'), 'active', 'asking ends nothing');
select is((pg_temp.listed() -> 0) - array['id', 'created_at', 'expires_at'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'training_plan', 'item_id', pg_temp.id('1001'), 'item_name', 'Autumn 10k',
    'item_date', null, 'action', 'end', 'status', 'waiting', 'answered_in', null,
    'before', jsonb_build_object('status', 'active', 'start_date', current_date - 21, 'end_date', current_date + 20),
    'after', jsonb_build_object('status', 'abandoned')),
  'the runner is shown which plan, its dates and how it would end');
select is(pg_temp.app(pg_temp.ask('1001', 'abandoned', 'pgtap-planend-first')) - 'expires_at',
  (select (v - 'expires_at') || '{"repeated": true}' from t where k = 'ask'), 'the same request_id asks nothing new');
select alike(pg_temp.app_error(pg_temp.ask('1002', 'completed', 'pgtap-planend-first')),
  'MCPV1 this request_id was already used for a different request%', 'and it cannot be used again for another plan');

-- ── 2. Approve ──
select is(pg_temp.answer((select v from t where k = 'ask')), 'applied', 'the runner approves');
select is(pg_temp.status('1001'), 'abandoned', 'and the plan has ended as asked');
select is(pg_temp.listed(), '[]'::jsonb, 'an ended plan leaves nothing to undo under Waiting for you');
select is(
  (select jsonb_build_object('status', c.status, 'name', c.item_name, 'before', c.before, 'after', c.after, 'answered_in', c.answered_in)
     from change_requests c where c.id = (select (v ->> 'change_id')::uuid from t where k = 'ask')),
  jsonb_build_object('status', 'applied', 'name', null, 'before', '{}'::jsonb, 'after', null, 'answered_in', 'app'),
  'the request is closed and keeps none of its values');
select is(pg_temp.runner(format('undo_change_request(%L)', (select v ->> 'change_id' from t where k = 'ask'))) #>> '{}', 'not_found',
  'nothing undoes it');
select is((select status from change_requests where id = (select (v ->> 'change_id')::uuid from t where k = 'ask')), 'applied',
  'and the request still says it was applied');
select is(pg_temp.status('1001'), 'abandoned', 'and the plan stays ended');
select alike(pg_temp.app_error(pg_temp.ask('1001')), 'MCPV1 This plan has already ended (it is abandoned)%',
  'an ended plan cannot be asked about again');

-- ── 3. Completed ──
select alike(pg_temp.app_error(pg_temp.ask('1004', 'completed')), 'MCPV1 This plan runs until %',
  'a plan still running cannot be asked to be filed as completed');
insert into t select 'done', pg_temp.app(pg_temp.ask('1002', 'completed'));
select is(pg_temp.answer((select v from t where k = 'done')), 'applied', 'a plan past its last day is filed on the runner''s yes');
select is(pg_temp.status('1002'), 'completed', 'as completed');

-- ── 4. Changed since, refused, expired, deleted ──
select pg_temp.new_day();
update training_plans set status = 'active' where id = pg_temp.id('1001');
insert into t select 'paused', pg_temp.app(pg_temp.ask('1001'));
update training_plans set status = 'paused' where id = pg_temp.id('1001');
select is(pg_temp.answer((select v from t where k = 'paused')), 'stale', 'a plan paused since the app asked is not ended');
select is(pg_temp.status('1001'), 'paused', 'and stays paused');
update training_plans set status = 'active' where id = pg_temp.id('1001');
insert into t select 'renamed', pg_temp.app(pg_temp.ask('1001'));
update training_plans set name = 'Winter 10k' where id = pg_temp.id('1001');
select is(pg_temp.answer((select v from t where k = 'renamed')), 'stale', 'nor one renamed since');
insert into t select 'no', pg_temp.app(pg_temp.ask('1001'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner says no');
select is(pg_temp.status('1001'), 'active', 'and the plan goes on');
insert into t select 'old', pg_temp.app(pg_temp.ask('1001'));
update change_requests set created_at = now() - interval '25 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
select is(pg_temp.answer((select v from t where k = 'old')), 'expired', 'an answer after 24 hours ends nothing');
select is(pg_temp.status('1001'), 'active', 'so the plan is still running');
insert into t select 'gone', pg_temp.app(pg_temp.ask('1001'));
delete from training_plans where id = pg_temp.id('1001');
select is((select count(*)::int from change_requests where item_id = pg_temp.id('1001')), 0,
  'deleting the plan drops what was asked about it');

-- ── 5. What may be asked ──
select alike(pg_temp.app_error(pg_temp.ask('1003')), 'MCPN1 The runner has no plan of their own with that id.%',
  'another runner''s plan is not found');
select alike(pg_temp.app_error(pg_temp.ask('1005', 'deleted')), 'MCPV1 end_as must be completed or abandoned.%',
  'how it ends has to be one of the two');
update training_plans set status = 'paused' where id = pg_temp.id('1004');
select alike(pg_temp.app_error(pg_temp.ask('1004', 'completed')), 'MCPV1 This plan is paused, so it cannot be filed as completed%',
  'a paused plan cannot be asked to be filed as completed');
update training_plans set status = 'active' where id = pg_temp.id('1004');
update private.connector_app_levels set level = 'add' where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.ask('1005')), 'MCPF1 The runner has not allowed this app%',
  'an app the runner lets only add cannot ask');
update private.connector_app_levels set level = 'edit' where user_id = pg_temp.id('00a1');
update private.feature_flags set enabled = false where name = 'mcp_plan_upkeep';
select alike(pg_temp.app_error(pg_temp.ask('1005')), 'MCPF1 Keeping a training plan up to date%',
  'with plan upkeep switched off nothing is asked');
update private.feature_flags set enabled = true where name = 'mcp_plan_upkeep';
update private.feature_flags set enabled = false where name = 'mcp_own_data_write';
select alike(pg_temp.app_error(pg_temp.ask('1005')), 'MCPF1 Asking to change what the runner entered%',
  'nor with requests switched off');
update private.feature_flags set enabled = true where name = 'mcp_own_data_write';
select ok(
  has_function_privilege('mcp_connector', 'public.mcp_request_plan_end(uuid, text, text)', 'execute')
    and has_function_privilege('service_role', 'public.mcp_request_plan_end(uuid, text, text)', 'execute')
    and not has_function_privilege('anon', 'public.mcp_request_plan_end(uuid, text, text)', 'execute')
    and not has_function_privilege('authenticated', 'public.mcp_request_plan_end(uuid, text, text)', 'execute'),
  'only the connector''s role and service_role call it');
select ok(to_regprocedure('public.mcp_end_training_plan(uuid, text)') is null, 'and the function that ended a plan at once is gone');

-- ── 6. The question in the chat ──
select pg_temp.new_day();
insert into t select 'q', pg_temp.app(pg_temp.ask('1005'));
select is(pg_temp.app(format('mcp_change_question(%L)', (select v ->> 'change_id' from t where k = 'q'))) - 'time_zone',
  jsonb_build_object('item_kind', 'training_plan', 'action', 'end', 'item_name', 'Summer base', 'item_name_held_back', false,
    'item_date', null,
    'before', jsonb_build_object('status', 'active', 'start_date', current_date + 70, 'end_date', current_date + 100),
    'after', jsonb_build_object('status', 'abandoned')),
  'the question names the plan, its dates and how it would end');
insert into t select 'hr', pg_temp.app(pg_temp.ask('1004'));
select is(pg_temp.app(format('mcp_change_question(%L)', (select v ->> 'change_id' from t where k = 'hr'))), null::jsonb,
  'a plan whose name mentions heart rate is not asked about in the chat');
select is(pg_temp.app(format('mcp_answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'hr'))) ->> 'result', 'not_found',
  'and no answer is taken for it there');
select is(pg_temp.status('1004'), 'active', 'so it is not ended');
select ok(pg_temp.listed()::text like '%Zone 2 heart rate block%', 'and it waits on the runner''s own screen, which shows its name');
select is(pg_temp.app(format('mcp_answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'q'))) ->> 'result', 'applied',
  'a yes on the question ends the plan');
select is(pg_temp.status('1005'), 'abandoned', 'within the same call');
select is((select answered_in from change_requests where id = (select (v ->> 'change_id')::uuid from t where k = 'q')), 'chat',
  'and the request says it was answered in the chat');
select is(pg_temp.app(format('mcp_change_request_status(%L)', (select v ->> 'change_id' from t where k = 'q'))) ->> 'status', 'applied',
  'the app reads that it was applied');

-- ── 7. The day's limit ──
update rate_limits set count = 5 where user_id = pg_temp.id('00a1') and bucket = 'mcp_plan_end_request_day';
select alike(pg_temp.app_error(pg_temp.ask('1004')), 'MCPL1 Connected apps can ask for at most 5 ended plans a day%',
  'the 6th plan end of the day is refused');
select is((select count(*)::int from rate_limits where user_id = pg_temp.id('00a1')
            and bucket in ('mcp_own_edit_request_day', 'mcp_own_delete_request_day', 'mcp_run_delete_request_day')), 0,
  'and a plan''s end never spent the edits'' or the deletes'' limits');

select * from finish();
rollback;
