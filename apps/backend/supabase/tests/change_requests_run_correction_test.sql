-- Pins migration 20280601100000 (issue #1684 P4.2; decisions § 3280): a
-- connected app asks to correct the distance, time or start of a run the
-- runner typed in, and only the runner's answer changes it. What a run edit
-- shares with it is change_requests_run_edit_test.sql's, and what every kind
-- shares is change_requests_test.sql's.
--
--   1. Which runs: a recorded run, a typed run that has a track and an
--      imported one are refused by name, and still take a new title.
--   2. The values the forms refuse: bounds, an end in the future, a pace no
--      one runs, slower than 1 km an hour, nothing to change.
--   3. An overlap is answered, costs one of the day's requests, names only a
--      run the app can read, and never counts the run itself.
--   4. Asking changes nothing; the runner is shown before and after.
--   5. Approve: the record, the plan tick and the challenge follow. Undo: the
--      row, the record and the tick are back.
--   6. A change on the phone meanwhile is refused and not overwritten, and so
--      is a correction onto a run saved since the app asked.
--   7. Refused, expired and sent again change nothing.
begin;
select plan(53);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7e000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@runfix.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '7e000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@runfix.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels']) f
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
    'request_id', coalesce(p_request, 'pgtap-fix-' || nextval('pg_temp.n')), 'run_id', pg_temp.id(p_run)) || p_change);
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

create function pg_temp.at(p_ago integer, p_time time) returns timestamptz language sql as $$
  select (pg_temp.day(p_ago) + p_time) at time zone 'UTC';
$$;
create function pg_temp.refusal(p_sql text) returns text language sql as $$ select pg_temp.app(p_sql) ->> 'refusal' $$;
create function pg_temp.spent() returns integer language sql as $$
  select coalesce((select count from rate_limits where user_id = pg_temp.id('00a1') and bucket = 'mcp_own_edit_request_day'), 0);
$$;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status) values
  (pg_temp.id('00f0'), pg_temp.id('00a1'), 'Plan', 'distance_10k', 10000, pg_temp.day(20), pg_temp.day(-20), 7, 'active');
insert into plan_weeks (id, plan_id, week_index) values (pg_temp.id('00f1'), pg_temp.id('00f0'), 0);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m) values
  (pg_temp.id('00f2'), pg_temp.id('00f1'), pg_temp.day(4), 'easy', 8000);
insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public) values
  (pg_temp.id('0093'), pg_temp.id('00a1'), 'Fix challenge', 'distance', 'individual', 6000, pg_temp.at(4, '00:00'), now() + interval '10 days', false);
insert into challenge_participants (challenge_id, user_id) values (pg_temp.id('0093'), pg_temp.id('00a1'));

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, metadata) values
  (pg_temp.id('0401'), pg_temp.id('00a1'), pg_temp.at(6, '07:00'), 5000, 1800, 'app', null, '{"manual_entry": true, "title": "Typed 5 km"}'),
  (pg_temp.id('0402'), pg_temp.id('00a1'), pg_temp.at(4, '07:00'), 3000, 1200, 'app', null, '{"manual_entry": true}'),
  (pg_temp.id('0403'), pg_temp.id('00a1'), pg_temp.at(8, '07:00'), 5000, 1800, 'app',
   pg_temp.id('00a1') || '/' || pg_temp.id('0403') || '.json.gz', '{"title": "Recorded"}'),
  (pg_temp.id('0404'), pg_temp.id('00a1'), pg_temp.at(9, '07:00'), 5000, 1800, 'app',
   pg_temp.id('00a1') || '/' || pg_temp.id('0404') || '.json.gz', '{"manual_entry": true}'),
  (pg_temp.id('0405'), pg_temp.id('00a1'), pg_temp.at(10, '07:00'), 5000, 1800, 'parkrun', null, '{"manual_entry": true}'),
  (pg_temp.id('0406'), pg_temp.id('00a1'), pg_temp.at(11, '07:00'), 5000, 1800, 'strava', null, null),
  (pg_temp.id('0407'), pg_temp.id('00a1'), pg_temp.at(12, '07:00'), 5000, 1800, 'app', null, null);

