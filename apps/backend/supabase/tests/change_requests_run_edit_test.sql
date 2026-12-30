-- Pins migration 20280510100000 (issue #1684 P4.1; decisions § 3248): a
-- connected app asks to change a run's title, notes, activity type or
-- did-not-finish, and only the runner's answer changes it. What every kind
-- shares (who may ask and answer, limits, purge) is change_requests_test.sql's.
--
--   1. Asking: nothing changes, the reply names fields and holds no text, and
--      the runner is shown before and after.
--   2. Approve and undo: the row is back exactly.
--   3. A change on the phone meanwhile is refused and not overwritten, also
--      when it touched none of the four fields and only updated_at tells.
--   4. Expired, reused and refused requests change nothing.
--   5. What may be asked: another runner's run, a deleted run, values the
--      forms refuse, the switch and the level.
--   6. A run sent to Recently deleted drops its waiting and its applied
--      request, and a restore brings back the run without them.
begin;
select plan(57);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7d000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@runasks.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '7d000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@runasks.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7d000000-0000-4000-8000-00000000005a', '7d000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '7d000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '7d000000-0000-4000-8000-0000000000a1', '7d000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '7d000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '7d000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('7d000000-0000-4000-8000-00000000' || p)::uuid $$;
create function pg_temp.day(p_ago integer) returns date language sql as $$ select (now() at time zone 'UTC')::date - p_ago $$;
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
create function pg_temp.edit(p_run text, p_change jsonb, p_request text default null) returns text language sql as $$
  select format('mcp_request_run_edit(%L)', jsonb_build_object(
    'request_id', coalesce(p_request, 'pgtap-runs-' || nextval('pg_temp.n')), 'run_id', pg_temp.id(p_run)) || p_change);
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
-- One transaction has one now(), so runs_stamp_updated_at would stamp a later
-- write with the time the run already holds. This is a write a second later.
create function pg_temp.phone_later(p text, p_set text) returns void language plpgsql as $$
begin
  alter table runs disable trigger runs_stamp_updated_at;
  execute format('update runs set %s, updated_at = updated_at + interval ''1 second'' where id = %L', p_set, pg_temp.id(p));
  alter table runs enable trigger runs_stamp_updated_at;
end;
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  (pg_temp.id('0301'), pg_temp.id('00a1'), now() - interval '3 days', 8000, 2700, 'app',
   '{"title": "Sore knee tempo", "notes": "Took ibuprofen before", "weather": "rain"}'),
  (pg_temp.id('0302'), pg_temp.id('00a1'), now() - interval '5 days', 5000, 1800, 'app', null),
  (pg_temp.id('0303'), pg_temp.id('00b2'), now() - interval '3 days', 5000, 1800, 'app', '{"title": "Theirs"}'),
  (pg_temp.id('0304'), pg_temp.id('00a1'), now() - interval '6 days', 5000, 1800, 'strava', '{"title": "From Strava"}');
insert into t select 'run0', pg_temp.run('0301');

-- ── 1. Asking ──
insert into t select 'ask', pg_temp.app(pg_temp.edit('0301', '{"title": "River loop", "notes": null, "activity_type": "hike", "is_dnf": true}'));
select is((select v - array['change_id', 'expires_at', 'started_at'] from t where k = 'ask'),
  jsonb_build_object('kind', 'run', 'run_id', pg_temp.id('0301'), 'action', 'edit',
    'fields', '["activity_type", "is_dnf", "notes", "title"]'::jsonb, 'status', 'waiting', 'repeated', false),
  'the app is told the run, the fields and that it is waiting');
select ok((select v::text !~* 'knee|ibuprofen|river' from t where k = 'ask'), 'and no title or notes text, old or new');
select is(pg_temp.run('0301'), (select v from t where k = 'run0'), 'asking changes nothing');
select is((pg_temp.listed() -> 0) - array['id', 'answered_in', 'created_at', 'expires_at', 'item_date'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'run', 'item_id', pg_temp.id('0301'), 'item_name', 'Sore knee tempo', 'action', 'edit', 'status', 'waiting',
    'before', '{"title": "Sore knee tempo", "notes": "Took ibuprofen before", "activity_type": "run", "is_dnf": false}'::jsonb,
    'after', '{"title": "River loop", "notes": null, "activity_type": "hike", "is_dnf": true}'::jsonb),
  'the runner is shown before and after');
select ok((select pg_temp.app('mcp_waiting_changes()')::text !~* 'knee|ibuprofen|river'), 'the list of what waits holds no text either');
select is(pg_temp.app(pg_temp.edit('0301', '{"title": "Sore knee tempo"}')) -> 'fields', '["title"]'::jsonb,
  'a title the run already has is still asked about, so a refusal cannot confirm a guess');
select is((select count(*)::int from change_requests where user_id = pg_temp.id('00a1')), 1, 'which replaced the request that waited on the same run');

-- ── 2. Approve and undo ──
insert into t select 'ok', pg_temp.app(pg_temp.edit('0301', '{"title": "River loop", "notes": null, "activity_type": "hike", "is_dnf": true}'));
select is(pg_temp.answer((select v from t where k = 'ok')), 'applied', 'the runner approves it');
select is((select row(metadata, activity_type, is_dnf)::text from runs where id = pg_temp.id('0301')),
  row('{"title": "River loop", "weather": "rain"}'::jsonb, 'hike', true)::text,
  'the four fields are as asked, a cleared note is gone, and the rest of the run is untouched');
select is(pg_temp.answer((select v from t where k = 'ok')), 'not_found', 'an answer cannot be used twice');
select is(pg_temp.undo((select v from t where k = 'ok')), 'undone', 'the runner undoes it');
select is(pg_temp.run('0301'), (select v from t where k = 'run0'), 'and the row is back exactly');

insert into t select 'bare', pg_temp.app(pg_temp.edit('0302', '{"title": "Easy five", "is_dnf": false}'));
select is((select v -> 'fields' from t where k = 'bare'), '["title"]'::jsonb, 'a did-not-finish the run already has is left out');
select is(pg_temp.answer((select v from t where k = 'bare')), 'applied', 'a run with nothing written on it takes a title');
select is((select metadata from runs where id = pg_temp.id('0302')), '{"title": "Easy five"}'::jsonb, 'which is there');
select is(pg_temp.undo((select v from t where k = 'bare')), 'undone', 'and undone');
select ok((select metadata is null from runs where id = pg_temp.id('0302')), 'leaves it with nothing written on it again');

-- ── 3. Changed on the phone meanwhile ──
insert into t select 'late', pg_temp.app(pg_temp.edit('0301', '{"title": "River loop", "is_dnf": true}'));
update runs set metadata = metadata || '{"notes": "Phone wrote this"}' where id = pg_temp.id('0301');
insert into t select 'run1', pg_temp.run('0301');
select is(pg_temp.answer((select v from t where k = 'late')), 'stale', 'a run changed on the phone since the app asked is refused');
select is(pg_temp.run('0301'), (select v from t where k = 'run1'), 'and what the phone wrote is not overwritten');
select is(pg_temp.answer((select v from t where k = 'late')), 'not_found', 'the request is closed');
select is(pg_temp.app(pg_temp.edit('0301', '{"title": "River loop", "is_dnf": true}', 'pgtap-runs-' || currval('pg_temp.n'))) ->> 'status', 'stale',
  'and the app, asking how it stands, is told it was stale');

insert into t select 'undo-late', pg_temp.app(pg_temp.edit('0301', '{"activity_type": "walk"}'));
select is(pg_temp.answer((select v from t where k = 'undo-late')), 'applied', 'an edit is applied');
update runs set metadata = metadata || '{"title": "Phone title"}' where id = pg_temp.id('0301');
select is(pg_temp.undo((select v from t where k = 'undo-late')), 'stale', 'but not undone over a later change on the phone');
select is((select row(metadata ->> 'title', activity_type)::text from runs where id = pg_temp.id('0301')), '("Phone title",walk)', 'which stands');

insert into t select 'elsewhere', pg_temp.app(pg_temp.edit('0301', '{"is_dnf": true}'));
select pg_temp.phone_later('0301', $$metadata = metadata || '{"weather": "sun"}'$$);
insert into t select 'run2', pg_temp.run('0301');
select is((select row(v -> 'metadata' ->> 'title', v -> 'metadata' ->> 'notes', v ->> 'activity_type', v ->> 'is_dnf')::text from t where k = 'run2'),
  '("Phone title","Phone wrote this",walk,false)', 'a later change on the phone that touches none of the four fields');
select is(pg_temp.answer((select v from t where k = 'elsewhere')), 'stale', 'still makes the request stale, by the time the run was last changed');
select is(pg_temp.run('0301'), (select v from t where k = 'run2'), 'and nothing is changed');

insert into t select 'undo-elsewhere', pg_temp.app(pg_temp.edit('0301', '{"notes": "App note"}'));
select is(pg_temp.answer((select v from t where k = 'undo-elsewhere')), 'applied', 'a note the app asked to add is applied');
select pg_temp.phone_later('0301', 'distance_m = 8100');
insert into t select 'run3', pg_temp.run('0301');
select is(pg_temp.undo((select v from t where k = 'undo-elsewhere')), 'stale', 'and is not undone after the phone corrected the distance');
select is(pg_temp.run('0301'), (select v from t where k = 'run3'), 'which leaves the run as the phone has it');
select is((select row(v -> 'metadata' ->> 'notes', v ->> 'distance_m')::text from t where k = 'run3'), '("App note",8100.00)', 'the app''s note and the new distance');

-- ── 4. Expired, reused, refused ──
insert into t select 'run-kept', pg_temp.run('0302');
insert into t select 'applied0', to_jsonb((select count(*) from change_requests where status = 'applied'));
insert into t select 'old', pg_temp.app(pg_temp.edit('0302', '{"title": "Too late"}', 'pgtap-runs-old'));
update change_requests set created_at = now() - interval '25 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
select is(pg_temp.answer((select v from t where k = 'old')), 'expired', 'a request older than a day is not applied');
select is(pg_temp.app(pg_temp.edit('0302', '{"title": "Too late"}', 'pgtap-runs-old')) - 'expires_at',
  (select v - 'expires_at' from t where k = 'old') || '{"status": "expired", "repeated": true}',
  'the same request sent again asks nothing new and says it expired');
select alike(pg_temp.app_error(pg_temp.edit('0302', '{"title": "Something else"}', 'pgtap-runs-old')), 'MCPV1 this request_id was already used%',
  'a request_id reused for a different change is refused');
insert into t select 'no', pg_temp.app(pg_temp.edit('0302', '{"notes": "Refuse me"}'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner refuses one');
select ok((select metadata is null from runs where id = pg_temp.id('0302')), 'and none of the three changed the run');
select is(pg_temp.run('0302'), (select v from t where k = 'run-kept'), 'the run is exactly as it was, every column');
select is(to_jsonb((select count(*) from change_requests where status = 'applied')), (select v from t where k = 'applied0'), 'and no change by the app was recorded');

-- ── 5. What may be asked ──
select alike(pg_temp.app_error(pg_temp.edit('0303', '{"title": "Mine now"}')), 'MCPN1 The runner has no finished run of their own%', 'another runner''s run is refused');
select is(pg_temp.app_error(pg_temp.edit('0304', '{"title": "Renamed"}')), pg_temp.app_error(pg_temp.edit('0303', '{"title": "Renamed"}')),
  'and an activity the app''s reads leave out is refused in the same words');
select is((select metadata from runs where id = pg_temp.id('0303')), '{"title": "Theirs"}'::jsonb, 'and untouched');
delete from runs where id = pg_temp.id('0302');
select is((select count(*)::int from change_requests where item_id = pg_temp.id('0302')), 0, 'a deleted run takes its requests with it');
select alike(pg_temp.app_error(pg_temp.edit('0302', '{"title": "Gone"}')), 'MCPN1 %', 'and cannot be asked about');
select is(
  left(pg_temp.app_error(pg_temp.edit('0301', '{"activity_type": "swim"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0301', '{"is_dnf": "yes"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0301', '{"title": 7}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0301', format('{"title": "%s"}', repeat('x', 121))::jsonb)), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0301', '{"notes": "Max heart rate 190"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0301', '{"elevation_gain_m": 1}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0301', '{}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0301', '{"activity_type": "walk"}')), 5),
  'MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1',
  'an unknown activity type, a wrong type, a long title, heart rate, any other field, no field and no change are refused');
select ok(pg_temp.app_error(pg_temp.edit('0301', '{"title": "Phone title"}')) is null, 'while no refusal tells a title that matches from one that does not');
update private.connector_app_levels set level = 'add' where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.edit('0301', '{"is_dnf": true}')), 'MCPF1 %', 'an app the runner lets only add is refused');
update private.connector_app_levels set level = 'edit' where user_id = pg_temp.id('00a1');
update private.feature_flags set enabled = false where name = 'mcp_own_data_write';
select alike(pg_temp.app_error(pg_temp.edit('0301', '{"is_dnf": true}')), 'MCPF1 %', 'and so is every app with the switch off');

-- ── 6. Recently deleted and back ──
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'recently_deleted', 'recently_deleted_runs']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata)
values (pg_temp.id('0305'), pg_temp.id('00a1'), now() - interval '8 days', 6000, 2000, 'app', '{"title": "Before"}');
insert into t select 'trash-applied', pg_temp.app(pg_temp.edit('0305', '{"title": "Approved"}'));
select is(pg_temp.answer((select v from t where k = 'trash-applied')), 'applied', 'one request on a run is approved');
insert into t select 'trash-waiting', pg_temp.app(pg_temp.edit('0305', '{"title": "Not answered"}'));
select is((select array_agg(status order by status) from change_requests where item_id = pg_temp.id('0305')), array['applied', 'waiting'],
  'and another waits beside it');
insert into t select 'trash-run', pg_temp.run('0305');
select is(pg_temp.runner(format('move_to_trash(%L, %L)', 'run', pg_temp.id('0305'))) #>> '{}', 'moved', 'the run goes to Recently deleted');
select is((select count(*)::int from change_requests where item_id = pg_temp.id('0305')), 0, 'which drops both requests');
select is(pg_temp.runner(format('restore_deleted_item(%L, %L)', 'run', pg_temp.id('0305'))) #>> '{}', 'restored', 'the runner restores it');
select is(pg_temp.run('0305'), (select v from t where k = 'trash-run'), 'and the run is back as it was, with the approved title');
select is((select count(*)::int from change_requests where item_id = pg_temp.id('0305')), 0, 'without either request');
select is(pg_temp.answer((select v from t where k = 'trash-waiting')), 'not_found', 'the one that waited cannot be approved any more');
select is(pg_temp.undo((select v from t where k = 'trash-applied')), 'not_found', 'nor the approved one undone');
select is(pg_temp.run('0305') -> 'metadata' ->> 'title', 'Approved', 'and neither answer touched the run');

select * from finish();
rollback;
