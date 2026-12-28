-- Pins migration 20280715100000 (decisions § 3482): a race cancelled before it
-- ever started can be armed again by a race director; a finished one never can.
--
--   1-4.   Host GO: the director's own upsert arms it again, starts it clean,
--          freezes the lines as they are now and lists it for the runner again.
--   5.     GO then works as on any armed race.
--   6-7.   Nothing leaves finished, not even for the database owner.
--   8-9.   Nothing but armed follows cancelled.
--   10.    A cancelled race that had started stays cancelled.
--   11-12. A club member cannot arm it, by update or by upsert.
--   13-14. Scheduled: armed again at the event's own time, not the delayed one,
--          with the event's approval setting.
--   15.    Refused once the scheduled GO has passed.
--   16-17. Self-timed: allowed while the window is still open, refused after.
--   18-19. An edit of the event's race settings reaches the cancelled race.
--   20.    An event that stopped being a run or a ride cannot be armed again.

begin;
select plan(20);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('e3482000-0000-0000-0000-000000000001', 'authenticated', 'authenticated',
   'rearm-owner@evt.local', '', now(), now()),
  ('e3482000-0000-0000-0000-000000000002', 'authenticated', 'authenticated',
   'rearm-runner@evt.local', '', now(), now());

insert into clubs (id, owner_id, name, slug, is_public)
values ('e3482000-0000-0000-0000-0000000000c1',
        'e3482000-0000-0000-0000-000000000001', 'Rearm Club', 'race-rearm-c', true);

insert into club_members (club_id, user_id, role, status)
values ('e3482000-0000-0000-0000-0000000000c1',
        'e3482000-0000-0000-0000-000000000002', 'member', 'active')
on conflict do nothing;

-- e1 host GO; e2 host GO, finished; e3 host GO, cancelled after it started;
-- e4 scheduled in 1 h; e5 scheduled, GO 5 minutes ago; e6 self-timed, open since
-- 10 minutes; e7 self-timed, closed; e8 scheduled in 3 h, edited while cancelled;
-- e9 host GO, turned into a class while cancelled.
insert into events (id, club_id, title, starts_at, author_id, is_public,
                    race_start_mode, race_scheduled_offset_s, race_window_open_offset_s,
                    race_window_length_s, race_auto_approve)
select ('e3482000-0000-0000-0000-0000000000' || v.k)::uuid,
       'e3482000-0000-0000-0000-0000000000c1', 'Rearm ' || v.k, now() + v.at,
       'e3482000-0000-0000-0000-000000000001', true,
       v.mode, v.sched, v.opens, v.len, v.approve
  from (values
    ('e1', interval '30 minutes',  'host_go',    null::int, null::int, null::int, null::boolean),
    ('e2', interval '-1 hour',     'host_go',    null, null, null,  null),
    ('e3', interval '-1 hour',     'host_go',    null, null, null,  null),
    ('e4', interval '1 hour',      'scheduled',  0,    null, 3600,  false),
    ('e5', interval '-5 minutes',  'scheduled',  0,    null, 3600,  null),
    ('e6', interval '-10 minutes', 'self_timed', null, 0,    7200,  null),
    ('e7', interval '-3 hours',    'self_timed', null, 0,    3600,  null),
    ('e8', interval '3 hours',     'scheduled',  0,    null, 3600,  null),
    ('e9', interval '30 minutes',  'host_go',    null, null, null,  null)
  ) v(k, at, mode, sched, opens, len, approve);

insert into event_courses (id, event_id, name, distance_m, sort_order,
                           start_gate_lat, start_gate_lng, start_gate_bearing_deg,
                           start_gate_half_width_m, start_gate_source)
values ('e3482000-0000-0000-0000-0000000000a1', 'e3482000-0000-0000-0000-0000000000e1',
        '5K', 5000, 0, 51.5000, -0.1000, 90, 15, 'organiser');

insert into event_attendees (event_id, user_id, status, instance_start)
select id, 'e3482000-0000-0000-0000-000000000002', 'going', starts_at
  from events where id = 'e3482000-0000-0000-0000-0000000000e1';

