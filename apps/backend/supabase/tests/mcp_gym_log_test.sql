-- Pins migration 20280422105000 (issue #1684 P2.1, P2.2; decisions § 3201): a
-- connected app logs a gym workout and takes back one it logged.
--
--   1. A logged workout gives the same totals, sets, lift records and
--      activities summary (what training load and the lists read) as the same
--      workout typed into the app by another runner, in kg and from pounds.
--   2. It is private whatever the runner's run default says, carries the
--      routine link and that routine's title, and appears in list_gym_workouts.
--   3. A repeated request_id returns the first workout and spends nothing; the
--      same id with other content is refused.
--   4. Each payload rule is refused under MCPV1 and leaves nothing behind.
--   5. An overlap with a workout, with one that has no length and with a
--      session in progress is refused; another runner's workout is not one.
--   6. The undo removes only a workout an app logged for this runner, not one
--      shared or edited since, and leaves totals and records as they were.
--   7. The daily cap, the switch off and a revoked connection refuse.
--   8. Only mcp_connector and service_role may call the two functions.
begin;
select plan(72);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

-- A: connected. B: types the same workout in the app.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3b200000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpgymlog.local', '', now(), now()),
  ('3b200000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpgymlog.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_gym_log_write', true), ('mcp_gym_write', false)
  on conflict (name) do update set enabled = excluded.enabled;

insert into user_settings (user_id, prefs)
values ('3b200000-0000-4000-8000-0000000000a1', '{"privacy_default": "public"}')
  on conflict (user_id) do update set prefs = excluded.prefs;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3b200000-0000-4000-8000-00000000005a', '3b200000-0000-4000-8000-0000000000a1', now(), now());

insert into gym_routines (id, author_id, title, exercise_count) values
  ('3b200000-0000-4000-8000-000000000201', '3b200000-0000-4000-8000-0000000000a1', 'Lower body', 0),
  ('3b200000-0000-4000-8000-000000000202', '3b200000-0000-4000-8000-0000000000b2', 'Not mine', 0);

create temporary table ids (k text primary key, v uuid) on commit drop;
grant all on ids to mcp_connector, authenticated;
create temporary table told (k text primary key, v text[]) on commit drop;
grant all on told to mcp_connector;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"3b200000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3b200000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'revoked' then '{"sub":"3b200000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3b200000-0000-4000-8000-0000000000ff","client_id":"c1"}'
    when 'a' then '{"sub":"3b200000-0000-4000-8000-0000000000a1","role":"authenticated"}'
    when 'b' then '{"sub":"3b200000-0000-4000-8000-0000000000b2","role":"authenticated"}'
  end, true);
$$;

