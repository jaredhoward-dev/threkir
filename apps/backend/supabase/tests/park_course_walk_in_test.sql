-- park_courses.walk_in (migration 20280131140000, issue #1584, decisions
-- § 2928): private.load_park_catalogue writes a course's walk from the
-- trailhead to its start line and leaves it null for a course without one; an
-- identical re-load writes nothing; a changed walk re-loads as `updated` with
-- no backfill, because the course line did not move; a walk dropped from the
-- payload is cleared; the CHECK and the load both refuse a malformed walk; and
-- a signed-out reader gets the walk with the course row.

begin;

select plan(20);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000a1a01', 'authenticated', 'authenticated', 'pwi-owner@pwi.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000a1b01', '00000000-0000-0000-0000-0000000a1a01', 'PWI Official', 'pwi-official', true);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000a1b01';
reset role;
set local "request.jwt.claims" = '{}';

-- A plain trail loop (laps 1), a two-lap race course and a point-to-point
-- course, for which laps say nothing (null).
create temp table manifests (k text primary key, j jsonb not null);
insert into manifests (k, j) values
('base', $json${
  "park": {"slug": "pwi-test-park", "name": "PWI Test Park", "kind": "park", "agency": "state", "region_code": "US-VA",
           "country_code": "US", "timezone": "America/New_York", "website_url": "https://example.org/pwi"},
  "region": "PWI Test Park, Virginia",
  "attribution": "© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP",
  "courses": [
    {"slug": "pwi-loop", "name": "PWI Loop", "course_shape": "loop", "surface": "trail", "difficulty": "easy",
     "geometry_source": "osm", "source_ref": "way/1", "source_checked_at": "2026-11-09",
     "distance_m": 1990, "elevation_m": 4, "official_distance_m": null, "description": "Run it clockwise.",
     "laps": 1, "checkpoints": [],
     "waypoints": [{"lat": 10.0, "lng": 20.0}, {"lat": 10.0045, "lng": 20.0}, {"lat": 10.0045, "lng": 20.0045},
                   {"lat": 10.0, "lng": 20.0045}, {"lat": 10.0, "lng": 20.0}]},
    {"slug": "pwi-10k", "name": "PWI 10K", "course_shape": "loop", "surface": "trail", "difficulty": null,
     "geometry_source": "osm", "source_ref": "way/2", "source_checked_at": "2026-11-09",
     "distance_m": 2200, "elevation_m": 0, "official_distance_m": 2200,
     "description": "Measures exactly 10 km: 2 laps of the loop.", "laps": 2, "checkpoints": [],
     "waypoints": [{"lat": 10.01, "lng": 20.0}, {"lat": 10.01, "lng": 20.001}, {"lat": 10.0145, "lng": 20.001},
                   {"lat": 10.0145, "lng": 20.0055}, {"lat": 10.01, "lng": 20.0055}, {"lat": 10.01, "lng": 20.001},
                   {"lat": 10.01, "lng": 20.0}]},
    {"slug": "pwi-line", "name": "PWI Line", "course_shape": "point_to_point", "surface": "road", "difficulty": null,
     "geometry_source": "osm", "source_ref": "way/3", "source_checked_at": "2026-11-09",
     "distance_m": 500, "elevation_m": null, "official_distance_m": null, "description": null,
     "laps": null, "checkpoints": [],
     "waypoints": [{"lat": 10.02, "lng": 20.0}, {"lat": 10.0245, "lng": 20.0}]}
  ]
}$json$::jsonb);

create temp table loads (n int, course_slug text, park_course_id uuid, global_segment_id uuid, route_id uuid,
                         action text, backfill_job_id bigint);

create function pg_temp.load(p_n int, p_j jsonb) returns void language sql as $$
  insert into loads
  select p_n, l.* from private.load_park_catalogue(
    p_j, '00000000-0000-0000-0000-0000000a1b01', '00000000-0000-0000-0000-0000000a1a01', true) l;
  update jobs set status = 'done'
   where kind = 'segment_match' and status = 'queued'
     and id in (select backfill_job_id from loads where n = p_n);
$$;

create function pg_temp.actions(p_n int) returns text[] language sql as $$
  select array_agg(course_slug || ':' || action || ':' || (backfill_job_id is not null)::text
                   order by course_slug)
    from loads where n = p_n;
$$;

-- ── Column ──
select col_type_is('public', 'park_courses', 'walk_in', 'jsonb', 'park_courses.walk_in is jsonb');
select col_is_null('public', 'park_courses', 'walk_in', 'park_courses.walk_in is nullable');

create function pg_temp.with_walk(p_walk jsonb) returns jsonb language sql as $$
  select jsonb_set((select j from manifests where k = 'base'), '{courses,1,walk_in}', p_walk);
$$;

create function pg_temp.walk() returns jsonb language sql as $$
  select '{"line": [[19.9975, 10.01], [19.999, 10.0101], [20.0, 10.01]], "distance_m": 274,
           "car_park": {"lat": 10.0102, "lng": 19.9972}}'::jsonb;
$$;

