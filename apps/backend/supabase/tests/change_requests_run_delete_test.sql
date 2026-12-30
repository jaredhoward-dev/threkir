-- Pins migration 20280602100000 (issue #1684 P4.3; decisions § 3281): a
-- connected app asks to delete a run, and only the runner's answer moves it to
-- Recently deleted. What every kind shares (who may answer, the 24 hours,
-- purge) is change_requests_test.sql's, and what a run's trash keeps and puts
-- back is deleted_runs_test.sql's.
--
--   1. Asking: nothing changes, the reply holds no title, and the runner is
--      shown which run.
--   2. Approve: the run leaves runs and public_runs at once, with what hangs
--      off it. Undo: it is back as it was, and public again.
--   3. A run changed since the app asked is not deleted.
--   4. Refused, expired and repeated requests delete nothing.
--   5. What may be asked: another runner's run, an activity the app's reads
--      leave out, a run being recorded, the switches and the level.
--   6. Ten deleted runs a day, apart from the 20 other deletes.
begin;
select plan(44);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7e000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@rundeletes.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '7e000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@rundeletes.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'recently_deleted', 'recently_deleted_runs']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7e000000-0000-4000-8000-00000000005a', '7e000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '7e000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '7e000000-0000-4000-8000-0000000000a1', '7e000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '7e000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '7e000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('7e000000-0000-4000-8000-00000000' || p)::uuid $$;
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
create function pg_temp.runner_error(p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.runner(p_sql);
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;
create sequence pg_temp.n;
create function pg_temp.del(p_run text, p_request text default null) returns text language sql as $$
  select format('mcp_request_run_delete(%L, %L)', pg_temp.id(p_run), coalesce(p_request, 'pgtap-rundel-' || nextval('pg_temp.n')));
$$;
create function pg_temp.answer(p jsonb, p_yes boolean default true) returns text language sql as $$
  select pg_temp.runner(format('answer_change_request(%L, %L)', p ->> 'change_id', p_yes)) #>> '{}';
$$;
create function pg_temp.undo(p jsonb) returns text language sql as $$
  select pg_temp.runner(format('undo_change_request(%L)', p ->> 'change_id')) #>> '{}';
$$;
create function pg_temp.listed() returns jsonb language sql as $$
  select pg_temp.runner('(select coalesce(jsonb_agg(l), ''[]'') from list_change_requests() l)');
$$;
create function pg_temp.run(p text) returns jsonb language sql as $$
  select to_jsonb(r) - 'updated_at' from public.runs r where r.id = pg_temp.id(p);
$$;
-- What a signed-out visitor and another runner read of it.
create function pg_temp.public_reads(p text) returns text language plpgsql as $$
declare v_anon integer; v_other integer;
begin
  set local role anon;
  select count(*) into v_anon from public.public_runs r where r.id = pg_temp.id(p);
  reset role;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00b2'), 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into v_other from public.public_runs r where r.id = pg_temp.id(p);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v_anon || ',' || v_other;
end;
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, is_public, metadata) values
  (pg_temp.id('0401'), pg_temp.id('00a1'), now() - interval '3 days', 8000, 2700, 'app', true,
   '{"title": "Sore knee tempo", "notes": "Took ibuprofen before"}'),
  (pg_temp.id('0402'), pg_temp.id('00a1'), now() - interval '5 days', 5000, 1800, 'app', false, null),
  (pg_temp.id('0403'), pg_temp.id('00b2'), now() - interval '3 days', 5000, 1800, 'app', true, '{"title": "Theirs"}'),
  (pg_temp.id('0404'), pg_temp.id('00a1'), now() - interval '6 days', 5000, 1800, 'strava', false, '{"title": "From Strava"}'),
  (pg_temp.id('0405'), pg_temp.id('00a1'), now() - interval '10 minutes', 1000, 600, 'app', false, '{"in_progress": true}');
insert into run_kudos (run_id, user_id) values (pg_temp.id('0401'), pg_temp.id('00b2'));
insert into run_comments (run_id, author_id, body) values (pg_temp.id('0401'), pg_temp.id('00b2'), 'Nice');
insert into t select 'run0', pg_temp.run('0401');

-- ── 1. Asking ──
insert into t select 'ask', pg_temp.app(pg_temp.del('0401', 'pgtap-rundel-first'));
select is((select v - array['change_id', 'expires_at', 'started_at'] from t where k = 'ask'),
  jsonb_build_object('kind', 'run', 'run_id', pg_temp.id('0401'), 'action', 'delete', 'fields', null, 'status', 'waiting', 'repeated', false),
  'the app is told the run and that the delete is waiting');
select ok((select v::text !~* 'knee|ibuprofen|_count' from t where k = 'ask'), 'and no title or notes, nor a count of what goes with it');
select is(pg_temp.run('0401'), (select v from t where k = 'run0'), 'asking deletes nothing');
select is(pg_temp.public_reads('0401'), '1,1', 'and the run is still public');
select is((pg_temp.listed() -> 0) - array['id', 'answered_in', 'created_at', 'expires_at', 'item_date'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'run', 'item_id', pg_temp.id('0401'), 'item_name', 'Sore knee tempo', 'action', 'delete', 'status', 'waiting',
    'before', jsonb_build_object('title', 'Sore knee tempo', 'started_at', (select started_at from runs where id = pg_temp.id('0401')),
                                 'duration_s', 2700, 'distance_m', (select distance_m from runs where id = pg_temp.id('0401')),
                                 'activity_type', 'run', 'comment_count', 1, 'kudos_count', 1),
    'after', null),
  'the runner is shown which run, how far it was and what goes with it (no photos, so none are counted), by the app''s name');
select is(pg_temp.app(pg_temp.del('0401', 'pgtap-rundel-first')) - 'expires_at',
  (select (v - 'expires_at') || '{"repeated": true}' from t where k = 'ask'), 'the same request sent again asks nothing new');
select is((select count from rate_limits where user_id = pg_temp.id('00a1') and bucket = 'mcp_run_delete_request_day'), 1, 'and spends nothing more');
select alike(pg_temp.app_error(pg_temp.del('0402', 'pgtap-rundel-first')), 'MCPV1 this request_id was already used%',
  'a request_id reused for another run is refused');
select ok(pg_temp.app('mcp_waiting_changes()')::text !~* 'knee|ibuprofen', 'the list of what waits holds no title either');

-- ── 2. Approve and undo ──
select alike(pg_temp.app_error(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'ask'))), '42501 %',
  'the app cannot answer for the runner');