-- `p_over` replaces top-level fields of a workout every rule accepts.
create function pg_temp.workout(p_request text, p_over jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object(
    'request_id', p_request, 'started_at', '2024-03-04T18:00:00Z', 'duration_s', 3600, 'unit', 'kg',
    'exercises', '[{"name": "Row", "sets": [{"reps": 8, "load": 40}]}]'::jsonb) || p_over;
$$;

-- The records with no date, which the two runners need not share.
create function pg_temp.records() returns jsonb language sql as $$
  select coalesce(jsonb_agg(to_jsonb(r) - 'last_performed_at' order by r.exercise_name), '[]') from public.gym_exercise_records() r;
$$;

create function pg_temp.sets_of(p_workout uuid) returns jsonb language sql as $$
  select jsonb_agg(to_jsonb(s) - 'id' - 'workout_id' order by s.set_index) from public.gym_sets s where s.workout_id = p_workout;
$$;

create function pg_temp.workouts_of_a() returns integer language sql as $$
  select count(*)::integer from public.gym_workouts where user_id = '3b200000-0000-4000-8000-0000000000a1';
$$;

-- The keys of `ids` whose workout the calling app is told it can take back.
create function pg_temp.undoable() returns text[] language sql as $$
  select coalesce(array_agg(i.k order by i.k), '{}')
    from mcp_undoable_gym_workouts(array(select v from ids union all select '3b200000-0000-4000-8000-000000000111'::uuid)) u
    left join ids i on i.v = u.workout_id;
$$;

grant usage on schema extensions to mcp_connector;

-- ── 1. The same workout, logged by an app and typed in the app ──
select pg_temp.act_as('app');
set local role mcp_connector;
select lives_ok($$ insert into ids select 'lb', id from mcp_log_gym_workout('{
  "request_id": "pgtap-glog-0001", "started_at": "2024-03-01T18:00:00Z", "duration_s": 3000, "unit": "lb",
  "exercises": [
    {"name": "Back squat", "sets": [{"set_type": "warmup", "reps": 10, "load": 45}, {"reps": 5, "load": 135, "rpe": 8}, {"reps": 5, "load": 185.5, "rpe": 9.5}]},
    {"name": "Plank", "sets": [{"duration_s": 60}]},
    {"name": "Pull-up", "sets": [{"set_type": "amrap", "reps": 12}]}]}') $$, 'a workout in pounds is logged');
select lives_ok($$ insert into ids select 'kg', id from mcp_log_gym_workout('{
  "request_id": "pgtap-glog-0002", "started_at": "2024-03-02T18:00:00+01:00", "duration_s": 2700, "unit": "kg",
  "routine_id": "3b200000-0000-4000-8000-000000000201",
  "exercises": [{"name": "Back squat", "sets": [{"reps": 3, "load": 92.5}]}]}') $$, 'a workout in kg from a routine is logged');
reset role;

select pg_temp.act_as('b');
set local role authenticated;
insert into gym_workouts (id, user_id, started_at, duration_s) values
  ('3b200000-0000-4000-8000-000000000101', '3b200000-0000-4000-8000-0000000000b2', '2024-03-01T18:00:00Z', 3000),
  ('3b200000-0000-4000-8000-000000000102', '3b200000-0000-4000-8000-0000000000b2', '2024-03-02T17:00:00Z', 2700);
-- As the app's editor sends them: pounds divided by its 2.2046226218, and the
-- catalogue entry its name matches.
insert into gym_sets (workout_id, set_index, exercise_name, exercise_id, set_type, reps, weight_kg, rpe, duration_s)
select w, i, n, (select x.id from exercises x where x.name_key = normalise_exercise_name(n) and x.author_id is null), t, r, kg, e, d
  from (values
    ('3b200000-0000-4000-8000-000000000101'::uuid, 0, 'Back squat', 'warmup', 10, 45 / 2.2046226218, null::numeric, null::integer),
    ('3b200000-0000-4000-8000-000000000101', 1, 'Back squat', 'working', 5, 135 / 2.2046226218, 8, null),
    ('3b200000-0000-4000-8000-000000000101', 2, 'Back squat', 'working', 5, 185.5 / 2.2046226218, 9.5, null),
    ('3b200000-0000-4000-8000-000000000101', 3, 'Plank', 'working', null, null, null, 60),
    ('3b200000-0000-4000-8000-000000000101', 4, 'Pull-up', 'amrap', 12, null, null, null),
    ('3b200000-0000-4000-8000-000000000102', 0, 'Back squat', 'working', 3, 92.5, null, null)
  ) as v(w, i, n, t, r, kg, e, d);
create temporary table typed on commit drop as
  select pg_temp.records() as records,
         (select jsonb_agg(a.summary - 'title' order by a.started_at) from activities a
           where a.kind = 'lift' and a.user_id = '3b200000-0000-4000-8000-0000000000b2') as activities;
reset role;
select pg_temp.act_as('a');
set local role authenticated;
create temporary table logged on commit drop as
  select pg_temp.records() as records,
         (select jsonb_agg(a.summary - 'title' order by a.started_at) from activities a
           where a.kind = 'lift' and a.user_id = '3b200000-0000-4000-8000-0000000000a1') as activities;
reset role;

select is((select weight_kg from gym_sets where workout_id = (select v from ids where k = 'lb') and set_index = 1),
  61.23::numeric(7,2), '135 lb is stored as 61.23 kg');
select is(pg_temp.sets_of((select v from ids where k = 'lb')), pg_temp.sets_of('3b200000-0000-4000-8000-000000000101'),
  'every set logged in pounds is the row the app''s editor writes');
select is(pg_temp.sets_of((select v from ids where k = 'kg')), pg_temp.sets_of('3b200000-0000-4000-8000-000000000102'),
  'and every set logged in kg');
select is((select row(set_count, volume_kg, duration_s)::text from gym_workouts where id = (select v from ids where k = 'lb')),
  (select row(set_count, volume_kg, duration_s)::text from gym_workouts where id = '3b200000-0000-4000-8000-000000000101'),
  'set count, volume and length match the typed workout');
select cmp_ok((select volume_kg from gym_workouts where id = (select v from ids where k = 'lb')), '>', 0::numeric,
  'the volume is a real figure');
select is(jsonb_array_length((select records from logged)), 1, 'the lift has a record');
select is((select records from logged), (select records from typed), 'lift records match the typed workouts');
select is(jsonb_array_length((select activities from logged)), 2, 'both workouts are in the activities list');
select is((select activities from logged), (select activities from typed), 'and their summaries match the typed ones');

-- ── 2. Private, linked, listed ──
select is((select count(*)::integer from gym_workouts
            where id in (select v from ids) and not is_public), 2, 'private, though new runs default to public');
select is((select metadata from gym_workouts where id = (select v from ids where k = 'kg')),
  '{"routine_id": "3b200000-0000-4000-8000-000000000201"}'::jsonb, 'the routine it followed is linked');
select is((select title from gym_workouts where id = (select v from ids where k = 'kg')), 'Lower body',
  'and gives the workout its title');
select is((select title from gym_workouts where id = (select v from ids where k = 'lb')), null, 'no routine, no title');
select pg_temp.act_as('app');
set local role mcp_connector;
select is((select count(*)::integer from mcp_gym_workouts('2024-03-01', '2024-03-03')), 2, 'list_gym_workouts reads both back');
select ok((select bool_and(logged_by_connected_app) from mcp_gym_workouts('2024-03-01', '2024-03-03')), 'and says a connected app logged them');

-- ── 3. Retry ──
select is((select row(id, repeated)::text from mcp_log_gym_workout('{
  "request_id": "pgtap-glog-0002", "started_at": "2024-03-02T18:00:00+01:00", "duration_s": 2700, "unit": "kg",
  "routine_id": "3b200000-0000-4000-8000-000000000201",
  "exercises": [{"name": "Back squat", "sets": [{"reps": 3, "load": 92.5}]}]}')),
  (select row(v, true)::text from ids where k = 'kg'), 'a repeated request_id returns the first workout');
reset role;
select is(pg_temp.workouts_of_a(), 2, 'and logs nothing new');
select is((select count from rate_limits where user_id = '3b200000-0000-4000-8000-0000000000a1' and bucket = 'mcp_gym_workout_create_day'),
  2, 'and spends nothing');
set local role mcp_connector;
select throws_ok($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0002')) $$,
  'MCPV1', 'this request_id already logged a different workout; send a new request_id for a new workout',
  'the same request_id with other content is refused');

-- ── 4. Payload rules ──
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010') - 'request_id') $$,
  'request_id is required%', 'a log without request_id is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010') - 'duration_s') $$,
  'workout: duration_s is required%', 'a log without a length is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"started_at": "2024-03-04T18:00:00"}')) $$,
  'workout: started_at must be a date and time with its offset%', 'a start with no offset is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', jsonb_build_object('started_at', to_char(now() at time zone 'UTC' - interval '10 minutes', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))) $$,
  'workout: it would end in the future%', 'a workout that has not ended is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"started_at": "1999-12-31T18:00:00Z"}')) $$,
  'workout: started_at is before the year 2000%', 'a start before 2000 is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"unit": "stone"}')) $$,
  'workout: unit must be "kg" or "lb"%', 'a unit other than kg or lb is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"is_public": true}')) $$,
  'workout: unknown field "is_public"%', 'visibility cannot be sent');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"routine_id": "3b200000-0000-4000-8000-000000000202"}')) $$,
  'workout: the runner has no gym routine with that routine_id%', 'another runner''s routine is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"exercises": []}')) $$,
  'workout: exercises must be a list of 1 to 30%', 'a workout with no exercise is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"exercises": [{"name": "Squat 60 kg", "sets": [{"reps": 5}]}]}')) $$,
  'exercise 1: "Squat 60 kg" carries a load in its text%', 'a load in an exercise name is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"exercises": [{"name": "Row", "sets": [{"reps": 8, "weight_kg": 40}]}]}')) $$,
  'exercise 1, set 1: unknown field "weight_kg"%', 'an unknown field is refused by name');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"exercises": [{"name": "Row", "sets": [{"reps": 8, "load": 1001}]}]}')) $$,
  'exercise 1, set 1: load must be a number from 0 to 1000', 'an impossible load is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0010', '{"exercises": [{"name": "Row", "sets": [{"reps": 8, "load": 40}]}, {"name": "Curl", "sets": [{"reps": 8}, {"load": 10}]}]}')) $$,
  'exercise 2, set 2: give the reps done%', 'a set with neither reps nor time is refused');
