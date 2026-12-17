-- Pins migrations 20280216110000..110500 (issue #1636 § 11, decisions § 3011):
-- record_route_coverage's write and its refusals, the cache equal to what the
-- pass said, the queue on a link, line or segment change, route_attempts,
-- route_link_candidates, and that no client role reaches the cache, the
-- service RPCs or an effort insert.

begin;
select plan(62);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('c0000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'cov-owner@rc.local', '', now(), now()),
  ('c0000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'cov-other@rc.local', '', now(), now());
insert into user_profiles (id, display_name)
values
  ('c0000000-0000-0000-0000-0000000000a1', 'Cov Owner'),
  ('c0000000-0000-0000-0000-0000000000b2', 'Cov Other');
select tests.confirm_consent();

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values
  ('c1000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-0000000000a1', 'Cov Loop',
   '[{"lat":37.500,"lng":-77.500},{"lat":37.520,"lng":-77.500}]', 2224, false),
  ('c1000000-0000-0000-0000-000000000002', 'c0000000-0000-0000-0000-0000000000a1', 'Cov Far',
   '[{"lat":-33.89,"lng":151.27},{"lat":-33.90,"lng":151.27}]', 1100, false),
  ('c1000000-0000-0000-0000-000000000003', 'c0000000-0000-0000-0000-0000000000b2', 'Cov Hidden',
   '[{"lat":37.500,"lng":-77.500},{"lat":37.520,"lng":-77.500}]', 2224, false);

insert into segments (id, route_id, name, start_distance_m, end_distance_m, author_id)
values
  ('c2000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000001', 'Cov First', 0, 500,
   'c0000000-0000-0000-0000-0000000000a1'),
  ('c2000000-0000-0000-0000-000000000002', 'c1000000-0000-0000-0000-000000000001', 'Cov Second', 1000, 1500,
   'c0000000-0000-0000-0000-0000000000a1');

select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'coverage_route_id' = 'c1000000-0000-0000-0000-000000000001'),
  1, 'two segments added to a route queue one re-score of it');
delete from jobs where payload ? 'coverage_route_id';

insert into runs (id, user_id, route_id, started_at, distance_m, duration_s, source, activity_type, track_url)
values
  ('c3000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-0000000000a1', 'c1000000-0000-0000-0000-000000000001',
   '2026-09-01 09:00:00+00', 2200, 700, 'app', 'run',
   'c0000000-0000-0000-0000-0000000000a1/c3000000-0000-0000-0000-000000000001.json.gz'),
  ('c3000000-0000-0000-0000-000000000002', 'c0000000-0000-0000-0000-0000000000a1', 'c1000000-0000-0000-0000-000000000001',
   '2026-09-02 09:00:00+00', 600, 200, 'app', 'run',
   'c0000000-0000-0000-0000-0000000000a1/c3000000-0000-0000-0000-000000000002.json.gz'),
  ('c3000000-0000-0000-0000-000000000003', 'c0000000-0000-0000-0000-0000000000a1', 'c1000000-0000-0000-0000-000000000001',
   '2026-09-03 09:00:00+00', 2200, 650, 'app', 'run', null),
  ('c3000000-0000-0000-0000-000000000004', 'c0000000-0000-0000-0000-0000000000a1', null,
   '2026-09-04 09:00:00+00', 2200, 800, 'app', 'run',
   'c0000000-0000-0000-0000-0000000000a1/c3000000-0000-0000-0000-000000000004.json.gz'),
  ('c3000000-0000-0000-0000-000000000005', 'c0000000-0000-0000-0000-0000000000a1', 'c1000000-0000-0000-0000-000000000003',
   '2026-09-05 09:00:00+00', 2200, 800, 'app', 'run',
   'c0000000-0000-0000-0000-0000000000a1/c3000000-0000-0000-0000-000000000005.json.gz');
insert into storage.objects (bucket_id, name, version)
select 'runs', 'c0000000-0000-0000-0000-0000000000a1/c3000000-0000-0000-0000-00000000000' || n || '.json.gz', 'v1'
  from unnest(array[1, 2, 4, 5]) n;

-- ── the processor's read ─────────────────────────────────────────────────

select is(
  (select jsonb_array_length(segments) from route_coverage_run_source('c3000000-0000-0000-0000-000000000001')),
  2, 'the source carries the route''s segments');
select is(
  (select line_md5 from route_coverage_run_source('c3000000-0000-0000-0000-000000000001')),
  (select md5(waypoints::text) from routes where id = 'c1000000-0000-0000-0000-000000000001'),
  'and a digest of the line it was read from');
select is(
  (select count(*)::int from route_coverage_run_source('c3000000-0000-0000-0000-000000000004')),
  0, 'a run with no link has no source');
select is(
  (select count(*)::int from route_coverage_run_source('c3000000-0000-0000-0000-000000000005')),
  0, 'nor has a run linked to a route its runner cannot see');

-- A public route whose owner hides the place it starts: 1112 m of it, to the
-- first point past the zone.
insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values
  ('c1000000-0000-0000-0000-000000000004', 'c0000000-0000-0000-0000-0000000000b2', 'Cov Zoned',
   '[{"lat":37.600,"lng":-77.500},{"lat":37.601,"lng":-77.500},{"lat":37.610,"lng":-77.500},{"lat":37.620,"lng":-77.500}]',
   2224, true);
insert into user_settings (user_id, prefs)
values ('c0000000-0000-0000-0000-0000000000b2',
        '{"privacy_zones":[{"lat":37.600,"lng":-77.500,"radius_m":200}]}')
on conflict (user_id) do update set prefs = user_settings.prefs || excluded.prefs;
insert into runs (id, user_id, route_id, started_at, distance_m, duration_s, source, activity_type)
values
  ('c3000000-0000-0000-0000-000000000006', 'c0000000-0000-0000-0000-0000000000a1', 'c1000000-0000-0000-0000-000000000004',
   '2026-09-06 09:00:00+00', 2200, 800, 'app', 'run'),
  ('c3000000-0000-0000-0000-000000000007', 'c0000000-0000-0000-0000-0000000000b2', 'c1000000-0000-0000-0000-000000000004',
   '2026-09-07 09:00:00+00', 2200, 800, 'app', 'run');
select is(
  (select waypoints -> 0 ->> 'lat' from route_coverage_run_source('c3000000-0000-0000-0000-000000000006')),
  '37.610', 'someone else''s run is scored against the line its runner can see, past the owner''s privacy zone');
select is(
  (select round(line_start_m)::int from route_coverage_run_source('c3000000-0000-0000-0000-000000000006')),
  1112, 'with where that line starts along the whole route');
select is(
  (select line_md5 from route_coverage_run_source('c3000000-0000-0000-0000-000000000006')),
  (select md5(route_coverage_run_source.waypoints::text) from route_coverage_run_source('c3000000-0000-0000-0000-000000000006')),
  'and a digest of that line, not of the stored one');
select results_eq(
  $$ select waypoints -> 0 ->> 'lat', line_start_m
       from route_coverage_run_source('c3000000-0000-0000-0000-000000000007') $$,
  $$ values ('37.600', 0::double precision) $$,
  'the route''s owner is scored against the whole of it');

-- ── the write ────────────────────────────────────────────────────────────

create temp table cov_line as
  select md5(waypoints::text) as md5 from routes where id = 'c1000000-0000-0000-0000-000000000001';
grant select on cov_line to public;

select is(
  record_route_coverage(
    'c3000000-0000-0000-0000-000000000001', 'v1', 'c1000000-0000-0000-0000-000000000001',
    (select md5 from cov_line), 1,
    array['c2000000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-000000000002']::uuid[],
    '[{"segment_id":"c2000000-0000-0000-0000-000000000001","time_seconds":150,"started_at":"2026-09-01T09:00:00Z"},
      {"segment_id":"c2000000-0000-0000-0000-000000000002","time_seconds":160,"started_at":"2026-09-01T09:05:00Z"}]', 2224, 2200, false, true),
  'recorded', 'a pass over the stored bytes and the current line is recorded');
select results_eq(
  $$ select route_id, measure_version, route_m, covered_m, reversed, is_attempt
       from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000001' $$,
  $$ values ('c1000000-0000-0000-0000-000000000001'::uuid, 1, 2224::double precision, 2200::double precision, false, true) $$,
  'the cache holds what the pass said');
select is(
  (select array_agg(time_seconds order by time_seconds) from segment_efforts
    where run_id = 'c3000000-0000-0000-0000-000000000001'),
  array[150, 160]::numeric[], 'and both efforts, under the run''s owner');
select is(
  (select count(distinct user_id)::int from segment_efforts
    where run_id = 'c3000000-0000-0000-0000-000000000001'
      and user_id = 'c0000000-0000-0000-0000-0000000000a1'),
  1, 'the owner is read from the run');

select is(
  record_route_coverage(
    'c3000000-0000-0000-0000-000000000001', 'v1', 'c1000000-0000-0000-0000-000000000001',
    (select md5 from cov_line), 1,
    array['c2000000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-000000000002']::uuid[],
    '[{"segment_id":"c2000000-0000-0000-0000-000000000002","time_seconds":155,"started_at":"2026-09-01T09:05:00Z"}]', 2224, 1300, false, false),
  'recorded', 'a second pass is recorded');
select is(
  (select array_agg(time_seconds order by time_seconds) from segment_efforts
    where run_id = 'c3000000-0000-0000-0000-000000000001'),
  array[155]::numeric[], 'it corrects a time and removes one the run no longer earns');
select is(
  (select is_attempt from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000001'),
  false, 'and the run stops being an attempt');
select is(
  (select route_id from runs where id = 'c3000000-0000-0000-0000-000000000001'),
  'c1000000-0000-0000-0000-000000000001'::uuid, 'while it keeps its link');

select is(
  record_route_coverage(
    'c3000000-0000-0000-0000-000000000001', 'v1', 'c1000000-0000-0000-0000-000000000001',
    (select md5 from cov_line), 1,
    array['c2000000-0000-0000-0000-000000000001']::uuid[],
    '[{"segment_id":"c2000000-0000-0000-0000-000000000001","time_seconds":150,"started_at":"2026-09-01T09:00:00Z"}]', 2224, 2200, false, true),
  'recorded', 'a pass that timed one segment');
select is(
  (select array_agg(time_seconds order by time_seconds) from segment_efforts
    where run_id = 'c3000000-0000-0000-0000-000000000001'),
  array[150, 155]::numeric[], 'leaves an effort on a segment it did not time');

select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000001', 'v0', 'c1000000-0000-0000-0000-000000000001',
    (select md5 from cov_line), 1, '{}', '[]', 2224, 10, false, false),
  'stale', 'bytes that are no longer stored are refused');