select is(pg_temp.answer((select v from t where k = 'ask')), 'applied', 'the runner approves it');
select is((select count(*)::int from runs where id = pg_temp.id('0401')), 0, 'the run is gone from runs');
select is(pg_temp.public_reads('0401'), '0,0', 'and from what a visitor and another runner read, in the same transaction');
select is((select count(*)::int from run_kudos where run_id = pg_temp.id('0401')) + (select count(*)::int from run_comments where run_id = pg_temp.id('0401')), 0,
  'with its kudos and comments');
select is((select count(*)::int from deleted_items where user_id = pg_temp.id('00a1') and item_kind = 'run' and item_id = pg_temp.id('0401')), 1,
  'it is in Recently deleted');
select is((pg_temp.listed() -> 0) ->> 'status', 'applied', 'and the runner still sees the delete, to undo it');
select is(pg_temp.answer((select v from t where k = 'ask')), 'not_found', 'an answer cannot be used twice');
select alike(pg_temp.app_error(pg_temp.del('0401')), 'MCPN1 %', 'the app cannot ask about a run in Recently deleted');
select is(pg_temp.app(pg_temp.del('0401', 'pgtap-rundel-first')) ->> 'status', 'applied', 'and, asking how the first request stands, is told it was approved');
select is(pg_temp.undo((select v from t where k = 'ask')), 'undone', 'the runner undoes it');
select is(pg_temp.run('0401'), (select v from t where k = 'run0'), 'and the run is back as it was');
select is(pg_temp.public_reads('0401'), '1,1', 'public again');
select is((select count(*)::int from run_kudos where run_id = pg_temp.id('0401')) + (select count(*)::int from run_comments where run_id = pg_temp.id('0401')), 2,
  'with its kudos and comments back');