reset role;
select is(pg_temp.workouts_of_a(), 2, 'no refused log left a workout behind, the ones refused at a later set included');
select is((select count from rate_limits where user_id = '3b200000-0000-4000-8000-0000000000a1' and bucket = 'mcp_gym_workout_create_day'),
  2, 'or spent one of the day''s logs');

-- ── 5. Overlap ──
insert into gym_workouts (id, user_id, started_at, duration_s, metadata) values
  ('3b200000-0000-4000-8000-000000000111', '3b200000-0000-4000-8000-0000000000a1', '2024-03-05T18:00:00Z', 3600, '{}'),
  ('3b200000-0000-4000-8000-000000000112', '3b200000-0000-4000-8000-0000000000a1', '2024-03-06T19:05:00Z', null, '{}'),
  ('3b200000-0000-4000-8000-000000000113', '3b200000-0000-4000-8000-0000000000a1', '2024-03-07T18:00:00Z', 600,
   '{"gym_session_draft": {"saved_at": "2024-03-07T18:10:00Z", "results": []}}'),
  ('3b200000-0000-4000-8000-000000000114', '3b200000-0000-4000-8000-0000000000b2', '2024-03-08T18:00:00Z', 3600, '{}');
set local role mcp_connector;
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0020', '{"started_at": "2024-03-05T18:20:00Z"}')) $$,
  'a workout is already logged at that time (workout_id 3b200000-0000-4000-8000-000000000111)%', 'an overlap with a logged workout is refused');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0020', '{"started_at": "2024-03-06T18:00:00Z"}')) $$,
  'a workout is already logged at that time (workout_id 3b200000-0000-4000-8000-000000000112)%',
  'so is one typed in the app with no length, saved just after it ended');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0020', '{"started_at": "2024-03-07T18:00:00Z"}')) $$,
  'a gym session the runner has not finished%', 'and a session still in progress');
