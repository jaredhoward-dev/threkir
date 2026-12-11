-- Pins the course line survey's SQL half (migrations 20280131120000,
-- 20280131120100 and 20280131120200, issue #1588, decisions § 2925).
--
--   1-5.   Gate off: the sweep queues nothing, an effort on a public run
--          queues nothing, the source is null, and the write stores nothing.
--   6-7.   Gate on, four runners with a public effort: under the floor, so
--          the sweep still queues nothing; the fifth runner's effort queues
--          one job for the course.
--   8.     A survey queued by an effort is scheduled an hour out.
--   9-10.  One queued job per course: the sweep adds none while it waits, and
--          queues the next once it has been claimed.
--   11.    An effort on a private run queues nothing.
--   12-15. The source: one run per runner (the most recent), public runs
--          only, with the matcher version and the line's md5.
--   16-17. A public run that was imported does not count on a board, so its
--          effort queues nothing and its runner is not in the source.
--   18-19. A failed enqueue is a warning: the effort still saves.
--   20-25. The write: a station with four runners is not written and one with
--          five is, a station with no offset is dropped, a second write
--          replaces the first, and another line version is kept beside it.
--   26-29. The floor is the table's own CHECK; repeated stations, a non-array
--          payload and an unknown course are refused.
--   30-37. anon and authenticated can neither read nor write the table nor
--          call the functions.
--   38-39. The service role reads the source and the table.

begin;
select plan(39);

create temporary table cls_runner (n int primary key, id uuid, is_public boolean) on commit drop;
insert into cls_runner (n, id, is_public)
select g, ('c1500000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, g <> 6
  from generate_series(1, 8) g;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select id, 'authenticated', 'authenticated', 'survey-' || n || '@cls.local', '', now(), now() from cls_runner;
insert into user_profiles (id, display_name)
select id, 'Survey Runner ' || n from cls_runner;
select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('c15a0000-0000-0000-0000-0000000000d1', 'CLS Loop',
        '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true);
insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('c15a0000-0000-0000-0000-0000000000e1', 'cls-park', 'CLS Park',
        'state', 'US-VA', 'US', 'America/New_York', true);
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('c15a0000-0000-0000-0000-0000000000f1', 'c15a0000-0000-0000-0000-0000000000e1',
        'c15a0000-0000-0000-0000-0000000000d1', 'cls-loop', 'loop', 'osm');

-- Run n of runner n; runners 1 and 2 also have an older public run (n = 0
-- and n = 9).
create temporary table cls_run (n int primary key, id uuid, user_id uuid, started_at timestamptz, is_public boolean) on commit drop;
insert into cls_run (n, id, user_id, started_at, is_public)
select r.n, ('c15b0000-0000-0000-0000-' || lpad(r.n::text, 12, '0'))::uuid, r.id,
       '2026-09-10 09:00:00+00'::timestamptz + make_interval(days => r.n), r.is_public
  from cls_runner r
union all
select 0, 'c15b0000-0000-0000-0000-000000000000'::uuid, r.id, '2026-09-01 09:00:00+00', true
  from cls_runner r where r.n = 1
union all
select 9, 'c15b0000-0000-0000-0000-000000000009'::uuid, r.id, '2026-09-02 09:00:00+00', true
  from cls_runner r where r.n = 2;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, is_public)
select id, user_id, started_at, 5000, 1800, 'app', 'run', user_id::text || '/' || id::text || '.json.gz', is_public
  from cls_run;
update runs set metadata = jsonb_build_object('import_provenance', 'file')
 where id = (select id from cls_run where n = 8);

create function pg_temp.effort(p_n int) returns void language sql as $f$
  insert into public.global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
  select 'c15a0000-0000-0000-0000-0000000000d1', id, user_id, 150, started_at from cls_run where n = p_n;
$f$;
create function pg_temp.queued() returns bigint language sql as $f$
  select count(*) from public.jobs
   where kind = 'course_line_survey' and status = 'queued'
     and payload ->> 'course_id' = 'c15a0000-0000-0000-0000-0000000000f1';
$f$;

-- ── gate off ──────────────────────────────────────────────────────────────

select pg_temp.effort(0);
select pg_temp.effort(1);
select pg_temp.effort(2);
select pg_temp.effort(3);
select pg_temp.effort(4);

select is(public.enqueue_course_line_surveys(), 0, 'gate off: the weekly sweep queues nothing');
select is(pg_temp.queued(), 0::bigint, 'gate off: an effort on a public run queues no survey');
select is(public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1'), null,
  'gate off: the source hands the worker nothing');
select is(
  public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v1',
    '[{"station_m":0,"runners":9,"median_offset_m":1.5,"iqr_m":2}]'::jsonb),
  0, 'gate off: the write reports no row');