select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000001', 'v1', 'c1000000-0000-0000-0000-000000000001',
    'not-the-line', 1, '{}', '[]', 2224, 10, false, false),
  'stale', 'a line that has changed is refused');
select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000001', 'v1', 'c1000000-0000-0000-0000-000000000002',
    (select md5 from cov_line), 1, '{}', '[]', 2224, 10, false, false),
  'unlinked', 'a route the run no longer links is refused');
select is(
  record_route_coverage('c3000000-0000-0000-0000-0000000000ff', 'v1', 'c1000000-0000-0000-0000-000000000001',
    (select md5 from cov_line), 1, '{}', '[]', 2224, 10, false, false),
  'missing', 'a deleted run is missing');
select is(
  (select covered_m from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000001'),
  2200::double precision, 'a refused write changes nothing');

select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000002', 'v1', 'c1000000-0000-0000-0000-000000000001',
    (select md5 from cov_line), 1, '{}', '[]', 2224, 600, false, false),
  'recorded', 'the abandoned run is scored');

-- ── the owner's read ─────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c0000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select results_eq(
  $$ select run_id, scored, is_attempt, round(covered_fraction::numeric, 3)
       from route_attempts('c1000000-0000-0000-0000-000000000001') order by run_id $$,
  $$ values
       ('c3000000-0000-0000-0000-000000000001'::uuid, true, true, 0.989),
       ('c3000000-0000-0000-0000-000000000002'::uuid, true, false, 0.270),
       ('c3000000-0000-0000-0000-000000000003'::uuid, false, false, null::numeric) $$,
  'route_attempts: the covered run counts, the abandoned one does not, a run with no track is unscored');

