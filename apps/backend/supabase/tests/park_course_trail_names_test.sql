-- park_courses.trail_names (migration 20280411100000, issue #1647, decisions
-- § DEC-CLOSURES): private.load_park_catalogue writes the names of the trails
-- a course walks and stores an empty list for a course the payload gives none;
-- an identical re-load writes nothing; a changed list re-loads as `updated`
-- with no backfill, because the course line did not move; one dropped from the
-- payload is cleared; and a list that is not one of names is refused.

begin;

select plan(10);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000a6a01', 'authenticated', 'authenticated', 'ptn-owner@ptn.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000a6b01', '00000000-0000-0000-0000-0000000a6a01', 'PTN Official', 'ptn-official', true);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000a6b01';
reset role;
set local "request.jwt.claims" = '{}';

-- A plain trail loop (laps 1), a two-lap race course and a point-to-point
-- course, for which laps say nothing (null).
create temp table manifests (k text primary key, j jsonb not null);
insert into manifests (k, j) values
('base', $json${
  "park": {"slug": "ptn-test-park", "name": "PTN Test Park", "kind": "park", "agency": "state", "region_code": "US-VA",
           "country_code": "US", "timezone": "America/New_York", "website_url": "https://example.org/ptn"},
  "region": "PTN Test Park, Virginia",
  "attribution": "© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP",
  "courses": [
    {"slug": "ptn-loop", "name": "PTN Loop", "course_shape": "loop", "surface": "trail", "difficulty": "easy",
     "geometry_source": "osm", "source_ref": "way/1", "source_checked_at": "2026-11-09",
     "distance_m": 1990, "elevation_m": 4, "official_distance_m": null, "description": "Run it clockwise.",
     "laps": 1, "checkpoints": [],
     "waypoints": [{"lat": 10.0, "lng": 20.0}, {"lat": 10.0045, "lng": 20.0}, {"lat": 10.0045, "lng": 20.0045},
                   {"lat": 10.0, "lng": 20.0045}, {"lat": 10.0, "lng": 20.0}]},
    {"slug": "ptn-10k", "name": "PTN 10K", "course_shape": "loop", "surface": "trail", "difficulty": null,
     "geometry_source": "osm", "source_ref": "way/2", "source_checked_at": "2026-11-09",
     "distance_m": 2200, "elevation_m": 0, "official_distance_m": 2200,
     "description": "Measures exactly 10 km: 2 laps of the loop.", "laps": 2, "checkpoints": [],
     "waypoints": [{"lat": 10.01, "lng": 20.0}, {"lat": 10.01, "lng": 20.001}, {"lat": 10.0145, "lng": 20.001},
                   {"lat": 10.0145, "lng": 20.0055}, {"lat": 10.01, "lng": 20.0055}, {"lat": 10.01, "lng": 20.001},
                   {"lat": 10.01, "lng": 20.0}]},
    {"slug": "ptn-line", "name": "PTN Line", "course_shape": "point_to_point", "surface": "road", "difficulty": null,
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
    p_j, '00000000-0000-0000-0000-0000000a6b01', '00000000-0000-0000-0000-0000000a6a01', true) l;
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
select col_type_is('public', 'park_courses', 'trail_names', 'text[]', 'park_courses.trail_names is text[]');
select col_not_null('public', 'park_courses', 'trail_names', 'park_courses.trail_names is never null');

create function pg_temp.with_trails(p_trails jsonb) returns jsonb language sql as $$
  select jsonb_set((select j from manifests where k = 'base'), '{courses,1,trail_names}', p_trails);
$$;

create function pg_temp.trails() returns text[] language sql as $$
  select array_agg(pc.slug || ':' || array_to_string(pc.trail_names, '/') order by pc.slug)
    from park_courses pc join parks p on p.id = pc.park_id where p.slug = 'ptn-test-park';
$$;

select pg_temp.load(1, pg_temp.with_trails('["Bluff Trail", "Ridge Trail"]'));
select is(
  pg_temp.trails(),
  array['ptn-10k:Bluff Trail/Ridge Trail', 'ptn-line:', 'ptn-loop:'],
  'a load writes the trails a course walks, and an empty list for one without');

select pg_temp.load(2, pg_temp.with_trails('["Bluff Trail", "Ridge Trail"]'));
select is(
  pg_temp.actions(2),
  array['ptn-10k:unchanged:false', 'ptn-line:unchanged:false', 'ptn-loop:unchanged:false'],
  'an identical re-load reports every course unchanged');

select pg_temp.load(3, pg_temp.with_trails('["Bluff Trail"]'));
select is(
  pg_temp.actions(3) || pg_temp.trails(),
  array['ptn-10k:updated:false', 'ptn-line:unchanged:false', 'ptn-loop:unchanged:false',
        'ptn-10k:Bluff Trail', 'ptn-line:', 'ptn-loop:'],
  'a changed list updates its course alone and queues no backfill');

select pg_temp.load(4, (select j from manifests where k = 'base'));
select is(pg_temp.trails(), array['ptn-10k:', 'ptn-line:', 'ptn-loop:'], 'a payload that no longer gives any clears them');

select throws_ok($$ select pg_temp.load(5, pg_temp.with_trails('"Bluff Trail"')) $$,
  '22023', null, 'a trail_names that is not a list is refused');
select throws_ok($$ select pg_temp.load(6, pg_temp.with_trails('["Bluff Trail", 5]')) $$,
  '22023', null, 'a name that is not text is refused');
select throws_ok($$ select pg_temp.load(7, pg_temp.with_trails('[" "]')) $$,
  '22023', null, 'a blank name is refused');
select throws_ok(
  $$ update park_courses set trail_names = array_fill('T'::text, array[61]) where slug = 'ptn-10k' $$,
  '23514', null, 'park_courses refuses more than 60 names');

select * from finish();
rollback;