select is((select count(*) from public.park_course_line_surveys), 0::bigint, 'gate off: the write stored nothing');

update private.feature_flags set enabled = true where name = 'park_course_line_survey';

-- ── enqueue ───────────────────────────────────────────────────────────────

select public.enqueue_course_line_surveys();
select is(pg_temp.queued(), 0::bigint,
  'four runners with a public effort are under the floor: the sweep does not queue the course');

select pg_temp.effort(5);
select is(pg_temp.queued(), 1::bigint, 'the fifth runner''s public effort queues one survey of the course');
select ok(
  (select min(scheduled_at) from public.jobs
    where kind = 'course_line_survey' and status = 'queued'
      and payload ->> 'course_id' = 'c15a0000-0000-0000-0000-0000000000f1') > now() + interval '59 minutes',
  'a survey queued by a new effort waits an hour, so a busy morning is one survey');

select public.enqueue_course_line_surveys();
select is(pg_temp.queued(), 1::bigint, 'a course with a survey already queued is not queued twice');

update public.jobs set status = 'running'
 where kind = 'course_line_survey' and payload ->> 'course_id' = 'c15a0000-0000-0000-0000-0000000000f1';
select public.enqueue_course_line_surveys();
select is(pg_temp.queued(), 1::bigint, 'once the queued survey is claimed the sweep queues the next');

update public.jobs set status = 'done'
 where kind = 'course_line_survey' and payload ->> 'course_id' = 'c15a0000-0000-0000-0000-0000000000f1';
select pg_temp.effort(6);
select is(pg_temp.queued(), 0::bigint, 'an effort on a private run queues no survey');

-- ── the source ────────────────────────────────────────────────────────────

select pg_temp.effort(7);

