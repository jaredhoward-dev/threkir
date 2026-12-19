-- Pins 20280223100400: the three event discovery reads say which park course
-- an event runs (issue #1627).
--
--   * happening_near: details.park_course on the event row;
--   * public_events_in_bbox and search_public_events: the park_course column;
--   * each in the shape of the event reads' park_course embed, so one parser
--     reads all three; null for an event naming no course, and for one whose
--     course's park is no longer active;
--   * a logged-out caller reads them.
--
-- Everything sits in the Southern Ocean, far from seed data and other suites.

begin;
select plan(12);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('0e5c0000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'edpc-owner@edpc.local', '', now(), now())
on conflict (id) do nothing;

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('0e5c3333-0000-0000-0000-000000000001', 'Discovery Lake Loop',
   '[{"lat":-62.0,"lng":-125.0},{"lat":-62.004,"lng":-125.0}]', 5000, true),
  ('0e5c3333-0000-0000-0000-000000000002', 'Discovery Ridge Loop',
   '[{"lat":-62.0,"lng":-125.0},{"lat":-62.004,"lng":-125.0}]', 8000, true);

insert into parks (id, slug, name, agency, kind, region_code, country_code, timezone, is_active)
values
  ('0e5c4444-0000-0000-0000-000000000001', 'edpc-live', 'Discovery Park', 'state', 'park', 'US-ZD', 'US', 'UTC', true),
  ('0e5c4444-0000-0000-0000-000000000002', 'edpc-later', 'Later Park', 'state', 'park', 'US-ZD', 'US', 'UTC', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values
  ('0e5c5555-0000-0000-0000-000000000001', '0e5c4444-0000-0000-0000-000000000001',
   '0e5c3333-0000-0000-0000-000000000001', 'lake-loop', 'loop', 'open', 'osm'),
  ('0e5c5555-0000-0000-0000-000000000002', '0e5c4444-0000-0000-0000-000000000002',
   '0e5c3333-0000-0000-0000-000000000002', 'ridge-loop', 'loop', 'open', 'osm');

insert into clubs (id, owner_id, name, slug, is_public, location_point)
values ('0e5c1111-0000-0000-0000-000000000001', '0e5c0000-0000-0000-0000-000000000001',
        'Discovery Course Club', 'edpc-club', true,
        ST_SetSRID(ST_MakePoint(-125.00, -62.01), 4326)::geography);

-- e1 runs the lake loop, e2 names no course, e3 runs the ridge loop, whose
-- park is staged again after the event chose it.
insert into events (id, club_id, title, category, starts_at, timezone, author_id, is_public, park_course_id)
values
  ('0e5c2222-0000-0000-0000-000000000001', '0e5c1111-0000-0000-0000-000000000001', 'Lake lap', 'run',
   date_trunc('hour', now()) + interval '2 days', 'UTC', '0e5c0000-0000-0000-0000-000000000001', true,
   '0e5c5555-0000-0000-0000-000000000001'),
  ('0e5c2222-0000-0000-0000-000000000002', '0e5c1111-0000-0000-0000-000000000001', 'No course lap', 'run',
   date_trunc('hour', now()) + interval '3 days', 'UTC', '0e5c0000-0000-0000-0000-000000000001', true,
   null),
  ('0e5c2222-0000-0000-0000-000000000003', '0e5c1111-0000-0000-0000-000000000001', 'Ridge lap', 'run',
   date_trunc('hour', now()) + interval '4 days', 'UTC', '0e5c0000-0000-0000-0000-000000000001', true,
   '0e5c5555-0000-0000-0000-000000000002');

update parks set is_active = false where id = '0e5c4444-0000-0000-0000-000000000002';

set local role anon;

-- 1-3. The course, whole, on each read.
select is(
  (select details->'park_course' from happening_near(-62.00, -125.00) where kind = 'event' and id = '0e5c2222-0000-0000-0000-000000000001'),
  jsonb_build_object(
    'id', '0e5c5555-0000-0000-0000-000000000001',
    'slug', 'lake-loop',
    'status', 'open',
    'season_reopens_on', null,
    'global_segments', jsonb_build_object('name', 'Discovery Lake Loop', 'distance_m', 5000),
    'parks', jsonb_build_object('name', 'Discovery Park', 'slug', 'edpc-live', 'region_code', 'US-ZD')
  ),
  'happening_near: an event row carries its course in the embed''s shape'
);

select is(
  (select park_course from public_events_in_bbox(-125.5, -62.5, -124.5, -61.5) where id = '0e5c2222-0000-0000-0000-000000000001'),
  (select details->'park_course' from happening_near(-62.00, -125.00) where kind = 'event' and id = '0e5c2222-0000-0000-0000-000000000001'),
  'public_events_in_bbox: the same course object'
);

select is(
  (select park_course from search_public_events(p_center_lng => -125.00, p_center_lat => -62.00, p_radius_m => 5000) where id = '0e5c2222-0000-0000-0000-000000000001'),
  (select details->'park_course' from happening_near(-62.00, -125.00) where kind = 'event' and id = '0e5c2222-0000-0000-0000-000000000001'),
  'search_public_events: the same course object'
);

-- 4-6. An event naming no course is still listed, with no course.
select is(
  (select jsonb_typeof(details->'park_course') from happening_near(-62.00, -125.00) where kind = 'event' and id = '0e5c2222-0000-0000-0000-000000000002'),
  'null',
  'happening_near: an event naming no course lists with a null course'
);

select ok(
  exists (select 1 from public_events_in_bbox(-125.5, -62.5, -124.5, -61.5) where id = '0e5c2222-0000-0000-0000-000000000002' and park_course is null),
  'public_events_in_bbox: an event naming no course lists with a null course'
);

select ok(
  exists (select 1 from search_public_events(p_center_lng => -125.00, p_center_lat => -62.00, p_radius_m => 5000) where id = '0e5c2222-0000-0000-0000-000000000002' and park_course is null),
  'search_public_events: an event naming no course lists with a null course'
);

-- 7-9. A course whose park is no longer active is not named, and the event
-- stays listed.
select is(
  (select jsonb_typeof(details->'park_course') from happening_near(-62.00, -125.00) where kind = 'event' and id = '0e5c2222-0000-0000-0000-000000000003'),
  'null',
  'happening_near: a course in a park that is not active is not named'
);

select ok(
  exists (select 1 from public_events_in_bbox(-125.5, -62.5, -124.5, -61.5) where id = '0e5c2222-0000-0000-0000-000000000003' and park_course is null),
  'public_events_in_bbox: a course in a park that is not active is not named'
);

select ok(
  exists (select 1 from search_public_events(p_center_lng => -125.00, p_center_lat => -62.00, p_radius_m => 5000) where id = '0e5c2222-0000-0000-0000-000000000003' and park_course is null),
  'search_public_events: a course in a park that is not active is not named'
);

reset role;

-- 10-12. The column the clients read, typed.
select is(
  (select pg_get_function_result('public.public_events_in_bbox(double precision, double precision, double precision, double precision, integer, integer)'::regprocedure)
     like '%park_course jsonb)'),
  true,
  'public_events_in_bbox returns park_course jsonb last'
);

select is(
  (select pg_get_function_result('public.search_public_events(text, text, text, text, text, text, double precision, double precision, double precision, integer)'::regprocedure)
     like '%park_course jsonb)'),
  true,
  'search_public_events returns park_course jsonb last'
);

select ok(
  not has_function_privilege('public', 'public.search_public_events(text, text, text, text, text, text, double precision, double precision, double precision, integer)', 'execute')
  and has_function_privilege('anon', 'public.search_public_events(text, text, text, text, text, text, double precision, double precision, double precision, integer)', 'execute')
  and has_function_privilege('anon', 'public.public_events_in_bbox(double precision, double precision, double precision, double precision, integer, integer)', 'execute'),
  'the recreated reads keep their grants: anon executes, PUBLIC does not'
);

select * from finish();
rollback;
