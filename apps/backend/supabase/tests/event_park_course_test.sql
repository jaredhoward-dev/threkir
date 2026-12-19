-- An event names one park course, and one occurrence's course times
-- (migrations 20280223100000..100300, issue #1627, decisions § 3023).
--
-- Occurrence T = 2027-05-01 13:00Z of the one-off run e1 on course c1.
-- The last hex digit of a user id is what the assertions print.
--
--   user  going  effort start  secs  why it is (not) listed for outsider a
--   1     yes    12:30         1800  listed: the window opens 30 minutes before, inclusive
--   2     yes    13:03         1500  listed
--   2     yes    16:30         1000  not: started after the window
--   3     yes    13:03         1450  not: private run (its owner reads it)
--   4     yes    13:03         1300  not: excluded effort (nor to its owner)
--   5     maybe  13:03         1200  not: not going
--   6     yes    15:00         1250  not: the window closes two hours after, exclusive
--   7     yes    13:03         1350  not: blocked pair (a signed-out reader reads it)
--   8     yes    13:03         1320  not: effort under review

begin;

select plan(24);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('00000000-0000-0000-0000-00003023000' || x)::uuid, 'authenticated', 'authenticated',
       'u' || x || '@ecourse.local', '', now(), now()
  from unnest(array['1', '2', '3', '4', '5', '6', '7', '8', '9', 'a']) x;

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
select ('ec300000-0000-0000-0000-0000000000d' || n)::uuid, 'Event Course ' || n,
       '[{"lat":36.0,"lng":-78.0},{"lat":36.004,"lng":-78.0}]', 5000, true
  from generate_series(1, 5) n;

insert into parks (id, slug, name, agency, kind, region_code, country_code, timezone, is_active)
values
  ('ec300000-0000-0000-0000-0000000000a1', 'ecourse-live', 'Event Course Park', 'state', 'park', 'US-ZT', 'US', 'America/New_York', true),
  ('ec300000-0000-0000-0000-0000000000a2', 'ecourse-staged', 'Staged Course Park', 'state', 'park', 'US-ZT', 'US', 'America/New_York', false);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values
  ('ec300000-0000-0000-0000-0000000000c1', 'ec300000-0000-0000-0000-0000000000a1', 'ec300000-0000-0000-0000-0000000000d1', 'open-1', 'loop', 'open', 'osm'),
  ('ec300000-0000-0000-0000-0000000000c2', 'ec300000-0000-0000-0000-0000000000a1', 'ec300000-0000-0000-0000-0000000000d2', 'closed-2', 'loop', 'closed', 'osm'),
  ('ec300000-0000-0000-0000-0000000000c3', 'ec300000-0000-0000-0000-0000000000a1', 'ec300000-0000-0000-0000-0000000000d3', 'open-3', 'loop', 'open', 'osm'),
  ('ec300000-0000-0000-0000-0000000000c4', 'ec300000-0000-0000-0000-0000000000a2', 'ec300000-0000-0000-0000-0000000000d4', 'staged-4', 'loop', 'open', 'osm'),
  ('ec300000-0000-0000-0000-0000000000c5', 'ec300000-0000-0000-0000-0000000000a1', 'ec300000-0000-0000-0000-0000000000d5', 'seasonal-5', 'loop', 'seasonal', 'osm');

insert into clubs (id, owner_id, name, slug, is_public, join_policy)
values ('ec300000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000030230001',
        'Event Course Club', 'event-course-club-3023', true, 'open');

insert into club_members (club_id, user_id, role, status)
values ('ec300000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000030230009', 'member', 'active')
on conflict do nothing;

-- ── the link: only a live course can be chosen ──

select lives_ok($$
  insert into events (id, club_id, title, starts_at, author_id, park_course_id)
  values ('ec300000-0000-0000-0000-0000000000e1', 'ec300000-0000-0000-0000-0000000000b1',
          'Saturday lap', '2027-05-01T13:00:00Z', '00000000-0000-0000-0000-000030230001',
          'ec300000-0000-0000-0000-0000000000c1')
$$, 'an event can name an open course');

select lives_ok($$
  insert into events (id, club_id, title, starts_at, author_id, park_course_id)
  values ('ec300000-0000-0000-0000-0000000000e6', 'ec300000-0000-0000-0000-0000000000b1',
          'After the thaw', '2027-06-01T13:00:00Z', '00000000-0000-0000-0000-000030230001',
          'ec300000-0000-0000-0000-0000000000c5')
$$, 'a seasonally closed course can be chosen: it reopens');

select throws_ok($$
  insert into events (club_id, title, starts_at, author_id, park_course_id)
  values ('ec300000-0000-0000-0000-0000000000b1', 'Closed lap', '2027-05-01T13:00:00Z',
          '00000000-0000-0000-0000-000030230001', 'ec300000-0000-0000-0000-0000000000c2')
$$, '23514', 'event_park_course_not_live', 'a closed course cannot be chosen');

select throws_ok($$
  insert into events (club_id, title, starts_at, author_id, park_course_id)
  values ('ec300000-0000-0000-0000-0000000000b1', 'Staged lap', '2027-05-01T13:00:00Z',
          '00000000-0000-0000-0000-000030230001', 'ec300000-0000-0000-0000-0000000000c4')
$$, '23514', 'event_park_course_not_live', 'a course in a staged park cannot be chosen');

select throws_ok($$
  update events set park_course_id = 'ec300000-0000-0000-0000-0000000000c2'
   where id = 'ec300000-0000-0000-0000-0000000000e1'
$$, '23514', 'event_park_course_not_live', 'an event cannot be moved onto a closed course');

insert into events (id, club_id, title, starts_at, author_id, park_course_id)
values ('ec300000-0000-0000-0000-0000000000e4', 'ec300000-0000-0000-0000-0000000000b1',
        'Loop three', '2027-05-01T13:00:00Z', '00000000-0000-0000-0000-000030230001',
        'ec300000-0000-0000-0000-0000000000c3');

update park_courses set status = 'closed' where id = 'ec300000-0000-0000-0000-0000000000c3';

select lives_ok($$
  update events set title = 'Loop three, renamed', park_course_id = 'ec300000-0000-0000-0000-0000000000c3'
   where id = 'ec300000-0000-0000-0000-0000000000e4'
$$, 'an event keeps a course that closed after it was chosen, and can still be edited');

select is(
  (select park_course_id from events where id = 'ec300000-0000-0000-0000-0000000000e4'),
  'ec300000-0000-0000-0000-0000000000c3'::uuid,
  'the link to a course that closed stays');

delete from park_courses where id = 'ec300000-0000-0000-0000-0000000000c3';

select is(
  (select count(*)::int from events
    where id = 'ec300000-0000-0000-0000-0000000000e4' and park_course_id is null),
  1, 'deleting a course detaches the event and keeps it');

-- ── the distance comes from the course when none is given ──

insert into events (id, club_id, title, starts_at, author_id, park_course_id, distance_m)
values
  ('ec300000-0000-0000-0000-0000000000e5', 'ec300000-0000-0000-0000-0000000000b1',
   'Lap and a bit', '2027-05-01T13:00:00Z', '00000000-0000-0000-0000-000030230001',
   'ec300000-0000-0000-0000-0000000000c1', 8000);

select is(event_distance_m('ec300000-0000-0000-0000-0000000000e1'), 5000::numeric,
  'an event with no distance takes its course''s length');
select is(event_distance_m('ec300000-0000-0000-0000-0000000000e5'), 8000::numeric,
  'an event''s own distance wins over its course''s');
select is(event_distance_m('ec300000-0000-0000-0000-0000000000e4'), null::numeric,
  'an event with no distance and no course has none');
select is((select distance_m from events where id = 'ec300000-0000-0000-0000-0000000000e1'), null::numeric,
  'the course''s length is not copied into the event');

-- ── course times ──

insert into events (id, club_id, title, starts_at, author_id, park_course_id, timezone, recurrence_freq, is_public)
values
  ('ec300000-0000-0000-0000-0000000000e2', 'ec300000-0000-0000-0000-0000000000b1',
   'Monday laps', '2027-05-03T13:00:00Z', '00000000-0000-0000-0000-000030230001',
   'ec300000-0000-0000-0000-0000000000c1', 'UTC', 'weekly', true),
  ('ec300000-0000-0000-0000-0000000000e3', 'ec300000-0000-0000-0000-0000000000b1',
   'Members lap', '2027-05-08T13:00:00Z', '00000000-0000-0000-0000-000030230001',
   'ec300000-0000-0000-0000-0000000000c1', null, null, false);

insert into event_attendees (event_id, user_id, instance_start, status)
select 'ec300000-0000-0000-0000-0000000000e1', ('00000000-0000-0000-0000-00003023000' || x)::uuid,
       '2027-05-01T13:00:00Z', 'going'
  from unnest(array['1', '2', '3', '4', '6', '7', '8']) x;

insert into event_attendees (event_id, user_id, instance_start, status) values
  ('ec300000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-000030230005', '2027-05-01T13:00:00Z', 'maybe'),
  ('ec300000-0000-0000-0000-0000000000e2', '00000000-0000-0000-0000-000030230002', '2027-05-03T13:00:00Z', 'going'),
  ('ec300000-0000-0000-0000-0000000000e2', '00000000-0000-0000-0000-000030230002', '2027-05-10T13:00:00Z', 'going'),
  ('ec300000-0000-0000-0000-0000000000e3', '00000000-0000-0000-0000-000030230002', '2027-05-08T13:00:00Z', 'going');

create temp table ecourse_efforts (
  n int, u text, started timestamptz, secs int, is_public boolean, state text
);
insert into ecourse_efforts values
  (1,  '1', '2027-05-01T12:30:00Z', 1800, true,  'ok'),
  (2,  '2', '2027-05-01T13:03:00Z', 1500, true,  'ok'),
  (3,  '2', '2027-05-01T16:30:00Z', 1000, true,  'ok'),
  (4,  '3', '2027-05-01T13:03:00Z', 1450, false, 'ok'),
  (5,  '4', '2027-05-01T13:03:00Z', 1300, true,  'excluded'),
  (6,  '5', '2027-05-01T13:03:00Z', 1200, true,  'ok'),
  (7,  '6', '2027-05-01T15:00:00Z', 1250, true,  'ok'),
  (8,  '7', '2027-05-01T13:03:00Z', 1350, true,  'ok'),
  (9,  '8', '2027-05-01T13:03:00Z', 1320, true,  'under_review'),
  (10, '2', '2027-05-03T13:05:00Z', 1600, true,  'ok'),
  (11, '2', '2027-05-10T13:05:00Z', 1550, true,  'ok'),
  (12, '2', '2027-05-08T13:05:00Z', 1700, true,  'ok');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, is_dnf)