select lives_ok($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0021', '{"started_at": "2024-03-05T07:00:00Z"}')) $$,
  'a second workout the same day is logged');
select lives_ok($$ insert into ids select 'other-day', id from mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0022', '{"started_at": "2024-03-08T18:00:00Z"}')) $$,
  'another runner''s workout at that time is no overlap');

-- ── 6. Undo ──
reset role;
select pg_temp.act_as('a');
set local role authenticated;
create temporary table before_undo on commit drop as
  select pg_temp.records() as records, pg_temp.workouts_of_a() as workouts,
         (select sum(volume_kg) from gym_workouts where user_id = '3b200000-0000-4000-8000-0000000000a1') as volume;
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select lives_ok($$ insert into ids select 'undo', id from mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0030',
  '{"started_at": "2024-03-10T18:00:00Z", "exercises": [{"name": "Deadlift", "sets": [{"reps": 1, "load": 200}]}, {"name": "Row", "sets": [{"reps": 8, "load": 90}]}]}')) $$,
  'a workout with two new records is logged');
reset role;
select pg_temp.act_as('a');
set local role authenticated;
select isnt(pg_temp.records(), (select records from before_undo), 'its records show');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select is(pg_temp.undoable(), array['kg', 'lb', 'other-day', 'undo'],
  'the app is told it can take back every workout it logged, and not one the runner typed');
