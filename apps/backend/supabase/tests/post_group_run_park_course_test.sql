-- Pins 20280221100500: a posted group run can name the park course it runs
-- (issue #1627).
--
--   * post_group_run stores p_park_course_id on the run's event;
--   * a course that is not live is refused (23514 event_park_course_not_live)
--     and the refused post leaves no host club behind;
--   * a post naming no course stores none.
--
-- Everything sits in the Southern Ocean (-63, -152), apart from the
-- clubless_group_runs suite's (-61, -150) and the pace suite's (-62, -151).

begin;
select plan(5);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('d2e60000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'course@pgrpc.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name) values
  ('d2e60000-0000-0000-0000-000000000001', 'Course Host')
on conflict (id) do update set display_name = excluded.display_name;

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('d2e63333-0000-0000-0000-000000000001', 'Posted Lake Loop',
   '[{"lat":-63.0,"lng":-152.0},{"lat":-63.004,"lng":-152.0}]', 5000, true),
  ('d2e63333-0000-0000-0000-000000000002', 'Posted Closed Loop',
   '[{"lat":-63.0,"lng":-152.0},{"lat":-63.004,"lng":-152.0}]', 5000, true);

insert into parks (id, slug, name, agency, kind, region_code, country_code, timezone, is_active)
values ('d2e64444-0000-0000-0000-000000000001', 'pgrpc-park', 'Posted Course Park', 'state', 'park', 'US-ZP', 'US', 'UTC', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values
  ('d2e65555-0000-0000-0000-000000000001', 'd2e64444-0000-0000-0000-000000000001',
   'd2e63333-0000-0000-0000-000000000001', 'lake-loop', 'loop', 'open', 'osm'),
  ('d2e65555-0000-0000-0000-000000000002', 'd2e64444-0000-0000-0000-000000000001',
   'd2e63333-0000-0000-0000-000000000002', 'closed-loop', 'loop', 'closed', 'osm');

insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

create temporary table pgrpc (k text primary key, id uuid);
grant all on pgrpc to authenticated;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"d2e60000-0000-0000-0000-000000000001","role":"authenticated"}';

insert into pgrpc (k, id)
select 'course', post_group_run(p_title => 'Lake laps', p_weekday => 'SA', p_start_time => '08:00',
                                p_cadence => 'weekly', p_timezone => 'UTC', p_meet_label => 'Boathouse',
                                p_meet_lat => -63.00, p_meet_lng => -152.00, p_public_place_ack => true,
                                p_park_course_id => 'd2e65555-0000-0000-0000-000000000001');

insert into pgrpc (k, id)
select 'none', post_group_run(p_title => 'No course', p_weekday => 'SU', p_start_time => '08:00',
                              p_cadence => 'once', p_timezone => 'UTC', p_meet_label => 'Boathouse',
                              p_meet_lat => -63.00, p_meet_lng => -152.01, p_public_place_ack => true);

select throws_ok(
  $$ select post_group_run(p_title => 'Closed laps', p_weekday => 'MO', p_start_time => '08:00',
                           p_cadence => 'weekly', p_timezone => 'UTC', p_meet_label => 'Boathouse',
                           p_meet_lat => -63.00, p_meet_lng => -152.02, p_public_place_ack => true,
                           p_park_course_id => 'd2e65555-0000-0000-0000-000000000002') $$,
  '23514', 'event_park_course_not_live',
  'a course that is not live is refused'
);

reset role;

select is(
  (select park_course_id from events where id = (select id from pgrpc where k = 'course')),
  'd2e65555-0000-0000-0000-000000000001'::uuid,
  'the posted run names the course it was posted with'
);

select is(
  (select park_course_id from events where id = (select id from pgrpc where k = 'none')),
  null::uuid,
  'a run posted with no course names none'
);

select is(
  (select count(*)::int from clubs
    where owner_id = 'd2e60000-0000-0000-0000-000000000001' and kind = 'host'),
  2,
  'the refused post left no host club behind'
);

select is(
  (select count(*)::int from events where title = 'Closed laps'),
  0,
  'nor an event'
);

select * from finish();
rollback;