select ('ec300000-0000-0000-0000-0000000001' || lpad(e.n::text, 2, '0'))::uuid,
       ('00000000-0000-0000-0000-00003023000' || e.u)::uuid,
       e.started - interval '1 minute', 5000, e.secs + 120, 'app', 'run',
       '{"activity_type":"run"}', e.is_public, false
  from ecourse_efforts e;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
select 'ec300000-0000-0000-0000-0000000000d1',
       ('ec300000-0000-0000-0000-0000000001' || lpad(e.n::text, 2, '0'))::uuid,
       ('00000000-0000-0000-0000-00003023000' || e.u)::uuid, e.secs, e.started, e.state,
       case when e.state <> 'ok' then 'This time is held while someone checks it.' end
  from ecourse_efforts e;

insert into user_blocks (blocker_id, blocked_id)
values ('00000000-0000-0000-0000-000030230007', '00000000-0000-0000-0000-00003023000a');

-- p_user null reads as a signed-out visitor.
create function pg_temp.times_as(p_user uuid, p_event uuid, p_instance timestamptz) returns setof text
language plpgsql as $$
begin
  if p_user is null then
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    set local role anon;
  else
    perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
    set local role authenticated;
  end if;
  return query
    select right(t.user_id::text, 1) || ' ' || t.time_seconds
      from event_course_times(p_event, p_instance) with ordinality
             as t(user_id, run_id, effort_id, time_seconds, started_at, n)
     order by t.n;
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;

