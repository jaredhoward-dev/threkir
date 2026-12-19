-- Pins 20280224100300 (issue #1638, decisions § 3018): a phone's copy of a
-- held activity cannot come back into runs under its id, and the restore
-- still can.

begin;
select plan(5);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('1f000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'skip@held.local', '', now(), now());
insert into user_profiles (id, display_name) values ('1f000000-0000-0000-0000-0000000000c1', 'Skip');
select tests.confirm_consent();
delete from runs where source = 'strava';

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  ('1f000000-0000-0000-0000-00000000e001', '1f000000-0000-0000-0000-0000000000c1', '2019-05-05 07:00+00', 4320, 42200, 'strava', 'strava:91',
   '{"imported_from":"strava","strava_activity_type":"Ride","title":"Sunday"}');
select lives_ok(
  $$ select private.hold_misfiled_strava_activities(true) $$,
  'the ride is held'
);

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  ('1f000000-0000-0000-0000-00000000e001', '1f000000-0000-0000-0000-0000000000c1', '2019-05-05 07:00+00', 4320, 42200, 'strava', 'strava:91',
   '{"imported_from":"strava","strava_activity_type":"Ride","title":"Edited on the phone"}');
select is((select count(*)::int from runs where id = '1f000000-0000-0000-0000-00000000e001'), 0,
  'the phone''s edited copy is skipped, not stored');
select is((select count(*)::int from private.held_strava_activities where run_id = '1f000000-0000-0000-0000-00000000e001'), 1,
  'and the ride stays held');

select is(private.restore_held_strava_activities('1f000000-0000-0000-0000-0000000000c1') ->> 'restored', '1',
  'the restore still puts it back');
select is((select metadata ->> 'title' from runs where id = '1f000000-0000-0000-0000-00000000e001'), 'Sunday',
  'as it was held');

select * from finish();
rollback;