-- ── 1. Which runs ──
select alike(pg_temp.app_error(pg_temp.edit('0403', '{"distance_m": 5100}')), 'MCPV1 change: that run was recorded%', 'a recorded run is refused by name');
select alike(pg_temp.app_error(pg_temp.edit('0407', '{"duration_s": 1700}')), 'MCPV1 change: that run was recorded%', 'so is one with neither a track nor the typed mark');
select alike(pg_temp.app_error(pg_temp.edit('0404', '{"started_at": "2026-01-01T07:00:00Z"}')), 'MCPV1 change: that run was recorded%',
  'and a typed run that has a track');
select alike(pg_temp.app_error(pg_temp.edit('0405', '{"distance_m": 5100}')), 'MCPV1 change: that run was imported%', 'an imported run is refused by name');
select alike(pg_temp.app_error(pg_temp.edit('0406', '{"distance_m": 5100}')), 'MCPN1 %', 'an activity the app cannot read is not found, as before');
select alike(pg_temp.app_error(pg_temp.edit('0403', '{"title": "Renamed", "distance_m": 5100}')), 'MCPV1 change: that run was recorded%',
  'a title sent along does not carry the figures in');
select is((select count(*)::int from change_requests where user_id = pg_temp.id('00a1')), 0, 'and none of them asked anything');
select ok(pg_temp.app_error(pg_temp.edit('0403', '{"title": "Renamed"}')) is null, 'a recorded run still takes a new title');
delete from change_requests where user_id = pg_temp.id('00a1');

-- ── 2. Values ──
select is(
  left(pg_temp.app_error(pg_temp.edit('0401', '{"distance_m": 0}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"distance_m": "5000"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"distance_m": 2000001}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"duration_s": 0}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"duration_s": 1800.5}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"duration_s": 864000}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"started_at": "2026-12-20"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"started_at": "2026-12-20T07:30:00"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"started_at": 7}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"elevation_gain_m": 10}')), 5),
  'MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1',
  'no distance, a wrong type, too far, no time, part seconds, too long, a start with no time or offset, and a field not on the list are refused');
select alike(pg_temp.app_error(pg_temp.edit('0401', jsonb_build_object('started_at', to_char((now() - interval '10 minutes') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))),
  'MCPV1 change: that run would end in the future%', 'a start that puts the end in the future is refused');
select alike(pg_temp.app_error(pg_temp.edit('0401', '{"started_at": "1999-12-31T07:00:00Z"}')), 'MCPV1 change: started_at is before the year 2000%', 'and one before 2000');
select alike(pg_temp.app_error(pg_temp.edit('0401', '{"duration_s": 600}')), 'MCPV1 change: that is faster than 145 s a km%',
  'a time no one runs for the distance the run has is refused');
select alike(pg_temp.app_error(pg_temp.edit('0401', '{"distance_m": 20000}')), 'MCPV1 change: that is faster than%',
  'and so is a distance no one covers in the time the run has');
select ok(pg_temp.app_error(pg_temp.edit('0401', '{"distance_m": 20000, "activity_type": "cycle"}')) is null,
  'the pace is judged for the activity the run would have');
delete from change_requests where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.edit('0401', '{"distance_m": 400}')), 'MCPV1 change: that is slower than 1 km an hour%', 'slower than 1 km an hour is refused');
select alike(pg_temp.app_error(pg_temp.edit('0401', '{"distance_m": 5000, "duration_s": 1800}')), 'MCPV1 change: nothing would change%',
  'and so are the figures the run already has');
delete from rate_limits where user_id = pg_temp.id('00a1');

