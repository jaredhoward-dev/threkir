-- Seasonal closures on park courses (migration 20280114120000, decisions
-- § 2660): the closure-list check, the first open day a closure list gives on a
-- park-local day (chaining closures that meet or overlap), the catalogue load
-- writing the closures and deriving the `seasonal` status, the sync acting on
-- season boundaries only (an operator's change between them holds, a closed
-- course is never reopened, each change is logged with no actor), the park's
-- own calendar day, the every-park call, and the hourly job.

begin;

select plan(36);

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

-- ── The first open day ──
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
select is(private.park_course_season_reopens_on(
  '[{"closed_from": "2027-01-01", "reopens_on": "2027-02-01"}, {"closed_from": "2027-02-01", "reopens_on": "2027-03-01"}]',
  '2027-01-15'), '2027-03-01'::date, 'a closure starting the day another reopens carries the closure on');
select is(private.park_course_season_reopens_on(
  '[{"closed_from": "2027-02-01", "reopens_on": "2027-03-01"}, {"closed_from": "2027-01-01", "reopens_on": "2027-02-10"}]',
  '2027-01-15'), '2027-03-01'::date, 'overlapping closures reopen when the last of them ends, in any order');
select is(private.park_course_season_reopens_on(
  '[{"closed_from": "11-01", "reopens_on": "01-15"}, {"closed_from": "01-15", "reopens_on": "03-01"}]',
  '2026-12-01'), '2027-03-01'::date, 'yearly seasons that meet across the new year chain');
select is(private.park_course_season_reopens_on(
  '[{"closed_from": "2027-01-01", "reopens_on": "2027-02-01"}, {"closed_from": "2027-02-02", "reopens_on": "2027-03-01"}]',
  '2027-01-15'), '2027-02-01'::date, 'a one-day gap between closures is an open day');

-- ── The load and the sync ──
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

-- Closures relative to whatever day CI runs: one in force reopening in 30
-- days, and one that starts in 10 days.
create function pg_temp.in_force() returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('closed_from', null, 'reopens_on', to_char(current_date + 30, 'YYYY-MM-DD')));
$$;
create function pg_temp.future() returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object(
    'closed_from', to_char(current_date + 10, 'YYYY-MM-DD'), 'reopens_on', to_char(current_date + 40, 'YYYY-MM-DD')));
$$;

insert into manifests (k, j)
select 'closed', jsonb_set(j, '{courses,0,seasonal_closures}', pg_temp.in_force()) from manifests where k = 'base';
insert into manifests (k, j)
select 'malformed', jsonb_set(j, '{courses,0,seasonal_closures}', '[{"closed_from": "11-01", "reopens_on": "spring"}]')
  from manifests where k = 'base';

-- Two parks a day apart: Kiritimati (UTC+14) and Pago Pago (UTC-11) never
-- share a calendar day. A closure reopening on Kiritimati's today has ended
-- there and is still in force in Pago Pago.
insert into manifests (k, j)
select 'east',
  jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(j,
    '{park,slug}', '"pss-east"'), '{park,timezone}', '"Pacific/Kiritimati"'),
    '{courses,0,slug}', '"pss-east-loop"'),
    '{courses,0,waypoints}', '[{"lat": 13.0, "lng": 23.0}, {"lat": 13.0045, "lng": 23.0}, {"lat": 13.0045, "lng": 23.0045}, {"lat": 13.0, "lng": 23.0045}, {"lat": 13.0, "lng": 23.0}]'),
    '{courses,0,seasonal_closures}',
    jsonb_build_array(jsonb_build_object('closed_from', null,
      'reopens_on', to_char((now() at time zone 'Pacific/Kiritimati')::date, 'YYYY-MM-DD'))))
  from manifests where k = 'base';