select results_eq(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-00003023000a', 'ec300000-0000-0000-0000-0000000000e1', '2027-05-01T13:00:00Z') $$,
  $$ values ('2 1500'), ('1 1800') $$,
  'an outsider reads the going runners'' visible, counted times that started in the window, fastest first: '
  'no later solo lap, private run, excluded or under-review effort, non-attendee or blocked runner');

select results_eq(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-000030230003', 'ec300000-0000-0000-0000-0000000000e1', '2027-05-01T13:00:00Z') $$,
  $$ values ('7 1350'), ('3 1450'), ('2 1500'), ('1 1800') $$,
  'the owner of a private run reads their own time, and a runner nobody blocked reads the blocked pair''s');

select results_eq(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-000030230004', 'ec300000-0000-0000-0000-0000000000e1', '2027-05-01T13:00:00Z') $$,
  $$ values ('7 1350'), ('2 1500'), ('1 1800') $$,
  'an excluded effort is not listed for its own runner either');

select results_eq(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-000030230007', 'ec300000-0000-0000-0000-0000000000e1', '2027-05-01T13:00:00Z') $$,
  $$ values ('7 1350'), ('2 1500'), ('1 1800') $$,
  'the blocker still reads the list');

select results_eq(
  $$ select pg_temp.times_as(null, 'ec300000-0000-0000-0000-0000000000e1', '2027-05-01T13:00:00Z') $$,
  $$ values ('7 1350'), ('2 1500'), ('1 1800') $$,
  'a signed-out visitor reads a public event''s times on public runs, as they read its attendee list');