-- ── 3. Overlap ──
insert into runs (id, user_id, started_at, distance_m, duration_s, source) values
  (pg_temp.id('0408'), pg_temp.id('00a1'), pg_temp.at(7, '07:00'), 5000, 1800, 'app'),
  (pg_temp.id('0409'), pg_temp.id('00a1'), pg_temp.at(5, '07:00'), 5000, 1800, 'strava');
select alike(pg_temp.refusal(pg_temp.edit('0401', jsonb_build_object('started_at', pg_temp.day(7) || 'T07:05:00Z'))),
  '%(run_id ' || pg_temp.id('0408') || ')%', 'a start that lands on another run is answered with that run');
select is(pg_temp.spent(), 1, 'and costs one of the day''s requests');
select ok(pg_temp.refusal(pg_temp.edit('0401', jsonb_build_object('started_at', pg_temp.day(5) || 'T07:05:00Z')))
            ~ 'a source a connected app cannot see' and
          pg_temp.refusal(pg_temp.edit('0401', jsonb_build_object('started_at', pg_temp.day(5) || 'T07:05:00Z'))) !~ pg_temp.id('0409')::text,
  'one that lands on an activity the app cannot read does not name it');
select is((select count(*)::int from change_requests where user_id = pg_temp.id('00a1')), 0, 'and neither asked anything');
insert into t select 'nudge', pg_temp.app(pg_temp.edit('0401', jsonb_build_object('started_at', pg_temp.day(6) || 'T07:05:00Z')));
select is((select v ->> 'status' from t where k = 'nudge'), 'waiting', 'a run does not overlap itself: its start can move five minutes');
delete from change_requests where user_id = pg_temp.id('00a1');
delete from rate_limits where user_id = pg_temp.id('00a1');

-- ── 4. Asking ──
insert into t select 'run0', pg_temp.run('0402');
insert into t select 'ask', pg_temp.app(pg_temp.edit('0402', '{"distance_m": 8000, "duration_s": 2700}'));
select is((select v - array['change_id', 'expires_at', 'started_at'] from t where k = 'ask'),
  jsonb_build_object('kind', 'run', 'run_id', pg_temp.id('0402'), 'action', 'edit',
    'fields', '["distance_m", "duration_s"]'::jsonb, 'status', 'waiting', 'repeated', false),
  'the app is told the run, the fields and that it is waiting');
select is(pg_temp.run('0402'), (select v from t where k = 'run0'), 'asking changes nothing');
select is((pg_temp.listed() -> 0) -> 'before', '{"distance_m": 3000.00, "duration_s": 1200}'::jsonb, 'the runner is shown the figures as they are');
select is((pg_temp.listed() -> 0) -> 'after', '{"distance_m": 8000, "duration_s": 2700}'::jsonb, 'and as they would be');
select is((select completed_run_id from plan_workouts where id = pg_temp.id('00f2')), null, 'the day''s 8 km workout is open: 3 km is not it');
select is((select completed_at from challenge_participants where challenge_id = pg_temp.id('0093')), null, 'and the 6 km challenge, which only this run is inside, is not reached');

-- ── 5. Approve and undo ──
select is(pg_temp.answer((select v from t where k = 'ask')), 'applied', 'the runner approves');
select is((select row(distance_m, duration_s, started_at = pg_temp.at(4, '07:00'))::text from runs where id = pg_temp.id('0402')), '(8000.00,2700,t)',
  'the run has the corrected distance and time, and the start it had');
select is((select completed_run_id from plan_workouts where id = pg_temp.id('00f2')), pg_temp.id('0402'), 'the plan tick follows');
select ok((select completed_at is not null from challenge_participants where challenge_id = pg_temp.id('0093')), 'and the challenge the distance now reaches is completed');
select is(pg_temp.undo((select v from t where k = 'ask')), 'undone', 'the runner undoes it');
select is(pg_temp.run('0402'), (select v from t where k = 'run0'), 'and the run is back exactly');
select is((select completed_run_id from plan_workouts where id = pg_temp.id('00f2')), null, 'with the workout open again');

