-- A decision on a catalogue effort outlives its run but not the account
-- (decisions § 2636, migration 20280110100000).
--
-- Runner R has an excluded effort E1 on run 1. R deletes run 1: a tombstone
-- keeps the decision. Deleting run 3 (an ok effort) leaves none. An effort
-- from a different activity (ten minutes later on the same course) stays ok
-- and leaves the tombstone in place. The same activity uploaded again (start
-- 20 s off, time 1 s off) comes back excluded as a system decision naming
-- the earlier one, and the tombstone is used up. Runner D's tombstone, and
-- the live excluded effort D still has, go with D's account without the
-- cascade failing.

begin;

select plan(15);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000ab700', 'authenticated', 'authenticated', 'tomb-runner@sedt.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ab7d0', 'authenticated', 'authenticated', 'tomb-leaver@sedt.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000ab700', 'Tomb Runner'),
  ('00000000-0000-0000-0000-0000000ab7d0', 'Tomb Leaver');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('ab7ab7ab-0000-0000-0000-0000000000e1', 'Tomb Loop',
        '[{"lat":37.6,"lng":-77.6},{"lat":37.604,"lng":-77.6}]', 450, true);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values
  ('ab7ab7ab-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ab700', '2026-10-15T14:00:00Z',
   5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
  ('ab7ab7ab-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000000ab700', '2026-10-17T14:00:00Z',
   5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
  ('ab7ab7ab-0000-0000-0000-00000000a004', '00000000-0000-0000-0000-0000000ab700', '2026-10-15T14:00:00Z',
   5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
  ('ab7ab7ab-0000-0000-0000-00000000a005', '00000000-0000-0000-0000-0000000ab700', '2026-10-15T14:00:00Z',
   5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
  ('ab7ab7ab-0000-0000-0000-00000000d001', '00000000-0000-0000-0000-0000000ab7d0', '2026-10-15T14:00:00Z',
   5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
  ('ab7ab7ab-0000-0000-0000-00000000d002', '00000000-0000-0000-0000-0000000ab7d0', '2026-10-16T14:00:00Z',
   5000, 1200, 'app', 'run', true, '{"activity_type":"run"}');

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values
  ('ab7ab7ab-0000-0000-0000-0000000000f1', 'ab7ab7ab-0000-0000-0000-0000000000e1',
   'ab7ab7ab-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ab700', 300, '2026-10-15T14:05:00Z'),
  ('ab7ab7ab-0000-0000-0000-0000000000f3', 'ab7ab7ab-0000-0000-0000-0000000000e1',
   'ab7ab7ab-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000000ab700', 290, '2026-10-17T14:05:00Z'),
  ('ab7ab7ab-0000-0000-0000-0000000000d1', 'ab7ab7ab-0000-0000-0000-0000000000e1',
   'ab7ab7ab-0000-0000-0000-00000000d001', '00000000-0000-0000-0000-0000000ab7d0', 310, '2026-10-15T14:05:00Z'),
  ('ab7ab7ab-0000-0000-0000-0000000000d2', 'ab7ab7ab-0000-0000-0000-0000000000e1',
   'ab7ab7ab-0000-0000-0000-00000000d002', '00000000-0000-0000-0000-0000000ab7d0', 320, '2026-10-16T14:05:00Z');

select private.set_segment_effort_state('ab7ab7ab-0000-0000-0000-0000000000f1', 'excluded', 'Excluded by test.');
select private.set_segment_effort_state('ab7ab7ab-0000-0000-0000-0000000000d1', 'excluded', 'Leaver excluded one.');
select private.set_segment_effort_state('ab7ab7ab-0000-0000-0000-0000000000d2', 'under_review', 'Leaver held two.');

-- 1.
select ok(
  not has_table_privilege('authenticated', 'private.segment_effort_decision_tombstones', 'select')
  and not has_table_privilege('anon', 'private.segment_effort_decision_tombstones', 'select'),
  'tombstones: no client role reads the table'
);

-- ── R deletes the run with the excluded time ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ab700","role":"authenticated"}';

-- 2.
select lives_ok(
  $$ delete from runs where id = 'ab7ab7ab-0000-0000-0000-00000000a001' $$,
  'tombstones: the owner deletes the run whose time was excluded'
);

reset role;

-- 3.
select results_eq(
  $$ select global_segment_id, started_at, time_seconds, state, reason
       from private.segment_effort_decision_tombstones
      where user_id = '00000000-0000-0000-0000-0000000ab700' $$,
  $$ values ('ab7ab7ab-0000-0000-0000-0000000000e1'::uuid, '2026-10-15T14:05:00Z'::timestamptz,
             300::numeric, 'excluded'::text, 'Excluded by test.'::text) $$,
  'tombstones: deleting the run keeps the excluded decision, its start, time and reason'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ab700","role":"authenticated"}';

-- 4.
select lives_ok(
  $$ delete from runs where id = 'ab7ab7ab-0000-0000-0000-00000000a003' $$,
  'tombstones: the owner deletes a run whose time was ok'
);

reset role;

-- 5.
select is(
  (select count(*)::int from private.segment_effort_decision_tombstones
    where user_id = '00000000-0000-0000-0000-0000000ab700'
      and started_at = '2026-10-17T14:05:00Z'),
  0,
  'tombstones: an ok effort deleted with its run leaves no tombstone'
);

-- ── A different activity on the same course ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ab700","role":"authenticated"}';

-- 6.
select lives_ok(
  $$ insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
     values ('ab7ab7ab-0000-0000-0000-0000000000f4', 'ab7ab7ab-0000-0000-0000-0000000000e1',
             'ab7ab7ab-0000-0000-0000-00000000a004', '00000000-0000-0000-0000-0000000ab700',
             300, '2026-10-15T14:15:00Z') $$,
  'tombstones: the owner writes an effort from a different activity'
);

reset role;

-- 7.
select results_eq(
  $$ select state, state_reason from global_segment_efforts
      where id = 'ab7ab7ab-0000-0000-0000-0000000000f4' $$,
  $$ values ('ok'::text, null::text) $$,
  'tombstones: an effort starting ten minutes away stays ok'
);

-- 8.
select is(
  (select count(*)::int from private.segment_effort_decision_tombstones
    where user_id = '00000000-0000-0000-0000-0000000ab700'),
  1,
  'tombstones: a different activity leaves the tombstone in place'
);

-- ── The same activity uploaded again ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ab700","role":"authenticated"}';

-- 9.
select lives_ok(
  $$ insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
     values ('ab7ab7ab-0000-0000-0000-0000000000f5', 'ab7ab7ab-0000-0000-0000-0000000000e1',
             'ab7ab7ab-0000-0000-0000-00000000a005', '00000000-0000-0000-0000-0000000ab700',
             301, '2026-10-15T14:05:20Z') $$,
  'tombstones: the owner writes the same effort again as ok on a re-uploaded run'
);

reset role;
set local "request.jwt.claims" = '';

-- 10.
select results_eq(
  $$ select state, state_reason from global_segment_efforts
      where id = 'ab7ab7ab-0000-0000-0000-0000000000f5' $$,
  $$ values ('excluded'::text,
             format('This time keeps the decision made on %s about the same time on a deleted run: Excluded by test.',
                    to_char(now() at time zone 'UTC', 'YYYY-MM-DD'))) $$,
  'tombstones: the re-uploaded effort comes back excluded, naming the earlier decision and its reason'
);

-- 11.
select results_eq(
  $$ select old_state, new_state, decided_by from private.segment_effort_state_log
      where effort_id = 'ab7ab7ab-0000-0000-0000-0000000000f5' $$,
  $$ values ('ok'::text, 'excluded'::text, null::uuid) $$,
  'tombstones: the decision is logged as a system decision with no decider'
);

-- 12.
select is(
  (select count(*)::int from private.segment_effort_decision_tombstones
    where user_id = '00000000-0000-0000-0000-0000000ab700'),
  0,
  'tombstones: the applied tombstone is used up'
);

-- ── Erasure wins ──

delete from runs where id = 'ab7ab7ab-0000-0000-0000-00000000d001';

-- 13.
select is(
  (select count(*)::int from private.segment_effort_decision_tombstones
    where user_id = '00000000-0000-0000-0000-0000000ab7d0'),
  1,
  'tombstones: the leaver has a tombstone before deleting the account'
);

-- 14.
select lives_ok(
  $$ delete from auth.users where id = '00000000-0000-0000-0000-0000000ab7d0' $$,
  'tombstones: deleting an account with a held effort and a tombstone succeeds'
);

-- 15.
select is(
  (select count(*)::int from private.segment_effort_decision_tombstones
    where user_id = '00000000-0000-0000-0000-0000000ab7d0'),
  0,
  'tombstones: deleting the account removes its tombstones and writes none'
);

select * from finish();
rollback;