insert into manifests (k, j)
select 'west',
  jsonb_set(jsonb_set(jsonb_set(jsonb_set(j,
    '{park,slug}', '"pss-west"'), '{park,timezone}', '"Pacific/Pago_Pago"'),
    '{courses,0,slug}', '"pss-west-loop"'),
    '{courses,0,waypoints}', '[{"lat": 14.0, "lng": 24.0}, {"lat": 14.0045, "lng": 24.0}, {"lat": 14.0045, "lng": 24.0045}, {"lat": 14.0, "lng": 24.0045}, {"lat": 14.0, "lng": 24.0}]')
  from manifests where k = 'east';
insert into manifests (k, j)
select 'manual',
  jsonb_set(jsonb_set(jsonb_set(j,
    '{park,slug}', '"pss-manual"'), '{courses,0,slug}', '"pss-manual-loop"'),
    '{courses,0,waypoints}', '[{"lat": 15.0, "lng": 25.0}, {"lat": 15.0045, "lng": 25.0}, {"lat": 15.0045, "lng": 25.0045}, {"lat": 15.0, "lng": 25.0045}, {"lat": 15.0, "lng": 25.0}]')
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

create function pg_temp.state(p_slug text default 'pss-loop') returns text language sql as $$
  select pc.status || ':' || coalesce(pc.season_reopens_on::text, '-') || ':' || jsonb_array_length(pc.seasonal_closures)
    from park_courses pc where pc.slug = p_slug;
$$;

-- An operator's change, and a change to the closures, written directly.
create function pg_temp.set_status(p_status text) returns void language sql as $$
  update park_courses set status = p_status, status_note = case when p_status = 'closed' then 'Closed for the test.' end
   where slug = 'pss-loop';
$$;
create function pg_temp.set_closures(p_closures jsonb) returns void language sql as $$
  update park_courses set seasonal_closures = p_closures where slug = 'pss-loop';
$$;
create function pg_temp.sync() returns void language sql as $$
  select private.sync_park_course_seasons((select id from parks where slug = 'pss-test-park'));
$$;

select pg_temp.load(1, (select j from manifests where k = 'base'));
select is(pg_temp.state(), 'open:-:0', 'a course with no closures loads open');

select pg_temp.load(2, (select j from manifests where k = 'closed'));
select is(
  (select action || ':' || (backfill_job_id is not null)::text from loads where n = 2),
  'updated:false',
  'adding a closure reports the course updated and queues no backfill');
select is(pg_temp.state(), 'seasonal:' || (current_date + 30)::text || ':1',
  'the load stores the closure and sets the course seasonal as it enters its season');

select pg_temp.load(3, (select j from manifests where k = 'closed'));
select is((select action from loads where n = 3), 'unchanged', 'the same manifest again writes nothing');

select pg_temp.load(4, (select j from manifests where k = 'base'));
select is(pg_temp.state(), 'open:-:0', 'a manifest that drops the closure reopens the course');

-- An operator opens the course early in its season: it holds until the next boundary.
select pg_temp.load(5, (select j from manifests where k = 'closed'));
select pg_temp.set_status('open');
select pg_temp.sync();
select is(pg_temp.state(), 'open:' || (current_date + 30)::text || ':1',
  'a course opened inside its season stays open on the next sync');
select pg_temp.set_closures('[]');
select pg_temp.sync();
select is(pg_temp.state(), 'open:-:0', 'leaving the season keeps it open');
select pg_temp.set_closures(pg_temp.in_force());
select pg_temp.sync();
select is(pg_temp.state(), 'seasonal:' || (current_date + 30)::text || ':1',
  'the next season it enters makes it seasonal again');

-- An operator marks it seasonal outside its season: it holds until the next boundary.
select pg_temp.set_closures(pg_temp.future());
select pg_temp.sync();
select pg_temp.set_status('seasonal');
select pg_temp.sync();
select is(pg_temp.state(), 'seasonal:-:1', 'a course marked seasonal outside its season stays seasonal');
select pg_temp.set_closures(pg_temp.in_force());
select pg_temp.sync();
select is(pg_temp.state(), 'seasonal:' || (current_date + 30)::text || ':1',
  'entering the season keeps it seasonal and records the reopening day');