select is((select best_time_s from personal_records where user_id = pg_temp.id('00a1') and distance = '5k'), 1800, 'the 5 km record is the typed run''s time');
insert into t select 'faster', pg_temp.app(pg_temp.edit('0401', '{"duration_s": 1500}'));
select is(pg_temp.answer((select v from t where k = 'faster')), 'applied', 'a corrected time is applied');
select is((select best_time_s from personal_records where user_id = pg_temp.id('00a1') and distance = '5k'), 1500, 'and the record follows');
select is(pg_temp.undo((select v from t where k = 'faster')), 'undone', 'undone');
select is((select best_time_s from personal_records where user_id = pg_temp.id('00a1') and distance = '5k'), 1800, 'the record is back');

-- ── 6. Changed meanwhile ──
insert into t select 'late', pg_temp.app(pg_temp.edit('0401', '{"distance_m": 5050}'));
select pg_temp.phone_later('0401', 'duration_s = 1750');
select is(pg_temp.answer((select v from t where k = 'late')), 'stale', 'a run changed on the phone since the app asked is refused');
select is((select row(distance_m, duration_s)::text from runs where id = pg_temp.id('0401')), '(5000.00,1750)', 'and what the phone wrote is not overwritten');

insert into t select 'moved', pg_temp.app(pg_temp.edit('0402', jsonb_build_object('started_at', pg_temp.day(13) || 'T07:00:00Z')));
select is((select v ->> 'status' from t where k = 'moved'), 'waiting', 'a start no activity is at can be asked for');
insert into runs (id, user_id, started_at, distance_m, duration_s, source) values
  (pg_temp.id('0410'), pg_temp.id('00a1'), pg_temp.at(13, '07:00'), 3000, 1200, 'app');
insert into t select 'run4', pg_temp.run('0402');
select is(pg_temp.answer((select v from t where k = 'moved')), 'stale', 'a run saved at that time since then makes the request stale when the runner approves');
select is(pg_temp.run('0402'), (select v from t where k = 'run4'), 'and the typed run stays where it was');
select is(pg_temp.answer((select v from t where k = 'moved')), 'not_found', 'the request is closed');

-- ── 7. Refused, expired, sent again ──
insert into t select 'run5', pg_temp.run('0402');
insert into t select 'no', pg_temp.app(pg_temp.edit('0402', '{"distance_m": 3100}', 'pgtap-fix-no'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner refuses a correction');
select is(pg_temp.answer((select v from t where k = 'no')), 'not_found', 'and a yes after the no finds nothing');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app(pg_temp.edit('0402', '{"distance_m": 3100}', 'pgtap-fix-no')) r),
  (select row(v ->> 'change_id', 'refused', 'true')::text from t where k = 'no'), 'the app sending it again is told it was refused and asks nothing new');
insert into t select 'old', pg_temp.app(pg_temp.edit('0402', '{"duration_s": 1300}', 'pgtap-fix-old'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
select is(pg_temp.answer((select v from t where k = 'old')), 'expired', 'a correction unanswered for a day is not applied');
select is(pg_temp.answer((select v from t where k = 'old'), false), 'expired', 'and a no comes too late as well');
select is(pg_temp.app(pg_temp.edit('0402', '{"duration_s": 1300}', 'pgtap-fix-old')) ->> 'status', 'expired', 'the app is told it expired');
select is(pg_temp.run('0402'), (select v from t where k = 'run5'), 'the run is exactly as it was');
select is((select string_agg(c.status, ' ' order by t.k collate "C") from t join change_requests c on c.id = (t.v ->> 'change_id')::uuid
            where t.k in ('no', 'old')),
  'refused waiting', 'and neither is recorded as a change the app made');

select * from finish();
rollback;