select is(
  (select array_agg(e ->> 'run_id' order by e ->> 'run_id')
     from jsonb_array_elements(public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') -> 'runs') e),
  (select array_agg(id::text order by id::text) from cls_run where n in (1, 2, 3, 4, 5, 7)),
  'the source lists one run per runner, the most recent, and only public runs');
select is(
  (select count(*) from jsonb_array_elements(public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') -> 'runs') e
    where e ->> 'user_id' = (select id::text from cls_runner where n = 6)),
  0::bigint, 'the runner whose only run is private is not in the source');
select is(
  (select array_agg(k order by k)
     from jsonb_object_keys(public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') -> 'runs' -> 0) k),
  array['run_id', 'started_at', 'track_url', 'user_id'],
  'a source run carries the run, its owner, its track path and its start');
select is(
  (select row(s ->> 'matcher_version', s ->> 'line_version', s ->> 'laps')::text
     from public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') s),
  row(private.segment_matcher_version()::text,
      md5('[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]'::jsonb::text), '1')::text,
  'the source names the deployed matcher version, the line''s md5 and the laps');

update public.jobs set status = 'done'
 where kind = 'course_line_survey' and payload ->> 'course_id' = 'c15a0000-0000-0000-0000-0000000000f1';
select pg_temp.effort(8);
select is(pg_temp.queued(), 0::bigint, 'an effort on an imported public run queues no survey');
select is(
  (select count(*) from jsonb_array_elements(public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') -> 'runs') e
    where e ->> 'user_id' = (select id::text from cls_runner where n = 8)),
  0::bigint, 'a runner whose only public run was imported is not in the source');

-- A survey that cannot be queued never costs a runner their time.
create or replace function private.enqueue_course_line_survey(p_course_id uuid default null)
returns integer language plpgsql as $f$ begin raise exception 'queue down'; end $f$;
select lives_ok($$ select pg_temp.effort(9) $$, 'an effort still saves when its survey cannot be queued');
select is(
  (select count(*) from public.global_segment_efforts
    where run_id = 'c15b0000-0000-0000-0000-000000000009'),
  1::bigint, 'and the effort is stored');

-- ── the write ─────────────────────────────────────────────────────────────

select is(
  public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v1',
    '[{"station_m":0,"runners":4,"median_offset_m":3.0,"iqr_m":1.0},
      {"station_m":10,"runners":5,"median_offset_m":-4.25,"iqr_m":2.5},
      {"station_m":20,"runners":7,"median_offset_m":null,"iqr_m":null}]'::jsonb),
  1, 'of a station with four runners, one with five and one with no offset, one row is written');
select is(
  (select row(station_m, runners, median_offset_m, iqr_m, matcher_version, line_version)::text
     from public.park_course_line_surveys where park_course_id = 'c15a0000-0000-0000-0000-0000000000f1'),
  row(10, 5, -4.25::numeric, 2.5::numeric, 4::smallint, 'v1')::text,
  'the row written is the five-runner station');
select is(
  (select count(*) from public.park_course_line_surveys where station_m = 0),
  0::bigint, 'the four-runner station is not written');

select is(
  public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v1',
    '[{"station_m":30,"runners":6,"median_offset_m":0.5,"iqr_m":1.0},
      {"station_m":40,"runners":6,"median_offset_m":0.75,"iqr_m":1.0}]'::jsonb),
  2, 'a second survey of the same version pair writes its two stations');
select is(
  (select string_agg(station_m::text, ',' order by station_m) from public.park_course_line_surveys),
  '30,40', 'and replaces the first survey''s rows');

select public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v2',
  '[{"station_m":30,"runners":5,"median_offset_m":0,"iqr_m":0}]'::jsonb);
select is(
  (select string_agg(line_version || '@' || station_m, ',' order by line_version, station_m) from public.park_course_line_surveys),
  'v1@30,v1@40,v2@30', 'another line version is kept beside it');

select throws_ok(
  $$ insert into public.park_course_line_surveys (park_course_id, matcher_version, line_version, station_m, runners, median_offset_m, iqr_m)
     values ('c15a0000-0000-0000-0000-0000000000f1', 4, 'v3', 0, 4, 1, 1) $$,
  '23514', null, 'the table refuses a station with four runners whatever writes it');
select throws_ok(
  $$ select public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v1',
       '[{"station_m":30,"runners":6,"median_offset_m":0.5,"iqr_m":1.0},{"station_m":30,"runners":6,"median_offset_m":0.5,"iqr_m":1.0}]'::jsonb) $$,
  '22023', null, 'a station named twice is refused');
select throws_ok(
  $$ select public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v1', '{}'::jsonb) $$,
  '22023', null, 'a payload that is not an array is refused');
select throws_ok(
  $$ select public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000ff', 4, 'v1', '[]'::jsonb) $$,
  '23503', null, 'a course that does not exist is refused');

-- ── grants ────────────────────────────────────────────────────────────────

set local role anon;
select throws_ok($$ select 1 from public.park_course_line_surveys $$, '42501', null, 'anon cannot read the surveys');
select throws_ok(
  $$ insert into public.park_course_line_surveys (park_course_id, matcher_version, line_version, station_m, runners, median_offset_m, iqr_m)
     values ('c15a0000-0000-0000-0000-0000000000f1', 4, 'v9', 0, 5, 1, 1) $$,
  '42501', null, 'anon cannot write a survey');
select throws_ok(
  $$ select public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') $$,
  '42501', null, 'anon cannot call the source');
select throws_ok(
  $$ select public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v9', '[]'::jsonb) $$,
  '42501', null, 'anon cannot call the write');
reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1500000-0000-0000-0000-000000000001","role":"authenticated"}';
select throws_ok($$ select 1 from public.park_course_line_surveys $$, '42501', null, 'a signed-in runner cannot read the surveys');
select throws_ok(
  $$ select public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') $$,
  '42501', null, 'a signed-in runner cannot call the source');
select throws_ok(
  $$ select public.record_course_line_survey('c15a0000-0000-0000-0000-0000000000f1', 4, 'v9', '[]'::jsonb) $$,
  '42501', null, 'a signed-in runner cannot call the write');
select throws_ok(
  $$ select public.enqueue_course_line_surveys() $$,
  '42501', null, 'a signed-in runner cannot call the sweep');
reset role;

set local role service_role;
select is(
  jsonb_array_length(public.course_line_survey_source('c15a0000-0000-0000-0000-0000000000f1') -> 'runs'),
  6, 'the service role reads the source');
select is(
  (select count(*) from public.park_course_line_surveys),
  3::bigint, 'the service role reads the surveys');
reset role;

select * from finish();
rollback;