-- ── 1. The shape ──
select ok(private.park_course_walk_in_ok(pg_temp.walk()), 'a line, a whole distance and a car park is a walk');
select ok(private.park_course_walk_in_ok(pg_temp.walk() - 'car_park')
          and private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{car_park}', 'null')),
  'a walk needs no car park');
select ok(
  not private.park_course_walk_in_ok('[]'::jsonb)
  and not private.park_course_walk_in_ok(pg_temp.walk() || '{"name": "x"}')
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{line}', '[[20.0, 10.01]]'))
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{line,0}', '[19.9975, 91]'))
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{line,0}', '[19.9975, 10.01, 5]'))
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{distance_m}', '19'))
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{distance_m}', '274.5'))
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{distance_m}', '3001'))
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{car_park}', '{"lat": 10.0102}'))
  and not private.park_course_walk_in_ok(jsonb_set(pg_temp.walk(), '{car_park}', '{"lat": 10.0102, "lng": 181}')),
  'anything else is refused: no object, an extra key, a one-point line, a point out of range or with a third '
  'number, a distance under 20 m, over 3000 m or not whole, a car park missing a coordinate or out of range');

-- ── 2. A load writes the walk for the course that has one, and null for the rest ──
select pg_temp.load(1, pg_temp.with_walk(pg_temp.walk()));

select is(
  (select array_agg(pc.slug || ':' || coalesce(pc.walk_in ->> 'distance_m', '<null>') order by pc.slug)
     from park_courses pc join parks p on p.id = pc.park_id where p.slug = 'pwi-test-park'),
  array['pwi-10k:274', 'pwi-line:<null>', 'pwi-loop:<null>'],
  'the lap race stores its walk; a course without one stores null');
select is(
  (select pc.walk_in from park_courses pc where pc.slug = 'pwi-10k'),
  pg_temp.walk(),
  'the walk is stored as the payload gave it: line, distance and car park');

-- ── 3. A second identical load writes nothing ──
select pg_temp.load(2, pg_temp.with_walk(pg_temp.walk()));
select is(
  pg_temp.actions(2),
  array['pwi-10k:unchanged:false', 'pwi-line:unchanged:false', 'pwi-loop:unchanged:false'],
  'an identical re-load reports every course unchanged');

-- ── 4. A changed walk updates its course alone, with no backfill ──
select pg_temp.load(3, pg_temp.with_walk(jsonb_set(pg_temp.walk(), '{car_park}', 'null')));
select is(
  pg_temp.actions(3),
  array['pwi-10k:updated:false', 'pwi-line:unchanged:false', 'pwi-loop:unchanged:false'],
  'a walk that changed re-loads its course as updated and queues no backfill');
select is(
  (select pc.walk_in -> 'car_park' from park_courses pc where pc.slug = 'pwi-10k'),
  'null'::jsonb,
  'the stored walk is the new one');

-- ── 5. A walk the payload no longer carries is cleared ──
select pg_temp.load(4, (select j from manifests where k = 'base'));
select is(
  pg_temp.actions(4),
  array['pwi-10k:updated:false', 'pwi-line:unchanged:false', 'pwi-loop:unchanged:false'],
  'a course whose walk was dropped re-loads as updated, with no backfill');
select is(
  (select pc.walk_in from park_courses pc where pc.slug = 'pwi-10k'),
  null::jsonb,
  'and its walk is null again');
select pg_temp.load(5, pg_temp.with_walk('null'::jsonb));
select is(
  pg_temp.actions(5),
  array['pwi-10k:unchanged:false', 'pwi-line:unchanged:false', 'pwi-loop:unchanged:false'],
  'a JSON null walk is the same as none');

-- ── 6. The column and the load refuse a malformed walk ──
select throws_ok(
  $$ update park_courses set walk_in = '{"line": [[20.0, 10.01]], "distance_m": 274}' where slug = 'pwi-10k' $$,
  '23514', null,
  'park_courses refuses a walk whose line is one point');
select throws_ok(
  $$ update park_courses set walk_in = '"270 m"' where slug = 'pwi-10k' $$,
  '23514', null,
  'park_courses refuses a walk that is not an object');
select throws_ok(
  $$ select pg_temp.load(6, pg_temp.with_walk(jsonb_set(pg_temp.walk(), '{distance_m}', '5'))) $$,
  '22023',
  'load_park_catalogue: course pwi-10k has a walk_in that is not a valid walk to the start',
  'the load refuses a walk the column could not hold, naming the course');
select is(
  (select count(*)::int from loads where n = 6),
  0,
  'and the refused load wrote nothing');

-- ── 7. The read path: the course row carries the walk for a signed-out reader ──
select pg_temp.load(7, pg_temp.with_walk(pg_temp.walk()));
set local role anon;
select is(
  (select pc.walk_in ->> 'distance_m' from park_courses pc where pc.slug = 'pwi-10k'),
  '274',
  'anon reads the walk with the course row');
select is(
  (select jsonb_array_length(pc.walk_in -> 'line') from park_courses pc where pc.slug = 'pwi-10k'),
  3,
  'with its whole line');
reset role;
select is(
  pg_temp.actions(7),
  array['pwi-10k:updated:false', 'pwi-line:unchanged:false', 'pwi-loop:unchanged:false'],
  'restoring the walk is one more update without a backfill');

select * from finish();
rollback;