select is((select id from mcp_undo_gym_workout((select v from ids where k = 'undo'))), (select v from ids where k = 'undo'),
  'the undo removes it');
reset role;
select pg_temp.act_as('a');
set local role authenticated;
select is(pg_temp.records(), (select records from before_undo), 'the records are what they were');
select is((select row(count(*)::integer, sum(volume_kg))::text from gym_workouts where user_id = '3b200000-0000-4000-8000-0000000000a1'),
  (select row(workouts, volume)::text from before_undo), 'and so are the workout count and the total volume');
reset role;
select is((select count(*)::integer from gym_sets where workout_id = (select v from ids where k = 'undo')), 0, 'no set is left');
select pg_temp.act_as('app');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'undo')) $$, 'MCPN1', null, 'a second undo finds nothing');
select throws_like($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0030',
  '{"started_at": "2024-03-10T18:00:00Z", "exercises": [{"name": "Deadlift", "sets": [{"reps": 1, "load": 200}]}, {"name": "Row", "sets": [{"reps": 8, "load": 90}]}]}')) $$,
  'the workout this request_id logged has since been removed%', 'a late retry does not bring it back');
select throws_ok($$ select mcp_undo_gym_workout('3b200000-0000-4000-8000-000000000111') $$, 'MCPN1', null,
  'a workout the runner logged cannot be removed');
select throws_ok($$ select mcp_undo_gym_workout('3b200000-0000-4000-8000-000000000101') $$, 'MCPN1', null,
  'another runner''s workout reads as not found');

-- Another app the runner connected, then a workout with no app on record.
insert into ids select 'mine', id from mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0031', '{"started_at": "2024-03-12T18:00:00Z"}'));
reset role;
select set_config('request.jwt.claims', jsonb_set(current_setting('request.jwt.claims')::jsonb, '{client_id}', '"c2"')::text, true);
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'mine')) $$, 'MCPN1',
  'This app logged no gym workout with that id, or it is removed already. A connected app can remove only a workout it logged itself; the runner deletes others in Threkir.',
  'another connected app''s workout is refused');
insert into ids select 'by-c2', id from mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0033', '{"started_at": "2024-03-16T18:00:00Z"}'));
select is(pg_temp.undoable(), array['by-c2'], 'and that app is told only of the one it logged');
reset role;
select pg_temp.act_as('app');
update private.mcp_gym_workout_requests set client_id = null where request_id = 'pgtap-glog-0031';
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'mine')) $$, 'MCPN1', null,
  'and so is one with no app on record');
reset role;
select is((select count(*)::integer from gym_workouts where id = (select v from ids where k = 'mine')), 1, 'the workout is still there');

-- Deleted and restored by the runner, with nothing else changed.
update private.feature_flags set enabled = true where name = 'recently_deleted';
insert into private.feature_flags (name, enabled) values ('recently_deleted', true) on conflict (name) do nothing;
set local role mcp_connector;
insert into ids select 'kept', id from mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0032', '{"started_at": "2024-03-14T18:00:00Z"}'));
reset role;
select pg_temp.act_as('a');
set local role authenticated;
select is(move_to_trash('gym_workout', (select v from ids where k = 'kept')), 'moved', 'the runner deletes a workout the app logged and never touched');
select is(restore_deleted_item('gym_workout', (select v from ids where k = 'kept')), 'restored', 'and restores it');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'kept')) $$, 'MCPP1',
  'The runner restored this workout from Recently deleted, so it stays. You can ask the runner to approve deleting it with request_gym_workout_delete, or request_session_delete for a follow-along session, if those tools are offered; otherwise they can do it in Threkir.',
  'so the app''s undo is refused, as for a run');