select pg_temp.set_closures('[]');
select pg_temp.sync();
select is(pg_temp.state(), 'open:-:0', 'leaving the season opens it');

-- A closure outranks a season: the boundary is recorded, the status is not touched.
select pg_temp.set_closures(pg_temp.in_force());
select pg_temp.sync();
select pg_temp.set_status('closed');
select pg_temp.set_closures('[]');
select pg_temp.sync();
select is(pg_temp.state(), 'closed:-:0', 'leaving the season never reopens a closed course');
select pg_temp.set_closures(pg_temp.in_force());
select pg_temp.sync();
select is(pg_temp.state(), 'closed:' || (current_date + 30)::text || ':1',
  'entering the season never makes a closed course seasonal');

select is(
  (select string_agg(a.action || ':' || a.status_before || ':' || coalesce(a.actor_id::text, '-'), ',' order by a.id)
     from park_course_status_actions a join park_courses pc on pc.id = a.park_course_id
    where pc.slug = 'pss-loop'),
  'close:open:-,reopen:seasonal:-,close:open:-,close:open:-,reopen:seasonal:-,reopen:seasonal:-,close:open:-',
  'every status the sync changes, and only those, is logged with no actor');

select throws_ok(
  $$select pg_temp.load(6, (select j from manifests where k = 'malformed'))$$,
  '22023', null,
  'the load refuses a malformed closure list');

select throws_ok(
  $$update park_courses set seasonal_closures = '[{"reopens_on": "05-15"}]' where slug = 'pss-loop'$$,
  '23514', null,
  'the CHECK refuses a yearly season with no start');

-- ── The park's own day, and the every-park call ──
select pg_temp.load(7, (select j from manifests where k = 'east'));
select pg_temp.load(8, (select j from manifests where k = 'west'));
select pg_temp.load(9, (select j from manifests where k = 'manual'));
select is(pg_temp.state('pss-east-loop'), 'open:-:1', 'where the reopening day has come, the course is open');
select is(pg_temp.state('pss-west-loop'),
  'seasonal:' || (now() at time zone 'Pacific/Kiritimati')::date::text || ':1',
  'a day behind, the same closure is still in force');

update park_courses set status = 'open', season_reopens_on = null where slug = 'pss-west-loop';
update park_courses set status = 'seasonal' where slug = 'pss-manual-loop';
-- The every-park call acts on every course in the database, so its return
-- counts any other data's boundaries too: read the changes it logged on this
-- suite's courses, and hold the return to the changes it logged in all.
create temp table pss_every_park as
select count(*)::int as logged_all,
       count(*) filter (where course_slug like 'pss-%')::int as logged_ours,
       null::integer as returned
  from park_course_status_actions where actor_id is null;
update pss_every_park set returned = private.sync_park_course_seasons();
select is(
  (select (select count(*)::int from park_course_status_actions
            where actor_id is null and course_slug like 'pss-%') - logged_ours
     from pss_every_park),
  1, 'the every-park call changes only the course at a boundary');
select is(
  (select returned from pss_every_park),
  (select (select count(*)::int from park_course_status_actions where actor_id is null) - logged_all
     from pss_every_park),
  'the every-park call returns the status changes it made');
select is(pg_temp.state('pss-west-loop'),
  'seasonal:' || (now() at time zone 'Pacific/Kiritimati')::date::text || ':1',
  'and makes it seasonal on its park''s day');
select is(pg_temp.state('pss-manual-loop'), 'seasonal:-:0',
  'a course set seasonal by hand with no closures is left alone');

select is((select schedule from cron.job where jobname = 'sync-park-course-seasons'), '19 * * * *',
  'the season sync runs hourly');

select * from finish();
rollback;