insert into race_sessions (event_id, instance_start, status)
select id, starts_at, 'armed' from events
 where club_id = 'e3482000-0000-0000-0000-0000000000c1'
   and id not in ('e3482000-0000-0000-0000-0000000000e3',
                  'e3482000-0000-0000-0000-0000000000e5',
                  'e3482000-0000-0000-0000-0000000000e6',
                  'e3482000-0000-0000-0000-0000000000e7');

-- Cancel is refused once a start has passed, so these are made cancelled.
insert into race_sessions (event_id, instance_start, status, started_at)
select id, starts_at, 'cancelled',
       case when id = 'e3482000-0000-0000-0000-0000000000e3' then starts_at end
  from events
 where id in ('e3482000-0000-0000-0000-0000000000e3',
              'e3482000-0000-0000-0000-0000000000e5',
              'e3482000-0000-0000-0000-0000000000e6',
              'e3482000-0000-0000-0000-0000000000e7');

update race_sessions set status = 'running', started_at = now() - interval '1 hour'
 where event_id = 'e3482000-0000-0000-0000-0000000000e2';
update race_sessions set status = 'finished', finished_at = now()
 where event_id = 'e3482000-0000-0000-0000-0000000000e2';

-- The request the web and the phone send for Arm.
create function pg_temp.arm(p_event uuid, p_approve boolean default true) returns void
language sql as $$
  insert into race_sessions (event_id, instance_start, status, started_at, started_by,
                             finished_at, is_auto_approve, updated_at)
  select id, starts_at, 'armed', null, null, null, p_approve, now()
    from events where id = p_event
  on conflict (event_id, instance_start) do update
    set status = excluded.status, started_at = excluded.started_at,
        started_by = excluded.started_by, finished_at = excluded.finished_at,
        is_auto_approve = excluded.is_auto_approve, updated_at = excluded.updated_at;
$$;

-- ── Host GO ─────────────────────────────────────────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e3482000-0000-0000-0000-000000000001","role":"authenticated"}';

update race_sessions set status = 'cancelled'
 where event_id = 'e3482000-0000-0000-0000-0000000000e1';
update event_courses set start_gate_lat = 51.6000
 where id = 'e3482000-0000-0000-0000-0000000000a1';

select lives_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e1', false) $$,
  'a director arms a race cancelled before it started'
);

select ok(
  (select status = 'armed' and started_at is null and started_by is null
          and finished_at is null and is_auto_approve = false
     from race_sessions where event_id = 'e3482000-0000-0000-0000-0000000000e1'),
  'it is armed clean, with the approval the director chose this time'
);

select is(
  (select start_gate_lat from race_session_courses
    where event_id = 'e3482000-0000-0000-0000-0000000000e1'),
  (select start_gate_lat from event_courses
    where id = 'e3482000-0000-0000-0000-0000000000a1'),
  'its lines are frozen again, as they are now'
);

set local "request.jwt.claims" = '{"sub":"e3482000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select status from my_race_sessions()
    where event_id = 'e3482000-0000-0000-0000-0000000000e1'),
  'armed',
  'a runner who is going finds the race again'
);

set local "request.jwt.claims" = '{"sub":"e3482000-0000-0000-0000-000000000001","role":"authenticated"}';
update race_sessions set status = 'running'
 where event_id = 'e3482000-0000-0000-0000-0000000000e1';
select ok(
  (select status = 'running' and started_at = now()
     from race_sessions where event_id = 'e3482000-0000-0000-0000-0000000000e1'),
  'GO starts it at the server''s time'
);

-- ── finished, and the other ways out of cancelled ───────────────────────────
select throws_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e2') $$,
  '23514', 'race_sessions: cannot transition from terminal status finished',
  'a finished race is never armed again'
);

