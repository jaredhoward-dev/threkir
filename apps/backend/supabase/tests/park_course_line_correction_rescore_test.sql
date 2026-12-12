-- A corrected course line reaches the efforts already stored on it (issue
-- #1588 Slice 3, decisions § 2942). A `line_corrections` entry moves a
-- stretch of a course at most 15 m sideways (CORRECTION_MAX_SHIFT_M in
-- scripts/parks/lib/line_corrections.mjs); the rebuilt line loads through
-- private.load_park_catalogue like any other change of geometry. This suite
-- pins the load half: the release's load (backfill flag on, as
-- scripts/parks/lib/catalogue_sync.mjs calls it) queues a segment_match
-- backfill for the corrected course only, files the line under a new line
-- version, keeps the stored effort for the re-score to judge rather than
-- deleting it, and the backfill's first batch takes the run that holds that
-- effort, and a run holding none whose extent sits within the 50 m pad of the
-- corrected line.
--
-- Then the gap § 2942 left and § 2944 closed: an OpenStreetMap fix is not
-- capped at 15 m. A re-fetch that moves the line 660 m leaves the effort's
-- run outside any pad, and the backfill still takes it, because it holds an
-- effort there; global_segments_held_by_run then hands the moved segment to
-- the re-score as a candidate (the Edge Function's half is in
-- segment-match/handler.test.ts), for the service role and the run's owner
-- only, and never for a closed course.

begin;

select plan(14);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000c3a01', 'authenticated', 'authenticated', 'lcr-owner@lcr.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000c3a02', 'authenticated', 'authenticated', 'lcr-runner@lcr.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000c3b01', '00000000-0000-0000-0000-0000000c3a01', 'LCR Official', 'lcr-official', true);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000c3b01';
reset role;
set local "request.jwt.claims" = '{}';

-- v1: two loops on separate squares. v2: the first loop's north side moved
-- 12 m north (0.000108 degrees of latitude), as a correction would move it;
-- the second loop is unchanged.
create temp table manifests (k text primary key, j jsonb not null);
insert into manifests (k, j) values
('v1', $json${
  "park": {"slug": "lcr-test-park", "name": "LCR Test Park", "kind": "park", "agency": "state", "region_code": "US-VA",
           "country_code": "US", "timezone": "America/New_York", "website_url": "https://example.org/lcr"},
  "region": "LCR Test Park, Virginia",
  "attribution": "© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP",
  "courses": [
    {"slug": "lcr-loop", "name": "LCR Loop", "course_shape": "loop", "surface": "trail", "difficulty": "easy",
     "geometry_source": "osm", "source_ref": "way/1", "source_checked_at": "2026-11-09",
     "distance_m": 1867, "elevation_m": 0, "official_distance_m": null, "description": null,
     "checkpoints": [{"lat": 30.0045, "lng": 40.0045}],
     "waypoints": [{"lat": 30.0, "lng": 40.0}, {"lat": 30.0045, "lng": 40.0},
                   {"lat": 30.0045, "lng": 40.0045}, {"lat": 30.0, "lng": 40.0045},
                   {"lat": 30.0, "lng": 40.0}]},
    {"slug": "lcr-other", "name": "LCR Other", "course_shape": "loop", "surface": "trail", "difficulty": "easy",
     "geometry_source": "osm", "source_ref": "way/2", "source_checked_at": "2026-11-09",
     "distance_m": 1867, "elevation_m": 0, "official_distance_m": null, "description": null,
     "checkpoints": [{"lat": 30.0545, "lng": 40.0045}],
     "waypoints": [{"lat": 30.05, "lng": 40.0}, {"lat": 30.0545, "lng": 40.0},
                   {"lat": 30.0545, "lng": 40.0045}, {"lat": 30.05, "lng": 40.0045},
                   {"lat": 30.05, "lng": 40.0}]}
  ]
}$json$::jsonb);
insert into manifests (k, j)
select 'v2',
  jsonb_set(
    jsonb_set(
      jsonb_set(j, '{courses,0,waypoints}',
        '[{"lat": 30.0, "lng": 40.0}, {"lat": 30.004608, "lng": 40.0},
          {"lat": 30.004608, "lng": 40.0045}, {"lat": 30.0, "lng": 40.0045},
          {"lat": 30.0, "lng": 40.0}]'::jsonb),
      '{courses,0,distance_m}', '1891'::jsonb),
    '{courses,0,checkpoints}', '[{"lat": 30.004608, "lng": 40.0045}]'::jsonb)
