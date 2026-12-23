-- park_courses.short_name (migration 20280226100100, issue #1661 § 5,
-- decisions § 3103): private.load_park_catalogue writes a course's short
-- name and leaves it null for a course the payload gives none; an identical
-- re-load writes nothing; a changed short name re-loads as `updated` with no
-- backfill, because the course line did not move; one dropped from the payload
-- or sent blank is cleared; the CHECK refuses a long or padded one; and a
-- signed-out reader gets it with the course row.

begin;

select plan(11);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000a5a01', 'authenticated', 'authenticated', 'psn-owner@psn.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000a5b01', '00000000-0000-0000-0000-0000000a5a01', 'PSN Official', 'psn-official', true);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000a5b01';
reset role;
set local "request.jwt.claims" = '{}';

-- A plain trail loop (laps 1), a two-lap race course and a point-to-point
-- course, for which laps say nothing (null).
create temp table manifests (k text primary key, j jsonb not null);
insert into manifests (k, j) values
('base', $json${
  "park": {"slug": "psn-test-park", "name": "PSN Test Park", "kind": "park", "agency": "state", "region_code": "US-VA",
           "country_code": "US", "timezone": "America/New_York", "website_url": "https://example.org/psn"},
  "region": "PSN Test Park, Virginia",
  "attribution": "© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP",
  "courses": [
    {"slug": "psn-loop", "name": "PSN Loop", "course_shape": "loop", "surface": "trail", "difficulty": "easy",
     "geometry_source": "osm", "source_ref": "way/1", "source_checked_at": "2026-11-09",
     "distance_m": 1990, "elevation_m": 4, "official_distance_m": null, "description": "Run it clockwise.",
     "laps": 1, "checkpoints": [],
     "waypoints": [{"lat": 10.0, "lng": 20.0}, {"lat": 10.0045, "lng": 20.0}, {"lat": 10.0045, "lng": 20.0045},
                   {"lat": 10.0, "lng": 20.0045}, {"lat": 10.0, "lng": 20.0}]},
    {"slug": "psn-10k", "name": "PSN 10K", "course_shape": "loop", "surface": "trail", "difficulty": null,
     "geometry_source": "osm", "source_ref": "way/2", "source_checked_at": "2026-11-09",
     "distance_m": 2200, "elevation_m": 0, "official_distance_m": 2200,
     "description": "Measures exactly 10 km: 2 laps of the loop.", "laps": 2, "checkpoints": [],
     "waypoints": [{"lat": 10.01, "lng": 20.0}, {"lat": 10.01, "lng": 20.001}, {"lat": 10.0145, "lng": 20.001},
                   {"lat": 10.0145, "lng": 20.0055}, {"lat": 10.01, "lng": 20.0055}, {"lat": 10.01, "lng": 20.001},
                   {"lat": 10.01, "lng": 20.0}]},
    {"slug": "psn-line", "name": "PSN Line", "course_shape": "point_to_point", "surface": "road", "difficulty": null,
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
    p_j, '00000000-0000-0000-0000-0000000a5b01', '00000000-0000-0000-0000-0000000a5a01', true) l;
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
select col_type_is('public', 'park_courses', 'short_name', 'text', 'park_courses.short_name is text');
select col_is_null('public', 'park_courses', 'short_name', 'park_courses.short_name is nullable');

create function pg_temp.with_short(p_short jsonb) returns jsonb language sql as $$
  select jsonb_set((select j from manifests where k = 'base'), '{courses,1,short_name}', p_short);
$$;

create function pg_temp.shorts() returns text[] language sql as $$
  select array_agg(pc.slug || ':' || coalesce(pc.short_name, '<null>') order by pc.slug)
    from park_courses pc join parks p on p.id = pc.park_id where p.slug = 'psn-test-park';
$$;

-- ── 1. A load writes the short name for the course that has one, and null for the rest ──
select pg_temp.load(1, pg_temp.with_short('"PSN Test 10K"'));
select is(
  pg_temp.shorts(),
  array['psn-10k:PSN Test 10K', 'psn-line:<null>', 'psn-loop:<null>'],
  'the course the payload names short stores it; a course without one stores null');

-- ── 2. A second identical load writes nothing ──
select pg_temp.load(2, pg_temp.with_short('"PSN Test 10K"'));
select is(
  pg_temp.actions(2),
  array['psn-10k:unchanged:false', 'psn-line:unchanged:false', 'psn-loop:unchanged:false'],
  'an identical re-load reports every course unchanged');

-- ── 3. A changed short name updates its course alone, with no backfill ──
select pg_temp.load(3, pg_temp.with_short('"PSN 10K"'));
select is(
  pg_temp.actions(3) || pg_temp.shorts(),
  array['psn-10k:updated:false', 'psn-line:unchanged:false', 'psn-loop:unchanged:false',
        'psn-10k:PSN 10K', 'psn-line:<null>', 'psn-loop:<null>'],
  'a short name that changed re-loads its course as updated, queues no backfill and is stored');

-- ── 4. A payload without one clears it, and a blank one is the same as none ──
select pg_temp.load(4, (select j from manifests where k = 'base'));
select is(
  pg_temp.actions(4) || pg_temp.shorts(),
  array['psn-10k:updated:false', 'psn-line:unchanged:false', 'psn-loop:unchanged:false',
        'psn-10k:<null>', 'psn-line:<null>', 'psn-loop:<null>'],
  'a payload that no longer gives a short name clears it');
select pg_temp.load(5, pg_temp.with_short('"  "'));
select is(
  pg_temp.actions(5),
  array['psn-10k:unchanged:false', 'psn-line:unchanged:false', 'psn-loop:unchanged:false'],
  'a blank short name is the same as none');

-- ── 5. The column refuses what the build would ──
select throws_ok(
  $$ update park_courses set short_name = repeat('a', 33) where slug = 'psn-10k' $$,
  '23514', null,
  'park_courses refuses a short name over 32 characters');
select throws_ok(
  $$ update park_courses set short_name = ' PSN 10K' where slug = 'psn-10k' $$,
  '23514', null,
  'park_courses refuses a padded short name');
select throws_ok(
  $$ update park_courses set short_name = '' where slug = 'psn-10k' $$,
  '23514', null,
  'park_courses refuses an empty short name');

-- ── 6. The read path: the course row carries the short name for a signed-out reader ──
select pg_temp.load(6, pg_temp.with_short('"PSN Test 10K"'));
set local role anon;
select is(
  (select pc.short_name from park_courses pc where pc.slug = 'psn-10k'),
  'PSN Test 10K',
  'anon reads the short name with the course row');
reset role;

select * from finish();
rollback;