reset role;
set local "request.jwt.claims" = '';
select throws_ok(
  $$ update race_sessions set status = 'armed', started_at = null, finished_at = null
      where event_id = 'e3482000-0000-0000-0000-0000000000e2' $$,
  '23514', 'race_sessions: cannot transition from terminal status finished',
  'not by the database owner either'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e3482000-0000-0000-0000-000000000001","role":"authenticated"}';
update race_sessions set status = 'cancelled'
 where event_id = 'e3482000-0000-0000-0000-0000000000e9';

select throws_ok(
  $$ update race_sessions set status = 'running', started_at = now()
      where event_id = 'e3482000-0000-0000-0000-0000000000e9' $$,
  '23514', 'race_sessions: cannot transition from terminal status cancelled',
  'a cancelled race does not start without being armed'
);

select throws_ok(
  $$ update race_sessions set status = 'finished', started_at = now(), finished_at = now()
      where event_id = 'e3482000-0000-0000-0000-0000000000e9' $$,
  '23514', 'race_sessions: cannot transition from terminal status cancelled',
  'a cancelled race does not finish'
);

select throws_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e3') $$,
  '23514', 'race_sessions: cannot transition from terminal status cancelled',
  'a race that had started before it was cancelled stays cancelled'
);

-- ── who ─────────────────────────────────────────────────────────────────────
set local "request.jwt.claims" = '{"sub":"e3482000-0000-0000-0000-000000000002","role":"authenticated"}';

update race_sessions set status = 'armed'
 where event_id = 'e3482000-0000-0000-0000-0000000000e9';
select is(
  (select status from race_sessions_redacted
    where event_id = 'e3482000-0000-0000-0000-0000000000e9'),
  'cancelled',
  'a member''s update arms nothing'
);

select throws_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e9') $$,
  '42501', null,
  'a member''s upsert is refused'
);

-- ── Scheduled ───────────────────────────────────────────────────────────────
set local "request.jwt.claims" = '{"sub":"e3482000-0000-0000-0000-000000000001","role":"authenticated"}';

update race_sessions set scheduled_start_at = scheduled_start_at + interval '20 minutes'
 where event_id = 'e3482000-0000-0000-0000-0000000000e4';
update race_sessions set status = 'cancelled'
 where event_id = 'e3482000-0000-0000-0000-0000000000e4';

select lives_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e4', true) $$,
  'a scheduled race is armed again while its GO is ahead'
);

select ok(
  (select status = 'armed' and scheduled_start_at = instance_start
          and window_closes_at = instance_start + interval '1 hour'
          and is_auto_approve = false
     from race_sessions where event_id = 'e3482000-0000-0000-0000-0000000000e4'),
  'it takes the event''s time and approval, as a new race does'
);

select throws_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e5') $$,
  '23514', 'race_start_passed: a cancelled race can only be armed again while its start is still ahead',
  'a scheduled race is not armed again after its GO'
);

-- ── Self-timed ──────────────────────────────────────────────────────────────
select lives_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e6') $$,
  'a self-timed race is armed again while its window is open'
);

select throws_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e7') $$,
  '23514', 'race_start_passed: a cancelled race can only be armed again while its start is still ahead',
  'a self-timed race is not armed again after its window closed'
);

-- ── an edit while it is cancelled ───────────────────────────────────────────
update race_sessions set status = 'cancelled'
 where event_id = 'e3482000-0000-0000-0000-0000000000e8';
update events
   set race_start_mode = 'host_go', race_scheduled_offset_s = null, race_window_length_s = null
 where id = 'e3482000-0000-0000-0000-0000000000e8';

select ok(
  (select status = 'cancelled' and start_mode = 'host_go' and scheduled_start_at is null
          and window_closes_at is null
     from race_sessions where event_id = 'e3482000-0000-0000-0000-0000000000e8'),
  'a cancelled race follows the event''s race settings'
);

select lives_ok(
  $$ select pg_temp.arm('e3482000-0000-0000-0000-0000000000e8') $$,
  'and is armed again in the mode the event has now'
);

update events set category = 'class' where id = 'e3482000-0000-0000-0000-0000000000e9';
select throws_ok(
  $$ update race_sessions set status = 'armed'
      where event_id = 'e3482000-0000-0000-0000-0000000000e9' $$,
  '23514', null,
  'an event that is no longer a run or a ride has no race to arm'
);

select * from finish();
rollback;
