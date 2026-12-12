-- Pins park_course_line_spread (20280202110000, issue #1588 slice 4,
-- decisions § 2952): the run screen's one read of the line survey.
--
--   1.    Gate off: nothing is returned, even with rows stored.
--   2-3.  Gate on: the current line's stations, in order, station_m and
--         iqr_m only.
--   4.    A survey of an older line (another line_version) is not read.
--   5.    Only the newest matcher version surveyed for the line is read.
--   6.    A course in an inactive park returns nothing.
--   7.    anon may not call it (42501): survey data stays off the
--         logged-out surface.
--   8.    anon still cannot read the table itself.
--   9.    A signed-in runner may call it.

begin;
select plan(9);

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('c15c0000-0000-0000-0000-0000000000d1', 'CLSP Loop',
        '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true),
       ('c15c0000-0000-0000-0000-0000000000d2', 'CLSP Closed Park Loop',
        '[{"lat":38.0,"lng":-77.0},{"lat":38.004,"lng":-77.0}]', 450, true);
insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('c15c0000-0000-0000-0000-0000000000e1', 'clsp-park', 'CLSP Park',
        'state', 'US-VA', 'US', 'America/New_York', true),
       ('c15c0000-0000-0000-0000-0000000000e2', 'clsp-gone', 'CLSP Gone',
        'state', 'US-VA', 'US', 'America/New_York', false);
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('c15c0000-0000-0000-0000-0000000000f1', 'c15c0000-0000-0000-0000-0000000000e1',
        'c15c0000-0000-0000-0000-0000000000d1', 'clsp-loop', 'loop', 'osm'),
       ('c15c0000-0000-0000-0000-0000000000f2', 'c15c0000-0000-0000-0000-0000000000e2',
        'c15c0000-0000-0000-0000-0000000000d2', 'clsp-gone-loop', 'loop', 'osm');

create temporary table clsp_line (v text) on commit drop;
insert into clsp_line
select md5('[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]'::jsonb::text);

insert into public.park_course_line_surveys
  (park_course_id, matcher_version, line_version, station_m, runners, median_offset_m, iqr_m)
select 'c15c0000-0000-0000-0000-0000000000f1'::uuid, 4, v, 0, 6, 1.5, 3.0 from clsp_line
union all
select 'c15c0000-0000-0000-0000-0000000000f1', 4, v, 10, 9, -2.0, 12.5 from clsp_line
union all
select 'c15c0000-0000-0000-0000-0000000000f1', 3, v, 20, 9, -2.0, 40 from clsp_line
union all
select 'c15c0000-0000-0000-0000-0000000000f1', 4, 'an-older-line', 20, 9, 0, 30 from clsp_line
union all
select 'c15c0000-0000-0000-0000-0000000000f2', 4,
       md5('[{"lat":38.0,"lng":-77.0},{"lat":38.004,"lng":-77.0}]'::jsonb::text), 0, 9, 0, 20
  from clsp_line;

select is(
  (select count(*) from public.park_course_line_spread('c15c0000-0000-0000-0000-0000000000f1')),
  0::bigint, 'gate off: no spread is read');

update private.feature_flags set enabled = true where name = 'park_course_line_survey';

select is(
  (select string_agg(station_m || ':' || iqr_m, ',' order by station_m)
     from public.park_course_line_spread('c15c0000-0000-0000-0000-0000000000f1')),
  '0:3.0,10:12.5', 'gate on: the current line''s stations, in order');
select is(
  (select proargnames from pg_proc
    where proname = 'park_course_line_spread' and pronamespace = 'public'::regnamespace),
  array['p_course_id', 'station_m', 'iqr_m'],
  'it returns station_m and iqr_m only: no runner count, no offset');
select ok(
  not exists (select 1 from public.park_course_line_spread('c15c0000-0000-0000-0000-0000000000f1')
               where iqr_m = 30),
  'a survey of an older line is not read');
select ok(
  not exists (select 1 from public.park_course_line_spread('c15c0000-0000-0000-0000-0000000000f1')
               where iqr_m = 40),
  'an older matcher version of the same line is not read beside the newest');
select is(
  (select count(*) from public.park_course_line_spread('c15c0000-0000-0000-0000-0000000000f2')),
  0::bigint, 'a course in an inactive park returns nothing');

set local role anon;
select throws_ok(
  $$ select 1 from public.park_course_line_spread('c15c0000-0000-0000-0000-0000000000f1') $$,
  '42501', null, 'anon cannot call the spread read');
select throws_ok($$ select 1 from public.park_course_line_surveys $$, '42501', null,
  'anon still cannot read the survey table');
reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c15c0000-0000-0000-0000-000000000001","role":"authenticated"}';
select is(
  (select count(*) from public.park_course_line_spread('c15c0000-0000-0000-0000-0000000000f1')),
  2::bigint, 'a signed-in runner reads the spread');
reset role;

select * from finish();
rollback;