select is(
  (select array_agg(id order by id) from route_link_candidates(
     '{"type":"LineString","coordinates":[[-77.5001,37.500],[-77.5001,37.520]]}'::jsonb)),
  array['c1000000-0000-0000-0000-000000000001']::uuid[],
  'route_link_candidates: the caller''s own route under the track, not the far one, not another runner''s');
select is(
  (select jsonb_array_length(waypoints) from route_link_candidates(
     '{"type":"LineString","coordinates":[[-77.5001,37.500],[-77.5001,37.520]]}'::jsonb)),
  2, 'with its line');

select throws_ok(
  $$ select * from run_route_coverage $$, '42501', null, 'a client cannot read the cache');
select throws_ok(
  $$ select record_route_coverage('c3000000-0000-0000-0000-000000000001', 'v1',
       'c1000000-0000-0000-0000-000000000001', 'x', 1, '{}', '[]', 1, 1, false, true) $$,
  '42501', null, 'nor write it');
select throws_ok(
  $$ select * from route_coverage_run_source('c3000000-0000-0000-0000-000000000001') $$,
  '42501', null, 'nor read the processor''s source');
select throws_ok(
  $$ insert into segment_efforts (segment_id, run_id, user_id, time_seconds, started_at)
     values ('c2000000-0000-0000-0000-000000000002', 'c3000000-0000-0000-0000-000000000002',
             'c0000000-0000-0000-0000-0000000000a1', 1, now()) $$,
  '42501', null, 'nor insert an effort on their own run');