from manifests where k = 'v1';
grant select on manifests to service_role;

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
create temp table load1 as
  select * from private.load_park_catalogue(
    (select j from manifests where k = 'v1'),
    '00000000-0000-0000-0000-0000000c3b01', '00000000-0000-0000-0000-0000000c3a01');
reset role;
set local "request.jwt.claims" = '{}';

create temp table line_v1 as
  select private.course_line_version(gs.waypoints) as v
    from load1 l join global_segments gs on gs.id = l.global_segment_id
   where l.course_slug = 'lcr-loop';

-- A public run timed on the uncorrected loop, scored once: its stored extent
-- is the old line's square. A second run far away holds nothing here. A
-- third holds no effort and was scored on a track 21 to 43 m north of the
-- corrected loop's north side (30.004608): inside the backfill's 50 m pad,
-- outside a pad under 21 m.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, track_url)
values
  ('5c000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000c3a02',
   '2026-06-01T12:00:00Z', 2100, 640, 'app', 'run', true,
   '00000000-0000-0000-0000-0000000c3a02/5c000000-0000-0000-0000-000000000001.json.gz'),
  ('5c000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000c3a02',
   '2026-06-02T12:00:00Z', 2100, 640, 'app', 'run', true,
   '00000000-0000-0000-0000-0000000c3a02/5c000000-0000-0000-0000-000000000002.json.gz'),
  ('5c000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000c3a02',
   '2026-06-03T12:00:00Z', 2100, 640, 'app', 'run', true,
   '00000000-0000-0000-0000-0000000c3a02/5c000000-0000-0000-0000-000000000003.json.gz');
insert into run_track_extents (run_id, track_version, min_lat, min_lng, max_lat, max_lng)
values
  ('5c000000-0000-0000-0000-000000000001', 'x', 29.99995, 39.99995, 30.00455, 40.00455),
  ('5c000000-0000-0000-0000-000000000002', 'x', -33.95, 151.2, -33.85, 151.3),
  ('5c000000-0000-0000-0000-000000000003', 'x', 30.0048, 40.0, 30.0050, 40.0045);
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select l.global_segment_id, '5c000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000c3a02',
       600, '2026-06-01T12:00:00Z'
  from load1 l where l.course_slug = 'lcr-loop';

-- The release's load of the corrected manifest, backfill flag on.
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
create temp table load2 as
  select * from private.load_park_catalogue(
    (select j from manifests where k = 'v2'),
    '00000000-0000-0000-0000-0000000c3b01', '00000000-0000-0000-0000-0000000c3a01', true);
reset role;
set local "request.jwt.claims" = '{}';

select is(
  (select array_agg(course_slug || ':' || action || ':' || (backfill_job_id is not null)::text order by course_slug)
     from load2),
  array['lcr-loop:updated:true', 'lcr-other:unchanged:false'],
  'the corrected course is updated and queues a backfill; its unchanged sibling queues none');
select is(
  (select j.payload ->> 'segment_id' from load2 l join jobs j on j.id = l.backfill_job_id
    where l.course_slug = 'lcr-loop' and j.kind = 'segment_match'),
  (select global_segment_id::text from load2 where course_slug = 'lcr-loop'),
  'the backfill job walks the corrected course''s own segment');
select is(
  (select gs.distance_m from load2 l join global_segments gs on gs.id = l.global_segment_id
    where l.course_slug = 'lcr-loop'),
  1891::numeric,
  'the segment carries the rebuilt distance, not the one from before the correction');
select isnt(
  (select private.course_line_version(gs.waypoints) from load2 l join global_segments gs on gs.id = l.global_segment_id
    where l.course_slug = 'lcr-loop'),
  (select v from line_v1),
  'the corrected line is filed under a new line version, so a survey of the old line is not read as the new one''s');
select is(
  (select array_agg(e.time_seconds::int) from global_segment_efforts e
     join load2 l on l.global_segment_id = e.global_segment_id where l.course_slug = 'lcr-loop'),
  array[600],
  'the load keeps the stored effort: the re-score judges it, the load does not');
