-- Pins 20280217150000 (issue #1638, decisions § 3018): the repair counts by
-- default, takes a misfiled activity out of every total, keeps what people
-- added, and puts everything back.

begin;
select plan(22);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('1f000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'held@strava.local', '', now(), now());
insert into user_profiles (id, display_name) values ('1f000000-0000-0000-0000-0000000000a1', 'Held');
select tests.confirm_consent();
-- Only this runner's rows may decide the counts.
delete from runs where source = 'strava';

select is(private.strava_sport_kind('Ride'), 'ride', 'a ride');
select is(private.strava_sport_kind('E-Bike Ride'), 'ride', 'spaces and dashes do not matter');
select is(private.strava_sport_kind('Radfahrt'), 'ride', 'nor does the account language');
select is(private.strava_sport_kind('Trail Run'), 'run', 'a trail run is a run');
select is(private.strava_sport_kind('Something New'), null, 'an unknown name is nobody''s guess');

insert into gear (id, owner_id, kind, name) values
  ('1f000000-0000-0000-0000-0000000000b1', '1f000000-0000-0000-0000-0000000000a1', 'shoe', 'Pair');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, fastest_5k_s, metadata) values
  ('1f000000-0000-0000-0000-00000000f001', '1f000000-0000-0000-0000-0000000000a1', '2019-05-05 07:00+00', 4320, 42200, 'strava', 'strava:1', 512,
   '{"imported_from":"strava","strava_activity_type":"Ride","title":"Sunday"}'),
  ('1f000000-0000-0000-0000-00000000f002', '1f000000-0000-0000-0000-0000000000a1', '2019-05-06 07:00+00', 3600, 0, 'strava', 'strava:2', null,
   '{"imported_from":"strava","strava_activity_type":"Yoga"}'),
  ('1f000000-0000-0000-0000-00000000f003', '1f000000-0000-0000-0000-0000000000a1', '2019-05-07 07:00+00', 3600, 30000, 'strava', 'strava:3', null,
   '{"imported_from":"strava","strava_activity_type":"Ride"}'),
  ('1f000000-0000-0000-0000-00000000f004', '1f000000-0000-0000-0000-0000000000a1', '2019-05-08 07:00+00', 1500, 5000, 'strava', 'strava:4', null,
   '{"imported_from":"strava","strava_activity_type":"Trail Run"}'),
  ('1f000000-0000-0000-0000-00000000f005', '1f000000-0000-0000-0000-0000000000a1', '2019-05-09 07:00+00', 1500, 5000, 'strava', 'strava:5', null,
   '{"imported_from":"strava","strava_activity_type":"Something New"}');
insert into run_gear values ('1f000000-0000-0000-0000-00000000f001', '1f000000-0000-0000-0000-0000000000b1');
insert into run_comments (run_id, author_id, body)
values ('1f000000-0000-0000-0000-00000000f003', '1f000000-0000-0000-0000-0000000000a1', 'what a day');

create temp table before_runs as select to_jsonb(r) - 'updated_at' as run from runs r where id = '1f000000-0000-0000-0000-00000000f001';

create temp table result as select private.hold_misfiled_strava_activities() as r;
select is((select r ->> 'dry_run' from result), 'true', 'it counts by default');
select is((select r ->> 'activities' from result), '2', 'a ride and a yoga session');
select is((select r -> 'by_kind' from result), '{"ride": 1, "yoga": 1}'::jsonb, 'by kind');
select is((select r ->> 'left_with_something_attached' from result), '1', 'a ride someone commented on is left');
select is((select r ->> 'left_with_an_unknown_sport' from result), '1', 'and so is an unknown sport');
select is((select count(*)::int from runs where user_id = '1f000000-0000-0000-0000-0000000000a1'), 5, 'and nothing has moved');
select is((select best_time_s from personal_records where user_id = '1f000000-0000-0000-0000-0000000000a1' and distance = '5k'), 512,
  'the ride holds the 5K best');

select is((private.hold_misfiled_strava_activities(true) ->> 'distance_badges_taken_back')::int > 0, true, 'applied, the ride''s distance badges go');
select is((select count(*)::int from runs where user_id = '1f000000-0000-0000-0000-0000000000a1'), 3, 'two activities leave the history');
select is((select best_time_s from personal_records where user_id = '1f000000-0000-0000-0000-0000000000a1' and distance = '5k'), 1500,
  'and the best is the runner''s own');
select is((select count(*)::int from run_comments where run_id = '1f000000-0000-0000-0000-00000000f003'), 1, 'no comment is lost');
select is((private.hold_misfiled_strava_activities(true) ->> 'activities')::int, 0, 'running it again moves nothing');

select is(private.restore_held_strava_activities('1f000000-0000-0000-0000-0000000000a1', 'ride') ->> 'restored', '1', 'one kind can come back');
select is((select to_jsonb(r) - 'updated_at' from runs r where id = '1f000000-0000-0000-0000-00000000f001'),
  (select run from before_runs), 'exactly as it was, under its own id');
select is((select count(*)::int from run_gear where run_id = '1f000000-0000-0000-0000-00000000f001'), 1, 'with its shoe');
select is(private.restore_held_strava_activities() ->> 'still_held', '0', 'and then the rest');
select ok(
  not has_function_privilege('service_role', 'private.hold_misfiled_strava_activities(boolean, integer)', 'execute')
  and not has_function_privilege('authenticated', 'private.hold_misfiled_strava_activities(boolean, integer)', 'execute')
  and not has_table_privilege('authenticated', 'private.held_strava_activities', 'select'),
  'only an operator can run it or read what is held');

select * from finish();
rollback;