set local "request.jwt.claims" = '{"sub":"c0000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
select is(
  (select count(*)::int from route_attempts('c1000000-0000-0000-0000-000000000001')),
  0, 'route_attempts returns only the caller''s runs');

reset role;
set local "request.jwt.claims" = '{"sub":"c0000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000002', 'v1', 'c1000000-0000-0000-0000-000000000001',
    (select md5 from cov_line), 1, '{}', '[]'),
  'recorded', 'a pass with nothing to judge is recorded');
select is(
  (select count(*)::int from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000002'),
  0, 'and leaves the run with no score rather than an old one');

-- ── the queue ────────────────────────────────────────────────────────────

delete from jobs where kind = 'segment_match';

update runs set route_id = 'c1000000-0000-0000-0000-000000000002'
 where id = 'c3000000-0000-0000-0000-000000000001';
select is(
  (select count(*)::int from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000001'),
  0, 'a run linked to another route drops its old score');
select is(
  (select count(*)::int from segment_efforts where run_id = 'c3000000-0000-0000-0000-000000000001'),
  0, 'with its times on the old route''s segments');
select is(
  (select count(*)::int from jobs where status = 'queued'
      and payload = '{"coverage_run_id":"c3000000-0000-0000-0000-000000000001"}'::jsonb),
  1, 'and is queued for the new one');

update runs set route_id = 'c1000000-0000-0000-0000-000000000001'
 where id = 'c3000000-0000-0000-0000-000000000003';
select is(
  (select count(*)::int from jobs where payload ->> 'coverage_run_id' = 'c3000000-0000-0000-0000-000000000003'),
  0, 'an update that leaves the link as it was queues nothing');

update routes set waypoints = '[{"lat":37.500,"lng":-77.500},{"lat":37.521,"lng":-77.500}]'
 where id = 'c1000000-0000-0000-0000-000000000001';
select is(
  (select count(*)::int from run_route_coverage where route_id = 'c1000000-0000-0000-0000-000000000001'),
  0, 'a route whose line changes drops every score against the old line');
update routes set name = 'Cov Loop Renamed' where id = 'c1000000-0000-0000-0000-000000000001';
update routes set waypoints = '[{"lat":37.500,"lng":-77.500},{"lat":37.522,"lng":-77.500}]'
 where id = 'c1000000-0000-0000-0000-000000000001';
select is(
  (select count(*)::int from jobs where status = 'queued'
      and payload = '{"coverage_route_id":"c1000000-0000-0000-0000-000000000001"}'::jsonb),
  1, 'and is queued once, however often it is edited before the walk starts');

select is(
  (select array_agg(r order by r) from route_coverage_runs('c1000000-0000-0000-0000-000000000001') r),
  array['c3000000-0000-0000-0000-000000000002']::uuid[],
  'the walk takes the runs on the route that have a track');
select is(
  (select count(*)::int from route_coverage_runs('c1000000-0000-0000-0000-000000000001',
     'c3000000-0000-0000-0000-000000000002')),
  0, 'and continues after the last one it scored');

delete from jobs where kind = 'segment_match';
select private.enqueue_route_coverage_backfill();
select is(
  (select array_agg(payload ->> 'coverage_route_id' order by payload ->> 'coverage_route_id') from jobs
    where status = 'queued' and payload ->> 'coverage_route_id' like 'c1000000-%'),
  array['c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000002', 'c1000000-0000-0000-0000-000000000003'],
  'the backfill queues each route that has a linked run with a track');

-- ── a runner's line moves without the stored line moving ─────────────────

insert into segments (id, route_id, name, start_distance_m, end_distance_m, author_id)
values ('c2000000-0000-0000-0000-000000000003', 'c1000000-0000-0000-0000-000000000004', 'Cov Zoned End', 1200, 1700, 'c0000000-0000-0000-0000-0000000000b2');
update runs set track_url = 'c0000000-0000-0000-0000-0000000000a1/c3000000-0000-0000-0000-000000000006.json.gz' where id = 'c3000000-0000-0000-0000-000000000006';
insert into storage.objects (bucket_id, name, version) values ('runs', 'c0000000-0000-0000-0000-0000000000a1/c3000000-0000-0000-0000-000000000006.json.gz', 'v1');
create temp table cov_zoned as
  select line_md5 as md5 from route_coverage_run_source('c3000000-0000-0000-0000-000000000006');
select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000006', 'v1', 'c1000000-0000-0000-0000-000000000004',
    (select md5(waypoints::text) from routes where id = 'c1000000-0000-0000-0000-000000000004'), 1, '{}', '[]', 1112, 1112, false, true),
  'stale', 'a score against the stored line is refused where the runner sees less of it');