select results_eq(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-00003023000a', 'ec300000-0000-0000-0000-0000000000e2', '2027-05-03T13:00:00Z') $$,
  $$ values ('2 1600') $$,
  'a series'' first week lists that week''s time only');

select results_eq(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-00003023000a', 'ec300000-0000-0000-0000-0000000000e2', '2027-05-10T13:00:00Z') $$,
  $$ values ('2 1550') $$,
  'its second week lists the second week''s, never the faster of the two');

select is_empty(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-00003023000a', 'ec300000-0000-0000-0000-0000000000e2', '2027-05-17T13:00:00Z') $$,
  'a week nobody is going to has no times');

select is_empty(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-00003023000a', 'ec300000-0000-0000-0000-0000000000e3', '2027-05-08T13:00:00Z') $$,
  'a members-only event''s attendees are hidden from an outsider, and so are their times, public run or not');

select is_empty(
  $$ select pg_temp.times_as(null, 'ec300000-0000-0000-0000-0000000000e3', '2027-05-08T13:00:00Z') $$,
  'and from a signed-out visitor');

select results_eq(
  $$ select pg_temp.times_as('00000000-0000-0000-0000-000030230009', 'ec300000-0000-0000-0000-0000000000e3', '2027-05-08T13:00:00Z') $$,
  $$ values ('2 1700') $$,
  'a member, who can read the attendee list, reads the time');

select is(
  (select prosecdef from pg_proc where oid = 'public.event_course_times(uuid, timestamptz, integer)'::regprocedure),
  false,
  'event_course_times runs as the caller, so row-level security on events, attendees and efforts applies');

select * from finish();
rollback;
