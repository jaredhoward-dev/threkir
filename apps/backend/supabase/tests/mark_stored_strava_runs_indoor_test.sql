-- Pins 20280421100000 (issue #1638, decisions § 3197): the indoor repair counts
-- by default, marks only a stored Strava run whose row says virtual run or
-- trainer, keeps the rest of its metadata, leaves every other row as it was,
-- finds nothing on a second pass and moves no best or badge. The ride beside
-- them is the hold's to take (20280217150000), not this repair's.

begin;
select plan(30);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('2a000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'indoor@strava.local', '', now(), now());
insert into user_profiles (id, display_name) values ('2a000000-0000-0000-0000-0000000000a1', 'Indoor');
select tests.confirm_consent();
-- Only this runner's rows may decide the counts.
delete from runs where source = 'strava';

select is(private.strava_virtual_run('Virtual Run'), true, 'the csv label');
select is(private.strava_virtual_run('VirtualRun'), true, 'the linked account''s type');
select is(private.strava_virtual_run('Virtueller Lauf'), true, 'in the account''s language');
select is(private.strava_virtual_run('バーチャルラン'), true, 'whatever the script');
select is(private.strava_virtual_run('Run'), false, 'a run is not a virtual run');
select is(private.strava_virtual_run('Virtual Ride'), false, 'nor is a virtual ride');
select is(private.strava_virtual_run(null), false, 'and no type is no evidence');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, fastest_5k_s, metadata) values
  ('2a000000-0000-0000-0000-00000000f001', '2a000000-0000-0000-0000-0000000000a1', '2021-01-05 07:00+00', 1400, 5000, 'strava', 'strava:91', 1400,
   '{"imported_from":"strava","strava_activity_type":"Virtual Run","title":"Club night"}'),
  ('2a000000-0000-0000-0000-00000000f002', '2a000000-0000-0000-0000-0000000000a1', '2021-01-06 07:00+00', 3000, 10000, 'strava', 'strava:92', null,
   '{"imported_from":"strava","strava_activity_type":"Run","import_provenance":"trainer","title":"Belt"}'),
  ('2a000000-0000-0000-0000-00000000f003', '2a000000-0000-0000-0000-0000000000a1', '2021-01-07 07:00+00', 1500, 5000, 'strava', 'strava:93', null,
   '{"imported_from":"strava","strava_activity_type":"Run","import_provenance":"recorded"}'),
  ('2a000000-0000-0000-0000-00000000f004', '2a000000-0000-0000-0000-0000000000a1', '2021-01-08 07:00+00', 1600, 5000, 'strava', 'strava:94', null,
   '{"imported_from":"strava","title":"Old"}'),
  ('2a000000-0000-0000-0000-00000000f005', '2a000000-0000-0000-0000-0000000000a1', '2021-01-09 07:00+00', 1600, 5000, 'strava', 'strava:95', null,
   '{"imported_from":"strava","strava_activity_type":"Virtual Run","indoor":false}'),
  ('2a000000-0000-0000-0000-00000000f006', '2a000000-0000-0000-0000-0000000000a1', '2021-01-10 07:00+00', 1600, 5000, 'strava', 'strava:96', null,
   '{"imported_from":"strava","strava_activity_type":"VirtualRun","indoor":true}'),
  ('2a000000-0000-0000-0000-00000000f007', '2a000000-0000-0000-0000-0000000000a1', '2021-01-11 07:00+00', 1600, 5000, 'healthconnect', 'hc:97', null,
   '{"imported_from":"health_connect","import_provenance":"trainer"}'),
  ('2a000000-0000-0000-0000-00000000f008', '2a000000-0000-0000-0000-0000000000a1', '2021-01-12 07:00+00', 2400, 20000, 'strava', 'strava:98', 500,
   '{"imported_from":"strava","strava_activity_type":"Virtual Ride"}');

create temp table before_rows as
  select r.id, r.metadata, to_jsonb(r) as whole from runs r where r.user_id = '2a000000-0000-0000-0000-0000000000a1';
create temp table before_bests as
  select distance, best_time_s from personal_records where user_id = '2a000000-0000-0000-0000-0000000000a1';
create temp table before_badges as
  select count(*)::int as n from achievements where user_id = '2a000000-0000-0000-0000-0000000000a1';

create temp table counted as select private.mark_stored_strava_runs_indoor() as r;
select is((select r ->> 'dry_run' from counted), 'true', 'it counts by default');
select is((select r ->> 'runs' from counted), '2', 'a virtual run and a trainer run');
select is((select r -> 'by_evidence' from counted), '{"trainer": 1, "virtual_run": 1}'::jsonb, 'by what the row says');
select is((select r ->> 'left_with_another_answer' from counted), '1', 'a run already answered not indoor is left');
select is((select r ->> 'left_with_nothing_recorded' from counted), '1', 'a row with no type and no provenance is left, and counted');
select is((select count(*)::int from runs r join before_rows b on b.id = r.id where to_jsonb(r) = b.whole), 8, 'and nothing has been written');

create temp table first_pass as select private.mark_stored_strava_runs_indoor(true, 1) as r;
select is((select r ->> 'marked' from first_pass), '1', 'a pass marks no more than its limit');
select is((select r ->> 'remaining' from first_pass), '1', 'and says what is left');

create temp table second_pass as select private.mark_stored_strava_runs_indoor(true) as r;
select is((select (r ->> 'marked') || ':' || (r ->> 'remaining') from second_pass), '1:0', 'the next pass finishes');

select is(
  (select count(*)::int from runs
    where id in ('2a000000-0000-0000-0000-00000000f001', '2a000000-0000-0000-0000-00000000f002')
      and metadata -> 'indoor' = 'true'::jsonb),
  2, 'both runs are indoor now');
select is(
  (select count(*)::int from runs r join before_rows b on b.id = r.id
    where r.metadata - 'indoor' - 'import_provenance_by' = b.metadata - 'indoor' - 'import_provenance_by'),
  8, 'and nothing else in any row''s metadata changed');
select is(
  (select count(*)::int from runs r join before_rows b on b.id = r.id
    where to_jsonb(r) = b.whole
      and r.id not in ('2a000000-0000-0000-0000-00000000f001', '2a000000-0000-0000-0000-00000000f002')),
  6, 'the real run, the row without evidence, the answered ones, the other source and the ride are untouched');

create temp table third_pass as select private.mark_stored_strava_runs_indoor(true) as r;
select is((select r ->> 'marked' from third_pass), '0', 'running it again marks nothing');
select is((select r ->> 'runs' from third_pass), '0', 'because nothing is left to find');
select is((select count(*)::int from runs r join before_rows b on b.id = r.id
            where r.metadata -> 'indoor' is distinct from b.metadata -> 'indoor'),
  2, 'and changes nothing');

select is(
  (select coalesce(jsonb_agg(to_jsonb(p) order by p.distance), '[]'::jsonb)
     from (select distance, best_time_s from personal_records where user_id = '2a000000-0000-0000-0000-0000000000a1') p),
  (select coalesce(jsonb_agg(to_jsonb(p) order by p.distance), '[]'::jsonb) from before_bests p),
  'no best moved');
do $$
begin
  perform refresh_personal_records_for_user('2a000000-0000-0000-0000-0000000000a1'::uuid);
end $$;
select is(
  (select coalesce(jsonb_agg(to_jsonb(p) order by p.distance), '[]'::jsonb)
     from (select distance, best_time_s from personal_records where user_id = '2a000000-0000-0000-0000-0000000000a1') p),
  (select coalesce(jsonb_agg(to_jsonb(p) order by p.distance), '[]'::jsonb) from before_bests p),
  'and the bests are what a full recompute gives');
select is((select count(*)::int from achievements where user_id = '2a000000-0000-0000-0000-0000000000a1'),
  (select n from before_badges), 'no badge was given or taken');

select is(private.hold_misfiled_strava_activities(true) ->> 'activities', '1', 'the ride is the hold''s to take');
select is(
  (select kind from private.held_strava_activities where run_id = '2a000000-0000-0000-0000-00000000f008'),
  'ride', 'held whole, as a ride');
select is(
  (select count(*)::int from runs where user_id = '2a000000-0000-0000-0000-0000000000a1'),
  7, 'and the virtual runs stay in the history');
create temp table after_hold as
  select distance, best_time_s from personal_records where user_id = '2a000000-0000-0000-0000-0000000000a1';
do $$
begin
  perform refresh_personal_records_for_user('2a000000-0000-0000-0000-0000000000a1'::uuid);
end $$;
select is(
  (select coalesce(jsonb_agg(to_jsonb(p) order by p.distance), '[]'::jsonb)
     from (select distance, best_time_s from personal_records where user_id = '2a000000-0000-0000-0000-0000000000a1') p),
  (select coalesce(jsonb_agg(to_jsonb(p) order by p.distance), '[]'::jsonb) from after_hold p),
  'with the ride gone the bests are again what a full recompute gives');

select ok(
  not has_function_privilege('service_role', 'private.mark_stored_strava_runs_indoor(boolean, integer)', 'execute')
  and not has_function_privilege('authenticated', 'private.mark_stored_strava_runs_indoor(boolean, integer)', 'execute')
  and not has_function_privilege('authenticated', 'private.strava_virtual_run(text)', 'execute'),
  'only an operator can run it');

select * from finish();
rollback;