select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000006', 'v1', 'c1000000-0000-0000-0000-000000000004', (select md5 from cov_zoned), 1,
    array['c2000000-0000-0000-0000-000000000003']::uuid[],
    '[{"segment_id":"c2000000-0000-0000-0000-000000000003","time_seconds":170,"started_at":"2026-09-06T09:05:00Z"}]',
    1112, 1112, false, true),
  'recorded', 'and one against the line the runner sees is recorded');

delete from jobs where kind = 'segment_match';
update user_settings set prefs = prefs || '{"theme":"dark"}' where user_id = 'c0000000-0000-0000-0000-0000000000b2';
select is((select array_agg(payload ->> 'coverage_route_id' order by payload ->> 'coverage_route_id') from jobs
    where status = 'queued' and payload ? 'coverage_route_id'),
  null, 'a settings change that leaves the privacy zones alone queues nothing');
insert into user_settings (user_id, prefs)
values ('c0000000-0000-0000-0000-0000000000a1', '{"privacy_zones":[{"lat":37.500,"lng":-77.500,"radius_m":200}]}')
on conflict (user_id) do update set prefs = user_settings.prefs || excluded.prefs;
select is((select array_agg(payload ->> 'coverage_route_id' order by payload ->> 'coverage_route_id') from jobs
    where status = 'queued' and payload ? 'coverage_route_id'),
  null, 'nor do zones over routes only their owner has run');
update user_settings
   set prefs = prefs || '{"privacy_zones":[{"lat":37.600,"lng":-77.500,"radius_m":1200}]}'
 where user_id = 'c0000000-0000-0000-0000-0000000000b2';
select is((select array_agg(payload ->> 'coverage_route_id' order by payload ->> 'coverage_route_id') from jobs
    where status = 'queued' and payload ? 'coverage_route_id'),
  array['c1000000-0000-0000-0000-000000000003', 'c1000000-0000-0000-0000-000000000004'],
  'changed zones queue the owner''s routes that someone else has run');
