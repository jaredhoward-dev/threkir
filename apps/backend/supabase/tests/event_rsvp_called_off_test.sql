-- A called-off occurrence takes no new RSVP (migration 20280331100000).
--
-- Pins: a signed-in client is refused a new or changed going / maybe /
-- waitlisted answer, and a new course, on a called-off occurrence; declining,
-- deleting, re-sending the stored answer, attendance marking and the service
-- role still work; other occurrences are untouched; reinstating reopens it;
-- the two sides hold the per-occurrence lock.

begin;

select plan(29);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701', 'authenticated', 'authenticated', 'owner@off.local', '', now(), now()),
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702', 'authenticated', 'authenticated', 'going@off.local', '', now(), now()),
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703', 'authenticated', 'authenticated', 'late@off.local', '', now(), now()),
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31704', 'authenticated', 'authenticated', 'waiting@off.local', '', now(), now()),
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31705', 'authenticated', 'authenticated', 'webhook@off.local', '', now(), now());

insert into clubs (id, owner_id, name, slug, is_public)
values ('cccccccc-cccc-cccc-cccc-ccccccc31701',
        'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701', 'Called Off Club', 'called-off-club', true);
insert into club_members (club_id, user_id, role, status)
values ('cccccccc-cccc-cccc-cccc-ccccccc31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701', 'owner', 'active')
on conflict do nothing;

insert into events (id, club_id, title, starts_at, author_id, recurrence_freq, capacity)
values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701',
        'cccccccc-cccc-cccc-cccc-ccccccc31701', 'Weekly Run',
        '2031-06-07 09:00:00+00', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701', 'weekly', 1);

insert into event_courses (id, event_id, name, sort_order) values
  ('dddddddd-dddd-dddd-dddd-ddddddd31701', 'eeeeeeee-eeee-eeee-eeee-eeeeeee31701', '5K', 0);

-- On file before the cancellation: one going, one waiting for the only place.
insert into event_attendees (event_id, user_id, status, instance_start) values
  ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702', 'going', '2031-06-07 09:00:00+00');
insert into event_attendees (event_id, user_id, status, instance_start) values
  ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31704', 'going', '2031-06-07 09:00:00+00');
select is(
  (select status from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31704'),
  'waitlisted', 'fixture: the second runner is waiting');

-- An RSVP to an occurrence that is on: accepted, and it holds the shared lock.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703","role":"authenticated"}';
select lives_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703',
             'maybe', '2031-06-14 09:00:00+00') $$,
  'an occurrence that is on takes an RSVP');
reset role;
select is(
  (select status from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703'),
  'maybe', 'and stores the answer given');
select ok(
  exists (select 1 from pg_locks
           where locktype = 'advisory' and pid = pg_backend_pid() and mode = 'ShareLock'
             and ((classid::bigint << 32) | objid::bigint)
               = private.event_call_off_lock_key('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', '2031-06-14 09:00:00+00')),
  'an RSVP holds its occurrence''s lock shared');

-- The organiser calls the first occurrence off.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701","role":"authenticated"}';
select lives_ok(
  $$ insert into event_exceptions (event_id, instance_start, cancelled_by)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', '2031-06-07 09:00:00+00',
             'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701') $$,
  'the organiser calls an occurrence off');
reset role;
select ok(
  exists (select 1 from pg_locks
           where locktype = 'advisory' and pid = pg_backend_pid() and mode = 'ExclusiveLock'
             and ((classid::bigint << 32) | objid::bigint)
               = private.event_call_off_lock_key('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', '2031-06-07 09:00:00+00')),
  'a cancellation holds its occurrence''s lock exclusively');

-- New answers are refused, named the same way in another time zone's spelling.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703","role":"authenticated"}';
select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703',
             'going', '2031-06-07 11:00:00+02') $$,
  'P0001', 'event_occurrence_called_off', 'a new going is refused');
select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703',
             'maybe', '2031-06-07 09:00:00+00') $$,
  'P0001', 'event_occurrence_called_off', 'a new maybe is refused');
