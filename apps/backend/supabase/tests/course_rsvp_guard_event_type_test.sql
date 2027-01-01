-- Pins migration 20280822100000: event_attendees_course_guard asks for a
-- course only on a run or cycle event.
--
--   1-2. A run and a cycle event with two courses refuse a going RSVP with no
--        course.
--   3-6. Once the event is a class or a social event, going and waitlisted
--        RSVPs land with no course.
--   7.   A course of another event is still refused on a class.
--   8.   Changing the type leaves the courses and the RSVPs' picks in place.
--   9.   Back as a run, a new RSVP with no course is refused again.

begin;
select plan(9);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('e8221000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated',
       'crg-' || n || '@evt.local', '', now(), now()
  from generate_series(1, 6) n;

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';

insert into clubs (id, owner_id, name, slug, is_public)
values ('e8221000-0000-0000-0000-0000000000c1',
        'e8221000-0000-0000-0000-000000000001', 'Course Type Club', 'course-type-c', true);

insert into club_members (club_id, user_id, role, status)
select 'e8221000-0000-0000-0000-0000000000c1',
       ('e8221000-0000-0000-0000-00000000000' || n)::uuid, 'member', 'active'
  from generate_series(2, 6) n;

insert into events (id, club_id, title, starts_at, author_id, is_public, category)
values
  ('e8221000-0000-0000-0000-0000000000e1', 'e8221000-0000-0000-0000-0000000000c1',
   'Two courses', '2099-09-01 08:00+00', 'e8221000-0000-0000-0000-000000000001', true, 'run'),
  ('e8221000-0000-0000-0000-0000000000e2', 'e8221000-0000-0000-0000-0000000000c1',
   'Another race', '2099-09-02 08:00+00', 'e8221000-0000-0000-0000-000000000001', true, 'run');

insert into event_courses (id, event_id, name, distance_m, sort_order)
values
  ('e8221000-0000-0000-0000-0000000000a1', 'e8221000-0000-0000-0000-0000000000e1', '10K', 10000, 0),
  ('e8221000-0000-0000-0000-0000000000a2', 'e8221000-0000-0000-0000-0000000000e1', '5K', 5000, 1),
  ('e8221000-0000-0000-0000-0000000000b1', 'e8221000-0000-0000-0000-0000000000e2', '10K', 10000, 0);

insert into event_attendees (event_id, user_id, status, instance_start, course_id)
values ('e8221000-0000-0000-0000-0000000000e1', 'e8221000-0000-0000-0000-000000000006',
        'going', '2099-09-01 08:00+00', 'e8221000-0000-0000-0000-0000000000a2');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e8221000-0000-0000-0000-000000000002","role":"authenticated"}';

select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('e8221000-0000-0000-0000-0000000000e1',
             'e8221000-0000-0000-0000-000000000002', 'going', '2099-09-01 08:00+00') $$,
  '23514',
  'event_course_required: pick a course for this event',
  'a run with two courses refuses a going RSVP with no course'
);

set local role service_role;
update events set category = 'cycle' where id = 'e8221000-0000-0000-0000-0000000000e1';
set local role authenticated;

select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('e8221000-0000-0000-0000-0000000000e1',
             'e8221000-0000-0000-0000-000000000002', 'going', '2099-09-01 08:00+00') $$,
  '23514',
  'event_course_required: pick a course for this event',
  'a cycle event with two courses refuses a going RSVP with no course'
);

set local role service_role;
update events set category = 'class' where id = 'e8221000-0000-0000-0000-0000000000e1';
set local role authenticated;

select lives_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('e8221000-0000-0000-0000-0000000000e1',
             'e8221000-0000-0000-0000-000000000002', 'going', '2099-09-01 08:00+00') $$,
  'a class that still has two courses takes a going RSVP with no course'
);

set local "request.jwt.claims" = '{"sub":"e8221000-0000-0000-0000-000000000003","role":"authenticated"}';
select lives_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('e8221000-0000-0000-0000-0000000000e1',
             'e8221000-0000-0000-0000-000000000003', 'waitlisted', '2099-09-01 08:00+00') $$,
  'a class that still has two courses takes a waitlisted RSVP with no course'
);

set local role service_role;
update events set category = 'social' where id = 'e8221000-0000-0000-0000-0000000000e1';
set local role authenticated;

set local "request.jwt.claims" = '{"sub":"e8221000-0000-0000-0000-000000000004","role":"authenticated"}';
select lives_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('e8221000-0000-0000-0000-0000000000e1',
             'e8221000-0000-0000-0000-000000000004', 'going', '2099-09-01 08:00+00') $$,
  'a social event that still has two courses takes a going RSVP with no course'
);

set local role service_role;
select is(
  (select string_agg(status || '/' || coalesce(course_id::text, 'none'), ',' order by user_id)
     from event_attendees
    where event_id = 'e8221000-0000-0000-0000-0000000000e1'
      and user_id in ('e8221000-0000-0000-0000-000000000002',
                      'e8221000-0000-0000-0000-000000000003',
                      'e8221000-0000-0000-0000-000000000004')),
  'going/none,waitlisted/none,going/none',
  'every accepted RSVP is stored as sent, with no course'
);
set local role authenticated;

set local "request.jwt.claims" = '{"sub":"e8221000-0000-0000-0000-000000000005","role":"authenticated"}';
select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start, course_id)
     values ('e8221000-0000-0000-0000-0000000000e1',
             'e8221000-0000-0000-0000-000000000005', 'going', '2099-09-01 08:00+00',
             'e8221000-0000-0000-0000-0000000000b1') $$,
  '23514',
  'event_course_mismatch: course e8221000-0000-0000-0000-0000000000b1 does not belong to event e8221000-0000-0000-0000-0000000000e1',
  'a course of another event is still refused when the event is not athletic'
);

set local role service_role;
update events set category = 'run' where id = 'e8221000-0000-0000-0000-0000000000e1';

select is(
  (select count(*)::text from event_courses
    where event_id = 'e8221000-0000-0000-0000-0000000000e1')
  || '/' ||
  (select course_id::text from event_attendees
    where event_id = 'e8221000-0000-0000-0000-0000000000e1'
      and user_id = 'e8221000-0000-0000-0000-000000000006'),
  '2/e8221000-0000-0000-0000-0000000000a2',
  'changing the type and back leaves the courses and a racer''s pick in place'
);

set local role authenticated;
select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('e8221000-0000-0000-0000-0000000000e1',
             'e8221000-0000-0000-0000-000000000005', 'going', '2099-09-01 08:00+00') $$,
  '23514',
  'event_course_required: pick a course for this event',
  'back as a run, an RSVP with no course is refused again'
);

select * from finish();
rollback;