reset role;
select is((select count(*)::integer from gym_workouts where id = (select v from ids where k = 'kept')), 1, 'and the workout stays');
update private.feature_flags set enabled = false where name = 'recently_deleted';

-- The runner corrects one set, as the app does: the workout row, then its sets.
reset role;
select pg_temp.act_as('a');
set local role authenticated;
update gym_workouts set last_modified_at = now() + interval '1 second' where id = (select v from ids where k = 'kg');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'kg')) $$, 'MCPP1', null,
  'an edit whose sets have not arrived yet is already an edit');
reset role;
update gym_sets set reps = 4 where workout_id = (select v from ids where k = 'lb') and set_index = 1;
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'lb')) $$, 'MCPP1',
  'This workout was edited since this app logged it, so removing it would lose the runner''s changes; the runner can delete it in Threkir.',
  'a workout the runner edited is not removed');
reset role;
update gym_workouts set is_public = true where id = (select v from ids where k = 'other-day');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'other-day')) $$, 'MCPP1',
  'The runner has shared this workout, so a connected app cannot remove it; the runner can delete it in Threkir.',
  'nor one the runner has shared');
reset role;
set local role mcp_connector;
insert into ids select 'untouched', id from mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0034', '{"started_at": "2024-03-18T18:00:00Z"}'));
insert into told select 'on', pg_temp.undoable();
reset role;
select is((select count(*)::integer from gym_workouts where id in (select v from ids where k in ('kg', 'lb', 'other-day'))), 3,
  'all three are still there');

-- ── 7. Cap, switch, revoked connection ──
update rate_limits set count = 30
 where user_id = '3b200000-0000-4000-8000-0000000000a1' and bucket = 'mcp_gym_workout_create_day';
set local role mcp_connector;
select throws_ok($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0040')) $$, 'MCPL1', null, 'the 31st log of a day is refused');
reset role;
update private.feature_flags set enabled = (name = 'mcp_gym_write') where name in ('mcp_gym_log_write', 'mcp_gym_write');
set local role mcp_connector;
select is((select row(f -> 'gym_log_write', f -> 'gym_write')::text from mcp_tool_flags() f), '(false,true)',
  'its switch is its own: routine writes on do not turn it on');
select throws_ok($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0041')) $$, 'MCPF1',
  'Logging gym workouts from a connected app is not switched on.', 'the switch off refuses a log');
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'kg')) $$, 'MCPF1', null, 'and an undo');
insert into told select 'switched off', pg_temp.undoable();
reset role;
update private.feature_flags set enabled = true where name = 'mcp_gym_log_write';
select pg_temp.act_as('revoked');
set local role mcp_connector;
select throws_ok($$ select mcp_log_gym_workout(pg_temp.workout('pgtap-glog-0042')) $$, 'MCPF1',
  'Access to Threkir was revoked or has expired; reconnect the connector.', 'a revoked connection cannot log');
select throws_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'kg')) $$, 'MCPF1', null, 'or undo');
insert into told select 'disconnected', pg_temp.undoable();
reset role;
select is((select jsonb_object_agg(k, v) from told), '{"on": ["untouched"], "switched off": [], "disconnected": []}'::jsonb,
  'of every workout here, the app is told it can take back only the untouched one, and only while an undo would be let through');

-- ── 8. Grants ──
reset role;
select is(
  array(select f || ' ' || r
          from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r,
               unnest(array['public.mcp_log_gym_workout(jsonb)', 'public.mcp_undo_gym_workout(uuid)', 'public.mcp_undoable_gym_workouts(uuid[])']) f
         where has_function_privilege(r, f, 'execute') order by 1),
  array['public.mcp_log_gym_workout(jsonb) mcp_connector', 'public.mcp_log_gym_workout(jsonb) service_role',
        'public.mcp_undo_gym_workout(uuid) mcp_connector', 'public.mcp_undo_gym_workout(uuid) service_role',
        'public.mcp_undoable_gym_workouts(uuid[]) mcp_connector', 'public.mcp_undoable_gym_workouts(uuid[]) service_role'],
  'only the connector and the service role may call them');

select * from finish();
rollback;