select is((select count(*)::int from change_requests where item_id = pg_temp.id('0401')), 0, 'and the request went with the restore');

-- ── 3. Changed since the app asked ──
insert into t select 'late', pg_temp.app(pg_temp.del('0401'));
update runs set metadata = metadata || '{"notes": "Phone wrote this"}' where id = pg_temp.id('0401');
select is(pg_temp.answer((select v from t where k = 'late')), 'stale', 'a run changed on the phone since the app asked is not deleted');
select is((select metadata ->> 'notes' from runs where id = pg_temp.id('0401')), 'Phone wrote this', 'and stays as the phone has it');

-- ── 4. Refused and expired ──
insert into t select 'run-kept', pg_temp.run('0401');
insert into t select 'applied0', to_jsonb((select count(*) from change_requests where status = 'applied'));
insert into t select 'no', pg_temp.app(pg_temp.del('0401'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner refuses one');
insert into t select 'old', pg_temp.app(pg_temp.del('0401', 'pgtap-rundel-old'));
update change_requests set created_at = now() - interval '25 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
select is(pg_temp.answer((select v from t where k = 'old')), 'expired', 'a request older than a day is not applied');
select is(pg_temp.app(pg_temp.del('0401', 'pgtap-rundel-old')) ->> 'status', 'expired', 'and the app is told it expired');
select is((select count(*)::int from runs where id = pg_temp.id('0401')), 1, 'neither deleted the run');
select is(pg_temp.run('0401'), (select v from t where k = 'run-kept'), 'the run is exactly as it was, every column');
select is(to_jsonb((select count(*) from change_requests where status = 'applied')), (select v from t where k = 'applied0'), 'and no change by the app was recorded');

-- ── 5. What may be asked ──
select alike(pg_temp.app_error(pg_temp.del('0403')), 'MCPN1 The runner has no finished run of their own%', 'another runner''s run is refused');
select is(pg_temp.app_error(pg_temp.del('0404')), pg_temp.app_error(pg_temp.del('0403')), 'an activity the app''s reads leave out is refused in the same words');
select is(pg_temp.app_error(pg_temp.del('0405')), pg_temp.app_error(pg_temp.del('0403')), 'and so is a run still being recorded');
select is((select count(*)::int from runs where id in (pg_temp.id('0403'), pg_temp.id('0404'), pg_temp.id('0405'))), 3, 'all three untouched');
select alike(pg_temp.app_error(pg_temp.del('0402', 'short')), 'MCPV1 request_id is required%', 'a request without a usable request_id is refused');

insert into t select 'switch', pg_temp.app(pg_temp.del('0402'));
update private.feature_flags set enabled = false where name = 'recently_deleted_runs';
select alike(pg_temp.app_error(pg_temp.del('0401')), 'MCPF1 Recently deleted is not switched on for this runner''s runs%',
  'with Recently deleted off for runs, no app can ask for a delete that could not be undone');
select is(pg_temp.listed(), '[]'::jsonb, 'a delete that waited is no longer shown to the runner');
select alike(pg_temp.runner_error(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'switch'))), '0A000 %',
  'and cannot be approved');
select is((select count(*)::int from runs where id = pg_temp.id('0402')), 1, 'so the run stays');
update private.feature_flags set enabled = true where name = 'recently_deleted_runs';

update private.connector_app_levels set level = 'add' where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.del('0401')), 'MCPF1 %', 'an app the runner lets only add is refused');
update private.connector_app_levels set level = 'edit' where user_id = pg_temp.id('00a1');

-- ── 6. The day's limit ──
update rate_limits set count = 10 where user_id = pg_temp.id('00a1') and bucket = 'mcp_run_delete_request_day';
select alike(pg_temp.app_error(pg_temp.del('0401')), 'MCPL1 Connected apps can ask for at most 10 deleted runs a day%', 'the 11th deleted run of the day is refused');
select is((select count(*)::int from rate_limits where user_id = pg_temp.id('00a1') and bucket = 'mcp_own_delete_request_day'), 0,
  'and a run''s delete never spent the other deletes'' 20');

select * from finish();
rollback;
