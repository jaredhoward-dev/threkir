-- Pins 20280520100000 (issue #1638, decisions § 3241): the hold moves no more
-- than its limit a call, whole runners first, and counts `remaining` down to
-- zero; the indoor repair drops the road distance of a run it marks, and of a
-- Strava run already marked indoor, under the same limit; a dry run of either
-- writes nothing whatever its limit.

begin;
select plan(40);

-- Staged before the runs, so the rewrite trigger on storage.objects has no
-- run to act on.
insert into storage.objects (bucket_id, name, version) values
  ('runs', '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e001.json.gz', 'v1'),
  ('runs', '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e003.json.gz', 'v3'),
  ('runs', '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e004.json.gz', 'v4'),
  ('runs', '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e005.json.gz', 'v5');

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('3c000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'caps-one@strava.local', '', now(), now()),
  ('3c000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'caps-two@strava.local', '', now(), now());
insert into user_profiles (id, display_name) values
  ('3c000000-0000-0000-0000-0000000000a1', 'Caps One'),
  ('3c000000-0000-0000-0000-0000000000a2', 'Caps Two');
select tests.confirm_consent();
-- Only these runners' rows may decide the counts.
delete from runs where source = 'strava';

-- ── the indoor repair and the road distance ───────────────────────────────

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, track_url, metadata) values
  ('3c000000-0000-0000-0000-00000000e001', '3c000000-0000-0000-0000-0000000000a1', '2021-02-01 07:00+00', 3000, 10000, 'strava', 'strava:201',
   '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e001.json.gz',
   '{"imported_from":"strava","strava_activity_type":"Run","import_provenance":"trainer","title":"Belt","distance_map_matched_m":9950.5,"distance_map_matched_track_version":"v1","distance_recorded_m":10100,"distance_estimator":"kalman_v2","distance_recomputed_at":"2026-10-08T12:00:00Z"}'),
  ('3c000000-0000-0000-0000-00000000e002', '3c000000-0000-0000-0000-0000000000a1', '2021-02-02 07:00+00', 1500, 5000, 'strava', 'strava:202',
   null,
   '{"imported_from":"strava","strava_activity_type":"Virtual Run","title":"Club night"}'),
  ('3c000000-0000-0000-0000-00000000e003', '3c000000-0000-0000-0000-0000000000a1', '2021-02-03 07:00+00', 1500, 5000, 'strava', 'strava:203',
   '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e003.json.gz',
   '{"imported_from":"strava","strava_activity_type":"Run","indoor":true,"title":"Marked before","distance_map_matched_m":4980.0,"distance_map_matched_track_version":"v3"}'),
  ('3c000000-0000-0000-0000-00000000e004', '3c000000-0000-0000-0000-0000000000a1', '2021-02-04 07:00+00', 1500, 5000, 'strava', 'strava:204',
   '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e004.json.gz',
   '{"imported_from":"strava","strava_activity_type":"Run","import_provenance":"trainer","indoor":false,"distance_map_matched_m":4970.0,"distance_map_matched_track_version":"v4"}'),
  ('3c000000-0000-0000-0000-00000000e005', '3c000000-0000-0000-0000-0000000000a1', '2021-02-05 07:00+00', 1500, 5000, 'strava', 'strava:205',
   '3c000000-0000-0000-0000-0000000000a1/3c000000-0000-0000-0000-00000000e005.json.gz',
   '{"imported_from":"strava","strava_activity_type":"Run","import_provenance":"recorded","distance_map_matched_m":4960.0,"distance_map_matched_track_version":"v5"}');

select is(
  (select count(*)::int from runs
    where user_id = '3c000000-0000-0000-0000-0000000000a1' and metadata ? 'distance_map_matched_m'),
  4, 'four stored runs carry a road distance');

create temp table indoor_before as
  select r.id, r.metadata, to_jsonb(r) as whole from runs r where r.user_id = '3c000000-0000-0000-0000-0000000000a1';

create temp table indoor_counted as select private.mark_stored_strava_runs_indoor(false, 1) as r;
select is((select r ->> 'runs' from indoor_counted), '2', 'two runs to mark');
select is((select r ->> 'indoor_with_road_distance' from indoor_counted), '1',
  'and one already marked that still carries a road distance');
select is((select r ->> 'left_with_another_answer' from indoor_counted), '1', 'the run answered not indoor is left');
select is((select r ? 'remaining' from indoor_counted), false, 'a dry run has moved nothing to count down from');
select is(
  (select count(*)::int from runs r join indoor_before b on b.id = r.id where to_jsonb(r) = b.whole),
  5, 'and has written nothing, whatever its limit');

create temp table indoor_first as select private.mark_stored_strava_runs_indoor(true, 1) as r;
select is(
  (select (r ->> 'marked') || ':' || (r ->> 'road_distances_cleared') || ':' || (r ->> 'remaining') from indoor_first),
  '1:1:2', 'the first pass marks one run, clears its road distance and leaves two');
select is(
  (select metadata ?| array['distance_map_matched_m', 'distance_map_matched_track_version']
     from runs where id = '3c000000-0000-0000-0000-00000000e001'),
  false, 'the marked run has no road distance or track version left');
select is(
  (select metadata -> 'indoor' from runs where id = '3c000000-0000-0000-0000-00000000e001'),
  'true'::jsonb, 'and is indoor');
select is(
  (select r.metadata - 'indoor' - 'import_provenance_by' from runs r where r.id = '3c000000-0000-0000-0000-00000000e001'),
  (select b.metadata - 'distance_map_matched_m' - 'distance_map_matched_track_version' - 'import_provenance_by'
     from indoor_before b where b.id = '3c000000-0000-0000-0000-00000000e001'),
  'with the rest of its metadata, the recompute keys included, as it was');

create temp table indoor_second as select private.mark_stored_strava_runs_indoor(true, 1) as r;
select is(
  (select (r ->> 'marked') || ':' || (r ->> 'road_distances_cleared') || ':' || (r ->> 'remaining') from indoor_second),
  '1:0:1', 'the second marks the virtual run, which had none to clear');

create temp table indoor_third as select private.mark_stored_strava_runs_indoor(true) as r;
select is(
  (select (r ->> 'marked') || ':' || (r ->> 'road_distances_cleared') || ':' || (r ->> 'remaining') from indoor_third),
  '0:1:0', 'the third clears the run marked before and nothing remains');
select is(
  (select (metadata -> 'indoor')::text || ':' || (metadata ? 'distance_map_matched_m')::text
     from runs where id = '3c000000-0000-0000-0000-00000000e003'),
  'true:false', 'that run is still indoor, without the figure');

create temp table indoor_fourth as select private.mark_stored_strava_runs_indoor(true) as r;
select is(
  (select (r ->> 'runs') || ':' || (r ->> 'indoor_with_road_distance') || ':' || (r ->> 'marked') || ':'
          || (r ->> 'road_distances_cleared') || ':' || (r ->> 'remaining') from indoor_fourth),
  '0:0:0:0:0', 'a further pass finds nothing and writes nothing');
select is(
  (select count(*)::int from runs r join indoor_before b on b.id = r.id
    where to_jsonb(r) = b.whole
      and r.id in ('3c000000-0000-0000-0000-00000000e004', '3c000000-0000-0000-0000-00000000e005')),
  2, 'the run answered not indoor and the outdoor run keep their road distance, untouched');

-- ── the hold and its limit ────────────────────────────────────────────────

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  ('3c000000-0000-0000-0000-00000000f001', '3c000000-0000-0000-0000-0000000000a1', '2019-06-01 07:00+00', 3600, 30000, 'strava', 'strava:301',
   '{"imported_from":"strava","strava_activity_type":"Ride"}'),
  ('3c000000-0000-0000-0000-00000000f002', '3c000000-0000-0000-0000-0000000000a1', '2019-06-02 07:00+00', 3600, 31000, 'strava', 'strava:302',
   '{"imported_from":"strava","strava_activity_type":"Ride"}'),
  ('3c000000-0000-0000-0000-00000000f003', '3c000000-0000-0000-0000-0000000000a1', '2019-06-03 07:00+00', 3600, 0, 'strava', 'strava:303',
   '{"imported_from":"strava","strava_activity_type":"Yoga"}'),
  ('3c000000-0000-0000-0000-00000000f011', '3c000000-0000-0000-0000-0000000000a2', '2019-06-04 07:00+00', 1800, 1500, 'strava', 'strava:311',
   '{"imported_from":"strava","strava_activity_type":"Swim"}'),
  ('3c000000-0000-0000-0000-00000000f012', '3c000000-0000-0000-0000-0000000000a2', '2019-06-05 07:00+00', 3600, 30000, 'strava', 'strava:312',
   '{"imported_from":"strava","strava_activity_type":"Ride"}'),
  ('3c000000-0000-0000-0000-00000000f013', '3c000000-0000-0000-0000-0000000000a2', '2019-06-06 07:00+00', 1500, 5000, 'strava', 'strava:313',
   '{"imported_from":"strava","strava_activity_type":"Trail Run"}');
insert into run_comments (run_id, author_id, body)
values ('3c000000-0000-0000-0000-00000000f012', '3c000000-0000-0000-0000-0000000000a2', 'what a day');

create temp table hold_counted as select private.hold_misfiled_strava_activities(false, 1) as r;
select is((select r ->> 'dry_run' from hold_counted), 'true', 'the hold still counts by default');
select is((select r ->> 'activities' from hold_counted), '4', 'two rides, a yoga session and a swim');
select is((select r ->> 'runners' from hold_counted), '2', 'from two runners');
select is((select r ->> 'left_with_something_attached' from hold_counted), '1', 'the ride someone commented on is left');
select is((select r ? 'remaining' or r ? 'held' from hold_counted), false, 'a dry run reports nothing held');
select is(
  (select count(*)::int from runs where id::text like '3c000000-0000-0000-0000-00000000f0%'),
  6, 'and has moved nothing, whatever its limit');
select is((select count(*)::int from private.held_strava_activities), 0, 'nothing is held yet');

create temp table hold_first as select private.hold_misfiled_strava_activities(true, 2) as r;
select is((select (r ->> 'held') || ':' || (r ->> 'remaining') from hold_first), '2:2',
  'the first pass holds no more than its limit and says what is left');
select is((select r ->> 'activities' from hold_first), '4', 'beside the count it started from');
select is(
  (select count(*)::int from private.held_strava_activities
    where user_id = '3c000000-0000-0000-0000-0000000000a1'),
  2, 'both held rows are the first runner''s');
select is(
  (select count(*)::int from runs where id::text like '3c000000-0000-0000-0000-00000000f0%'),
  4, 'and exactly those two left the history');

create temp table hold_none as select private.hold_misfiled_strava_activities(true, 0) as r;
select is((select (r ->> 'held') || ':' || (r ->> 'remaining') from hold_none), '0:2',
  'a limit of zero holds nothing');
select is((select count(*)::int from private.held_strava_activities), 2, 'and the table says so');

create temp table hold_second as select private.hold_misfiled_strava_activities(true, 1) as r;
select is((select (r ->> 'held') || ':' || (r ->> 'remaining') from hold_second), '1:1',
  'the next pass carries on from the count');
select is(
  (select count(*)::int from private.held_strava_activities
    where user_id = '3c000000-0000-0000-0000-0000000000a1'),
  3, 'finishing the first runner before the second');

create temp table hold_third as select private.hold_misfiled_strava_activities(true) as r;
select is((select (r ->> 'held') || ':' || (r ->> 'remaining') from hold_third), '1:0',
  'the default limit takes the last one and nothing remains');
select is(
  (select kind from private.held_strava_activities where run_id = '3c000000-0000-0000-0000-00000000f011'),
  'swim', 'the second runner''s swim, held as a swim');

create temp table hold_fourth as select private.hold_misfiled_strava_activities(true) as r;
select is(
  (select (r ->> 'activities') || ':' || (r ->> 'held') || ':' || (r ->> 'remaining') from hold_fourth),
  '0:0:0', 'a further pass finds nothing and holds nothing');
select is((select r ->> 'left_with_something_attached' from hold_fourth), '1', 'the commented ride is still counted as left');
select is(
  (select count(*)::int from runs
    where id in ('3c000000-0000-0000-0000-00000000f012', '3c000000-0000-0000-0000-00000000f013')),
  2, 'and it and the trail run are still in the history');
select is(
  (select count(*)::int from runs where id::text like '3c000000-0000-0000-0000-00000000e0%'),
  5, 'as is every run the indoor repair looked at');

select is(private.restore_held_strava_activities() ->> 'restored', '4', 'everything held over the four passes comes back');
select is(
  (select count(*)::int from runs where id::text like '3c000000-0000-0000-0000-00000000f0%'),
  6, 'under its own ids');

select is(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname = 'hold_misfiled_strava_activities'),
  1, 'one hold function is left, so a call with no arguments has one meaning');
select ok(
  not has_function_privilege('service_role', 'private.hold_misfiled_strava_activities(boolean, integer)', 'execute')
  and not has_function_privilege('authenticated', 'private.hold_misfiled_strava_activities(boolean, integer)', 'execute')
  and not has_function_privilege('service_role', 'private.mark_stored_strava_runs_indoor(boolean, integer)', 'execute')
  and not has_function_privilege('authenticated', 'private.mark_stored_strava_runs_indoor(boolean, integer)', 'execute'),
  'only an operator can run either repair');

select * from finish();
rollback;