select is(
  record_route_coverage('c3000000-0000-0000-0000-000000000006', 'v1', 'c1000000-0000-0000-0000-000000000004', (select md5 from cov_zoned), 1, '{}', '[]', 1112, 10, false, false),
  'stale', 'and a pass that read the line before the change is refused');
select is(
  (select covered_m from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000006'),
  1112::double precision, 'the score stands until the walk replaces it');

-- ── a route its runner can no longer see ─────────────────────────────────

select is(clear_unseen_route_coverage('c3000000-0000-0000-0000-000000000006'), false, 'a run whose route is seen is left to be scored');
select is(
  (select count(*)::int from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000006'), 1, 'and keeps its score');
delete from jobs where kind = 'segment_match';
update routes set is_public = false where id = 'c1000000-0000-0000-0000-000000000004';
select is((select array_agg(payload ->> 'coverage_route_id' order by payload ->> 'coverage_route_id') from jobs
    where status = 'queued' and payload ? 'coverage_route_id'),
  array['c1000000-0000-0000-0000-000000000004'], 'a route taken private with someone else''s run on it is queued');
select is(clear_unseen_route_coverage('c3000000-0000-0000-0000-000000000006'), true, 'its runner has nothing to be scored against');
select is(
  (select count(*)::int from run_route_coverage where run_id = 'c3000000-0000-0000-0000-000000000006')
  + (select count(*)::int from segment_efforts where run_id = 'c3000000-0000-0000-0000-000000000006'),
  0, 'so the score and the segment time go');
select is(
  (select route_id from runs where id = 'c3000000-0000-0000-0000-000000000006'), 'c1000000-0000-0000-0000-000000000004'::uuid, 'while the run keeps its link');

-- ── the run's own job, and a worker that predates it ─────────────────────

delete from jobs where kind = 'segment_match';
select is(enqueue_run_coverage('c3000000-0000-0000-0000-000000000006'), enqueue_run_coverage('c3000000-0000-0000-0000-000000000006'), 'a run is queued on its own once');
update jobs set status = 'running', attempts = 1 where payload ? 'coverage_run_id';
select finish_job(id, 'failed', 'bad payload: need exactly one of run_id or segment_id')
  from jobs where payload ? 'coverage_run_id';
select results_eq(
  $$ select status, attempts::int, scheduled_at > now() from jobs where payload ? 'coverage_run_id' $$,
  $$ values ('queued', 0, true) $$,
  'a job a worker older than its payload refuses waits for a newer one');
update jobs set status = 'running', attempts = 1 where payload ? 'coverage_run_id';
select finish_job(id, 'failed', 'supabase http 400 (Bad Request)') from jobs where payload ? 'coverage_run_id';
select is(
  (select status from jobs where payload ? 'coverage_run_id'), 'failed', 'any other refusal is final, and stays to be seen');
insert into jobs (kind, payload, status, attempts) values ('segment_match', '{"run_id":"nope"}', 'running', 1);
select finish_job(id, 'failed', 'bad payload: need exactly one of run_id or segment_id')
  from jobs where payload ->> 'run_id' = 'nope';
select is(
  (select status from jobs where payload ->> 'run_id' = 'nope'), 'failed', 'as is the same refusal of a catalogue job');

select ok(
  not has_table_privilege('authenticated', 'public.run_route_coverage', 'select')
  and not has_table_privilege('anon', 'public.run_route_coverage', 'select')
  and not has_table_privilege('authenticated', 'public.segment_efforts', 'insert')
  and not has_function_privilege('authenticated', 'public.enqueue_route_coverage(uuid, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.enqueue_run_coverage(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.clear_unseen_route_coverage(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.route_coverage_runs(uuid, uuid, integer)', 'execute')
  and not has_function_privilege('anon', 'public.route_attempts(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.route_link_candidates(jsonb, integer)', 'execute')
  and has_function_privilege('service_role', 'public.record_route_coverage(uuid, text, uuid, text, integer, uuid[], jsonb, double precision, double precision, boolean, boolean)', 'execute'),
  'grants: clients hold none of the cache, the queue or the effort insert');

select * from finish();
rollback;