select is(
  (select array_agg(b.run_id order by b.run_id)
     from load2 l,
          lateral segment_backfill_runs(l.global_segment_id, null, 100) b
    where l.course_slug = 'lcr-loop' and b.run_id::text like '5c000000-%'),
  array['5c000000-0000-0000-0000-000000000001', '5c000000-0000-0000-0000-000000000003']::uuid[],
  'the backfill takes the run holding the effort and the run whose extent is within 50 m of the corrected line, not the far run');

-- v3: an OpenStreetMap fix moves the whole loop 0.006 degrees (660 m) north,
-- past both 50 m pads.
insert into manifests (k, j)
select 'v3',
  jsonb_set(
    jsonb_set(j, '{courses,0,waypoints}',
      '[{"lat": 30.006, "lng": 40.0}, {"lat": 30.0105, "lng": 40.0},
        {"lat": 30.0105, "lng": 40.0045}, {"lat": 30.006, "lng": 40.0045},
        {"lat": 30.006, "lng": 40.0}]'::jsonb),
    '{courses,0,checkpoints}', '[{"lat": 30.0105, "lng": 40.0045}]'::jsonb)
from manifests where k = 'v1';

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
create temp table load3 as
  select * from private.load_park_catalogue(
    (select j from manifests where k = 'v3'),
    '00000000-0000-0000-0000-0000000c3b01', '00000000-0000-0000-0000-0000000c3a01', true);
reset role;
set local "request.jwt.claims" = '{}';

create temp table moved as select global_segment_id as id from load3 where course_slug = 'lcr-loop';
grant select on moved to authenticated, service_role;

select ok(
  (select not (box(point(x.min_lng, x.min_lat), point(x.max_lng, x.max_lat))
               && private.pad_box(private.waypoints_box(gs.waypoints), 50))
     from load3 l
     join global_segments gs on gs.id = l.global_segment_id
     join run_track_extents x on x.run_id = '5c000000-0000-0000-0000-000000000001'
    where l.course_slug = 'lcr-loop'),
  'the moved line is more than 50 m from the extent of the run timed on the old one');
select is(
  (select array_agg(b.run_id order by b.run_id)
     from load3 l,
          lateral segment_backfill_runs(l.global_segment_id, null, 100) b
    where l.course_slug = 'lcr-loop' and b.run_id::text like '5c000000-%'),
  array['5c000000-0000-0000-0000-000000000001']::uuid[],
  'the backfill still takes the run holding an effort on the moved course, and no longer the one only near the old line');

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select is(
  (select array_agg(h.id) from global_segments_held_by_run('5c000000-0000-0000-0000-000000000001') h),
  (select array_agg(id) from moved),
  'the re-score is handed the moved segment as a candidate, so the matcher judges the effort on it');
reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000c3a02","role":"authenticated"}';
select is(
  (select array_agg(h.id) from global_segments_held_by_run('5c000000-0000-0000-0000-000000000001') h),
  (select array_agg(id) from moved),
  'the run''s owner reads the same, for the web fallback scorer');
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000c3a01","role":"authenticated"}';
select is(
  (select count(*)::int from global_segments_held_by_run('5c000000-0000-0000-0000-000000000001')),
  0,
  'anyone else reads nothing about the run');
reset role;
set local "request.jwt.claims" = '{}';

select ok(
  not has_function_privilege('anon', 'public.global_segments_held_by_run(uuid)', 'execute'),
  'a signed-out caller cannot ask which segments a run holds efforts on');

update global_segments set is_active = false where id = (select id from moved);
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select is(
  (select count(*)::int from global_segments_held_by_run('5c000000-0000-0000-0000-000000000001')),
  0,
  'a pulled segment is no candidate, as in the bbox lookup');
reset role;
set local "request.jwt.claims" = '{}';
update global_segments set is_active = true where id = (select id from moved);

update park_courses set status = 'closed' where global_segment_id = (select id from moved);
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select is(
  (select count(*)::int from global_segments_held_by_run('5c000000-0000-0000-0000-000000000001')),
  0,
  'a closed course is no candidate, as in the bbox lookup, so closing it removes no effort');
reset role;
set local "request.jwt.claims" = '{}';

select * from finish();
rollback;