select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703',
             'waitlisted', '2031-06-07 09:00:00+00') $$,
  'P0001', 'event_occurrence_called_off', 'joining the waitlist is refused');
select lives_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703',
             'declined', '2031-06-07 09:00:00+00') $$,
  'declining is accepted');
select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703',
             'going', '2031-06-07 09:00:00+00')
     on conflict (event_id, user_id, instance_start) do update set status = excluded.status $$,
  'P0001', 'event_occurrence_called_off', 'the clients'' upsert cannot turn a declined row into going');
select lives_ok(
  $$ update event_attendees set status = 'going'
     where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703' and instance_start = '2031-06-14 09:00:00+00' $$,
  'another occurrence of the series still takes a changed answer');

-- A row on file.
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702","role":"authenticated"}';
select lives_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702',
             'going', '2031-06-07 09:00:00+00')
     on conflict (event_id, user_id, instance_start) do update set status = excluded.status $$,
  're-sending the answer already on file is not refused');
reset role;
select results_eq(
  $$ select status, instance_start from event_attendees
      where user_id in ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703')
      order by user_id, instance_start $$,
  $$ values ('going', timestamptz '2031-06-07 09:00:00+00'),
            ('declined', timestamptz '2031-06-07 09:00:00+00'),
            ('going', timestamptz '2031-06-14 09:00:00+00') $$,
  'every accepted answer is stored as given, and no refused one');
set local role authenticated;
select throws_ok(
  $$ update event_attendees set status = 'maybe'
     where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702' $$,
  'P0001', 'event_occurrence_called_off', 'going to maybe is a changed answer');
select throws_ok(
  $$ update event_attendees set course_id = 'dddddddd-dddd-dddd-dddd-ddddddd31701'
     where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702' $$,
  'P0001', 'event_occurrence_called_off', 'a new course is a changed answer');

-- The organiser cannot seat someone, and can still mark who came.
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701","role":"authenticated"}';
select throws_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31705',
             'going', '2031-06-07 09:00:00+00') $$,
  'P0001', 'event_occurrence_called_off', 'an organiser reinstates before adding someone');
select lives_ok(
  $$ select mark_attendance('eeeeeeee-eeee-eeee-eeee-eeeeeee31701',
       'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702', '2031-06-07 09:00:00+00', 'attended') $$,
  'attendance marking still works');

-- Leaving.
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702","role":"authenticated"}';
select lives_ok(
  $$ update event_attendees set status = 'declined'
     where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702' $$,
  'a runner on file can decline');
select is(
  (select status from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702'),
  'declined', 'which is stored');
select lives_ok(
  $$ delete from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702' $$,
  'a runner on file can take their answer back');
reset role;
select is(
  (select count(*)::int from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31702'),
  0, 'the answer is gone');
select is(
  (select status from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31704'),
  'waitlisted', 'the freed place is still offered to nobody');

-- The Stripe webhook's path: not held to the guard.
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select lives_ok(
  $$ insert into event_attendees (event_id, user_id, status, instance_start)
     values ('eeeeeeee-eeee-eeee-eeee-eeeeeee31701', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31705',
             'going', '2031-06-07 09:00:00+00') $$,
  'the service role can still write a row');
select is(
  (select status from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31705'),
  'going', 'with the place it was given');
delete from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31705';

-- Reinstated: open again, and promotion still runs through a client's delete.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31701","role":"authenticated"}';
delete from event_exceptions where event_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeee31701';
set local "request.jwt.claims" = '{"sub":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703","role":"authenticated"}';
select lives_ok(
  $$ update event_attendees set status = 'going'
     where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703' and instance_start = '2031-06-07 09:00:00+00' $$,
  'a reinstated occurrence takes answers again');
select is(
  (select status from event_attendees
    where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703' and instance_start = '2031-06-07 09:00:00+00'),
  'going', 'and seats the runner in the free place');
select lives_ok(
  $$ delete from event_attendees
     where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31703' and instance_start = '2031-06-07 09:00:00+00' $$,
  'and gives the place up');
reset role;
select is(
  (select status from event_attendees where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaa31704'),
  'going', 'which promotes the runner who was waiting');

select * from finish();
rollback;
