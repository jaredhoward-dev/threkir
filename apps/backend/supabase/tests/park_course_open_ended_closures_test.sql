-- Open-ended closures on park courses (migration 20280121100000, decisions
-- § 2872): a closure with no reopening date passes the closure-list check and
-- a malformed one still does not; the first-open-day walk ends at 'infinity'
-- inside one (and when a dated closure runs into one); the load and the sync
-- close the course `seasonal` with no reopening day and the open-ended flag,
-- an operator's opening holds, a reopening date set later is stored and
-- reopens the course on that day, a course the catalogue reopens after
-- removal takes its open-ended season afresh, and a dated closure ending beside
-- an open-ended one leaves the course seasonal until that one is dated.

begin;

select plan(27);

-- ── The closure list ──
select ok(private.park_course_seasonal_closures_ok(
  '[{"closed_from": null, "reopens_on": null}, {"closed_from": "2026-08-01", "reopens_on": null}]'),
  'an open-ended closure, in force or from a date, is a valid list');
select ok(not private.park_course_seasonal_closures_ok('[{"closed_from": null}]'),
  'a closure without reopens_on is refused: open-ended is written as null, never left out');
select ok(not private.park_course_seasonal_closures_ok('[{"closed_from": "11-01", "reopens_on": null}]'),
  'an open-ended closure may not start on a yearly MM-DD');
select ok(not private.park_course_seasonal_closures_ok('[{"closed_from": "2026-02-30", "reopens_on": null}]'),
  'an open-ended closure must start on a real day');
select ok(not private.park_course_seasonal_closures_ok('[{"closed_from": null, "reopens_on": 20270101}]'),
  'reopens_on is a date string or null');

-- ── The first open day ──
select is(private.park_course_season_reopens_on('[{"closed_from": null, "reopens_on": null}]', '2026-12-01'),
  'infinity'::date, 'inside an open-ended closure there is no reopening day');
select is(private.park_course_season_reopens_on('[{"closed_from": "2027-01-01", "reopens_on": null}]', '2026-12-01'),
  null::date, 'before an open-ended closure starts, the course is open');
select is(private.park_course_season_reopens_on(
  '[{"closed_from": null, "reopens_on": "2027-01-01"}, {"closed_from": "2027-01-01", "reopens_on": null}]',
  '2026-12-01'), 'infinity'::date, 'a dated closure that runs into an open-ended one has no reopening day');

-- ── The load and the sync ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000c5a5a', 'authenticated', 'authenticated', 'poe-owner@pla.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000c5b5a', '00000000-0000-0000-0000-0000000c5a5a', 'POE Official', 'poe-official', true);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000c5b5a';
reset role;
set local "request.jwt.claims" = '{}';

create temp table manifests (k text primary key, j jsonb not null);
insert into manifests (k, j) values
('base', $json${
  "park": {"slug": "poe-test-park", "name": "POE Test Park", "kind": "park", "agency": "usfs", "region_code": "US-VA",
           "country_code": "US", "timezone": "America/New_York", "website_url": "https://example.org/poe"},
  "region": "POE Test Park, Virginia",
  "attribution": "© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP",
  "courses": [
    {"slug": "poe-loop", "name": "POE Loop", "course_shape": "loop", "surface": "trail", "difficulty": null,
     "geometry_source": "osm", "source_ref": "way/1", "source_checked_at": "2026-11-10",
     "distance_m": 1990, "elevation_m": 4, "official_distance_m": null, "description": null,
     "laps": 1, "checkpoints": [], "shared_use": null, "seasonal_closures": [],
     "waypoints": [{"lat": 16.0, "lng": 26.0}, {"lat": 16.0045, "lng": 26.0}, {"lat": 16.0045, "lng": 26.0045},
                   {"lat": 16.0, "lng": 26.0045}, {"lat": 16.0, "lng": 26.0}]}
  ]
}$json$::jsonb);
insert into manifests (k, j)
select 'open_ended', jsonb_set(j, '{courses,0,seasonal_closures}', '[{"closed_from": null, "reopens_on": null}]')
  from manifests where k = 'base';
insert into manifests (k, j)
select 'malformed', jsonb_set(j, '{courses,0,seasonal_closures}', '[{"closed_from": null}]')
  from manifests where k = 'base';

-- The park's own calendar day, which the sync reads.
create function pg_temp.today() returns date language sql as $$
  select (now() at time zone 'America/New_York')::date;
$$;

create function pg_temp.load(p_j jsonb) returns void language plpgsql as $$
begin
  perform private.load_park_catalogue(
    p_j, '00000000-0000-0000-0000-0000000c5b5a', '00000000-0000-0000-0000-0000000c5a5a', false);
end;
$$;

create function pg_temp.state() returns text language sql as $$
  select pc.status || ':' || coalesce(pc.season_reopens_on::text, '-') || ':' || pc.season_open_ended::text
    from park_courses pc where pc.slug = 'poe-loop';
$$;

create function pg_temp.set_closures(p_closures jsonb) returns void language sql as $$
  update park_courses set seasonal_closures = p_closures where slug = 'poe-loop';
$$;
create function pg_temp.sync() returns void language sql as $$
  select private.sync_park_course_seasons((select id from parks where slug = 'poe-test-park'));
$$;

select pg_temp.load((select j from manifests where k = 'base'));
select is(pg_temp.state(), 'open:-:false', 'a course with no closures loads open');

select pg_temp.load((select j from manifests where k = 'open_ended'));
select is(pg_temp.state(), 'seasonal:-:true',
  'an open-ended closure makes the course seasonal, with no reopening day and the open-ended flag');
