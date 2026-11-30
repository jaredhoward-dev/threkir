-- Seasonal closures on park courses (migration 20280114120000, decisions
-- § 2659): the closure-list check, the reopening day a closure gives on a
-- park-local day, the catalogue load writing the closures and deriving the
-- `seasonal` status, the sync leaving a closed course alone, and the hourly job.

begin;

select plan(18);

-- ── The closure list ──
select ok(private.park_course_seasonal_closures_ok(
  '[{"closed_from": "11-01", "reopens_on": "05-15"}, {"closed_from": null, "reopens_on": "2027-03-31"}]'),
  'a yearly season and a one-off closure in force are a valid list');
select ok(not private.park_course_seasonal_closures_ok('[{"closed_from": "02-29", "reopens_on": "05-15"}]'),
  'a yearly season may not turn on 02-29');
select ok(not private.park_course_seasonal_closures_ok('[{"closed_from": "2027-04-01", "reopens_on": "2027-03-31"}]'),
  'a one-off closure must start before it reopens');
select ok(not private.park_course_seasonal_closures_ok('[{"reopens_on": "2027-03-31", "note": "x"}]'),
  'a closure carries only closed_from and reopens_on');

-- ── The reopening day ──
select is(private.park_course_season_reopens_on('[{"closed_from": "11-01", "reopens_on": "05-15"}]', '2027-01-10'),
  '2027-05-15'::date, 'inside a season that wraps the new year, it reopens this spring');
select is(private.park_course_season_reopens_on('[{"closed_from": "11-01", "reopens_on": "05-15"}]', '2026-11-20'),
  '2027-05-15'::date, 'before the new year, it reopens next spring');
select is(private.park_course_season_reopens_on('[{"closed_from": "11-01", "reopens_on": "05-15"}]', '2026-07-01'),
  null::date, 'outside the season there is no reopening day');
select is(private.park_course_season_reopens_on('[{"closed_from": "05-15", "reopens_on": "09-30"}]', '2026-09-30'),
  null::date, 'the reopening day itself is open');
select is(private.park_course_season_reopens_on('[{"closed_from": null, "reopens_on": "2027-03-31"}]', '2026-12-01'),
  '2027-03-31'::date, 'a one-off closure in force reopens on its date');

-- ── The load ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000c5a59', 'authenticated', 'authenticated', 'pss-owner@pla.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000c5b59', '00000000-0000-0000-0000-0000000c5a59', 'PSS Official', 'pss-official', true);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000c5b59';
reset role;
set local "request.jwt.claims" = '{}';

create temp table manifests (k text primary key, j jsonb not null);
insert into manifests (k, j) values
('base', $json${
  "park": {"slug": "pss-test-park", "name": "PSS Test Park", "kind": "park", "agency": "usfs", "region_code": "US-VA",
           "country_code": "US", "timezone": "America/New_York", "website_url": "https://example.org/pss"},
  "region": "PSS Test Park, Virginia",
  "attribution": "© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP",
  "courses": [
    {"slug": "pss-loop", "name": "PSS Loop", "course_shape": "loop", "surface": "trail", "difficulty": null,
     "geometry_source": "osm", "source_ref": "way/1", "source_checked_at": "2026-11-10",
     "distance_m": 1990, "elevation_m": 4, "official_distance_m": null, "description": null,
     "laps": 1, "checkpoints": [], "shared_use": null, "seasonal_closures": [],
     "waypoints": [{"lat": 12.0, "lng": 22.0}, {"lat": 12.0045, "lng": 22.0}, {"lat": 12.0045, "lng": 22.0045},
                   {"lat": 12.0, "lng": 22.0045}, {"lat": 12.0, "lng": 22.0}]}
  ]
}$json$::jsonb);
-- A one-off closure in force, reopening 30 days from now whatever day CI runs.
insert into manifests (k, j)
select 'closed', jsonb_set(j, '{courses,0,seasonal_closures}',
  jsonb_build_array(jsonb_build_object('closed_from', null, 'reopens_on', to_char(current_date + 30, 'YYYY-MM-DD'))))
  from manifests where k = 'base';
insert into manifests (k, j)
select 'malformed', jsonb_set(j, '{courses,0,seasonal_closures}', '[{"closed_from": "11-01", "reopens_on": "spring"}]')
  from manifests where k = 'base';

create temp table loads (n int, course_slug text, park_course_id uuid, global_segment_id uuid, route_id uuid,
                         action text, backfill_job_id bigint);

create function pg_temp.load(p_n int, p_j jsonb) returns void language sql as $$
  insert into loads
  select p_n, l.* from private.load_park_catalogue(
    p_j, '00000000-0000-0000-0000-0000000c5b59', '00000000-0000-0000-0000-0000000c5a59', true) l;
  update jobs set status = 'done'
   where kind = 'segment_match' and status = 'queued'
     and id in (select backfill_job_id from loads where n = p_n);
$$;

create function pg_temp.state() returns text language sql as $$
  select pc.status || ':' || coalesce(pc.season_reopens_on::text, '-') || ':' || jsonb_array_length(pc.seasonal_closures)
    from park_courses pc join parks p on p.id = pc.park_id
   where p.slug = 'pss-test-park' and pc.slug = 'pss-loop';
$$;

select pg_temp.load(1, (select j from manifests where k = 'base'));
select is(pg_temp.state(), 'open:-:0', 'a course with no closures loads open');

select pg_temp.load(2, (select j from manifests where k = 'closed'));
select is(
  (select action || ':' || (backfill_job_id is not null)::text from loads where n = 2),
  'updated:false',
  'adding a closure reports the course updated and queues no backfill');
select is(pg_temp.state(), 'seasonal:' || (current_date + 30)::text || ':1',
  'the load stores the closure and sets the course seasonal with its reopening day');

select pg_temp.load(3, (select j from manifests where k = 'closed'));
select is((select action from loads where n = 3), 'unchanged', 'the same manifest again writes nothing');

select pg_temp.load(4, (select j from manifests where k = 'base'));
select is(pg_temp.state(), 'open:-:0', 'a manifest that drops the closure reopens the course');

select pg_temp.load(5, (select j from manifests where k = 'closed'));
update park_courses set status = 'closed', status_note = 'Closed for the test.' where slug = 'pss-loop';
select private.sync_park_course_seasons();
select is(pg_temp.state(), 'closed:' || (current_date + 30)::text || ':1',
  'the season sync never touches a closed course');

select throws_ok(
  $$select pg_temp.load(6, (select j from manifests where k = 'malformed'))$$,
  '22023', null,
  'the load refuses a malformed closure list');

select throws_ok(
  $$update park_courses set seasonal_closures = '[{"reopens_on": "05-15"}]' where slug = 'pss-loop'$$,
  '23514', null,
  'the CHECK refuses a yearly season with no start');

select is((select schedule from cron.job where jobname = 'sync-park-course-seasons'), '19 * * * *',
  'the season sync runs hourly');

select * from finish();
rollback;