select is(
  (select a.action || ':' || a.status_before || ':' || coalesce(a.actor_id::text, '-') || ':' || a.note
     from park_course_status_actions a join park_courses pc on pc.id = a.park_course_id
    where pc.slug = 'poe-loop' order by a.id desc limit 1),
  'close:open:-:Closure with no reopening date yet.',
  'the close is logged with no actor and says no reopening date is set');

select pg_temp.sync();
select is(pg_temp.state(), 'seasonal:-:true', 'the next sync leaves it as it is');

-- An operator opens it inside the closure: it holds until the next boundary.
update park_courses set status = 'open' where slug = 'poe-loop';
select pg_temp.sync();
select is(pg_temp.state(), 'open:-:true', 'a course opened inside an open-ended closure stays open');
update park_courses set status = 'seasonal' where slug = 'poe-loop';

-- A reopening date set later is stored, and the course reopens on that day.
select pg_temp.set_closures(jsonb_build_array(jsonb_build_object(
  'closed_from', null, 'reopens_on', to_char(pg_temp.today() + 5, 'YYYY-MM-DD'))));
select pg_temp.sync();
select is(pg_temp.state(), 'seasonal:' || (pg_temp.today() + 5)::text || ':false',
  'giving the closure a reopening date stores it and keeps the course seasonal');
select pg_temp.set_closures(jsonb_build_array(jsonb_build_object(
  'closed_from', null, 'reopens_on', to_char(pg_temp.today(), 'YYYY-MM-DD'))));
select pg_temp.sync();
select is(pg_temp.state(), 'open:-:false', 'on the reopening day the course is open');

-- An open-ended closure that starts later leaves the course open until then.
select pg_temp.set_closures(jsonb_build_array(jsonb_build_object(
  'closed_from', to_char(pg_temp.today() + 3, 'YYYY-MM-DD'), 'reopens_on', null)));
select pg_temp.sync();
select is(pg_temp.state(), 'open:-:false', 'an open-ended closure that has not started leaves the course open');
select pg_temp.set_closures(jsonb_build_array(jsonb_build_object(
  'closed_from', to_char(pg_temp.today(), 'YYYY-MM-DD'), 'reopens_on', null)));
select pg_temp.sync();
select is(pg_temp.state(), 'seasonal:-:true', 'from its first day it closes the course');

-- A closed course is never made seasonal, but the boundary is recorded.
update park_courses set status = 'closed', status_note = 'Closed for the test.', season_open_ended = false
 where slug = 'poe-loop';
select pg_temp.sync();
select is(pg_temp.state(), 'closed:-:true', 'entering an open-ended closure never makes a closed course seasonal');

-- A course the catalogue reopens after removal takes its closure afresh.
update park_courses set status_note = 'Removed from the park catalogue.' where slug = 'poe-loop';
select pg_temp.load((select j from manifests where k = 'open_ended'));
select is(pg_temp.state(), 'seasonal:-:true',
  'a course the catalogue puts back inside an open-ended closure loads seasonal');

-- A dated closure and an open-ended one on the same course (the North Rim's
-- winter closure and its Transept closure, decisions § 2872): the dated one
-- ending leaves the course seasonal with no day, and only dating the
-- open-ended one reopens it.
select pg_temp.load((select j from manifests where k = 'base'));
select is(pg_temp.state(), 'open:-:false', 'a load with no closures reopens the course');
select pg_temp.load((select jsonb_set(j, '{courses,0,seasonal_closures}', jsonb_build_array(
    jsonb_build_object('closed_from', to_char(pg_temp.today() - 10, 'YYYY-MM-DD'),
                       'reopens_on', to_char(pg_temp.today() + 5, 'YYYY-MM-DD')),
    jsonb_build_object('closed_from', null, 'reopens_on', null)))
  from manifests where k = 'base'));
select is(pg_temp.state(), 'seasonal:-:true',
  'a dated closure in force beside an open-ended one loads seasonal with no reopening day');
select pg_temp.set_closures(jsonb_build_array(
  jsonb_build_object('closed_from', to_char(pg_temp.today() - 10, 'YYYY-MM-DD'),
                     'reopens_on', to_char(pg_temp.today() - 1, 'YYYY-MM-DD')),
  jsonb_build_object('closed_from', null, 'reopens_on', null)));
select pg_temp.sync();
select is(pg_temp.state(), 'seasonal:-:true',
  'when the dated closure ends the open-ended one keeps the course seasonal, with no day stored');
select pg_temp.set_closures(jsonb_build_array(
  jsonb_build_object('closed_from', to_char(pg_temp.today() - 10, 'YYYY-MM-DD'),
                     'reopens_on', to_char(pg_temp.today() - 1, 'YYYY-MM-DD')),
  jsonb_build_object('closed_from', null, 'reopens_on', to_char(pg_temp.today() - 1, 'YYYY-MM-DD'))));
select pg_temp.sync();
select is(pg_temp.state(), 'open:-:false',
  'dating the open-ended closure in the past reopens the course');

select throws_ok(
  $$select pg_temp.load((select j from manifests where k = 'malformed'))$$,
  '22023', null,
  'the load refuses a closure with no reopens_on key');
select throws_ok(
  $$update park_courses set seasonal_closures = '[{"closed_from": "11-01", "reopens_on": null}]' where slug = 'poe-loop'$$,
  '23514', null,
  'the CHECK refuses an open-ended closure from a yearly day');
select lives_ok(
  $$update park_courses set seasonal_closures = '[{"closed_from": "2026-08-01", "reopens_on": null}]' where slug = 'poe-loop'$$,
  'the CHECK accepts an open-ended closure');

select is(
  (select count(*)::int from information_schema.columns
    where table_schema = 'public' and table_name = 'park_courses' and column_name = 'season_open_ended'
      and is_nullable = 'NO' and column_default = 'false'),
  1, 'season_open_ended is a not-null boolean defaulting to false');

select * from finish();
rollback;
