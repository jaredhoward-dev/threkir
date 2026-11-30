-- Admin exclude / restore of a catalogue effort (issue #1455 Phase 2,
-- decisions § 2630, migrations 20280108170000 + 20280108170100), and the
-- restore flag that limits the admin's recompute to that path (decisions
-- § 2633, migration 20280109220000).
--
-- One park with two courses (C1, C2), October 2026, America/New_York. Runner R
-- has an ok effort on each, so R holds park_courses bronze (one course is
-- enough) and park_complete bronze (both courses of a two-course park), and
-- the badges of two park_courses challenges: goal 2 and goal 1. R was also
-- sent the October month notice for C2.
--
-- Excluding R's C2 effort takes back what it alone earned: park_complete
-- bronze, the goal-2 challenge and the C2 notice. park_courses bronze and the
-- goal-1 challenge are still earned by C1 and stay. Restoring it gives them
-- back.

begin;

select plan(26);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000ae001', 'authenticated', 'authenticated', 'adminx-admin@aes.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ae002', 'authenticated', 'authenticated', 'adminx-runner@aes.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ae003', 'authenticated', 'authenticated', 'adminx-other@aes.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000ae001', 'Effort Admin'),
  ('00000000-0000-0000-0000-0000000ae002', 'Effort Runner'),
  ('00000000-0000-0000-0000-0000000ae003', 'Not An Admin');

select tests.confirm_consent();

insert into app_admins (user_id) values ('00000000-0000-0000-0000-0000000ae001');

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('aea1aea1-0000-0000-0000-0000000000e1', 'Adminx Loop One',
   '[{"lat":37.5,"lng":-77.5},{"lat":37.504,"lng":-77.5}]', 450, true),
  ('aea1aea1-0000-0000-0000-0000000000e2', 'Adminx Loop Two',
   '[{"lat":37.51,"lng":-77.5},{"lat":37.514,"lng":-77.5}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('aea1aea1-0000-0000-0000-0000000000a1', 'adminx-state-park', 'Adminx State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values
  ('aea1aea1-0000-0000-0000-0000000000c1', 'aea1aea1-0000-0000-0000-0000000000a1',
   'aea1aea1-0000-0000-0000-0000000000e1', 'adminx-loop-one', 'loop', 'osm'),
  ('aea1aea1-0000-0000-0000-0000000000c2', 'aea1aea1-0000-0000-0000-0000000000a1',
   'aea1aea1-0000-0000-0000-0000000000e2', 'adminx-loop-two', 'loop', 'osm');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public)
values
  ('aea2aea2-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ae002', '2026-10-15T14:00:00Z',
   5000, 1200, 'app', 'run', true),
  ('aea2aea2-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000ae002', '2026-10-16T14:00:00Z',
   5000, 1200, 'app', 'run', true);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values
  ('aea3aea3-0000-0000-0000-0000000000f1', 'aea1aea1-0000-0000-0000-0000000000e1',
   'aea2aea2-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ae002', 300, '2026-10-15T14:05:00Z'),
  ('aea3aea3-0000-0000-0000-0000000000f2', 'aea1aea1-0000-0000-0000-0000000000e2',
   'aea2aea2-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000ae002', 280, '2026-10-16T14:05:00Z');

insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
values
  ('aea4aea4-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000ae003',
   'Two park courses, adminx', 'park_courses', 'individual', 2,
   '2026-10-01T00:00:00Z', '2026-11-01T00:00:00Z', true),
  ('aea4aea4-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000ae003',
   'One park course, adminx', 'park_courses', 'individual', 1,
   '2026-10-01T00:00:00Z', '2026-11-01T00:00:00Z', true);
insert into challenge_participants (challenge_id, user_id, completed_at)
values
  ('aea4aea4-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000ae002', '2026-10-16T15:00:00Z'),
  ('aea4aea4-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000ae002', '2026-10-15T15:00:00Z');
insert into challenge_badges (user_id, challenge_id, metric, final_value)
values
  ('00000000-0000-0000-0000-0000000ae002', 'aea4aea4-0000-0000-0000-0000000000b2', 'park_courses', 2),
  ('00000000-0000-0000-0000-0000000ae002', 'aea4aea4-0000-0000-0000-0000000000b1', 'park_courses', 1)
on conflict (user_id, challenge_id) do nothing;

insert into notifications (user_id, kind, park_course_id, park_course_month, park_course_time_s)
values ('00000000-0000-0000-0000-0000000ae002', 'park_course_month_closed',
        'aea1aea1-0000-0000-0000-0000000000c2', '2026-10-01', 280);

-- 1. The insert path awarded both park tiers.
select results_eq(
  $$ select badge_key, tier from achievements
      where user_id = '00000000-0000-0000-0000-0000000ae002'
        and badge_key in ('park_courses', 'park_complete')
      order by badge_key $$,
  $$ values ('park_complete'::text, 'bronze'::text), ('park_courses', 'bronze') $$,
  'fixture: two ok efforts earn park_courses and park_complete bronze'
);

-- ── A non-admin is refused ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae003","role":"authenticated"}';

-- 2.
select throws_ok(
  $$ select admin_set_segment_effort_state('aea3aea3-0000-0000-0000-0000000000f2', 'excluded', 'Not yours to decide.') $$,
  '42501', null,
  'admin_set_segment_effort_state: a non-admin is refused'
);

-- 3.
select throws_ok(
  $$ select * from admin_segment_effort_history('aea3aea3-0000-0000-0000-0000000000f2') $$,
  '42501', null,
  'admin_segment_effort_history: a non-admin is refused'
);

-- 4.
select throws_ok(
  $$ select * from admin_segment_effort('aea3aea3-0000-0000-0000-0000000000f2') $$,
  '42501', null,
  'admin_segment_effort: a non-admin is refused'
);

reset role;

-- 5. The refusal changed nothing.
select is(
  (select state from global_segment_efforts where id = 'aea3aea3-0000-0000-0000-0000000000f2'),
  'ok',
  'a refused call leaves the effort ok'
);

-- ── The admin excludes C2 ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae001","role":"authenticated"}';

-- 6. A reason is required.
select throws_ok(
  $$ select admin_set_segment_effort_state('aea3aea3-0000-0000-0000-0000000000f2', 'excluded', '   ') $$,
  '22023', null,
  'admin_set_segment_effort_state: a blank reason is refused'
);

-- 7.
select is(
  admin_set_segment_effort_state('aea3aea3-0000-0000-0000-0000000000f2', 'excluded',
    'This time is off the board because the track jumps 2 km between two points.'),
  'excluded',
  'admin_set_segment_effort_state: the admin excludes the effort'
);

-- 8. The admin reads the effort.
select results_eq(
  $$ select segment_name, state from admin_segment_effort('aea3aea3-0000-0000-0000-0000000000f2') $$,
  $$ values ('Adminx Loop Two'::text, 'excluded'::text) $$,
  'admin_segment_effort: the admin reads the effort, its course and its state'
);

reset role;

-- 9. The log names the admin as the decider.
select results_eq(
  $$ select old_state, new_state, reason, decided_by from private.segment_effort_state_log
      where effort_id = 'aea3aea3-0000-0000-0000-0000000000f2' $$,
  $$ values ('ok'::text, 'excluded'::text,
             'This time is off the board because the track jumps 2 km between two points.'::text,
             '00000000-0000-0000-0000-0000000ae001'::uuid) $$,
  'the exclusion is logged with the admin as decider'
);

-- 10. What C2 alone earned is gone.
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000ae002' and badge_key = 'park_complete'),
  0,
  'exclusion revokes park_complete bronze, which needed the C2 effort'
);

-- 11. What C1 still earns stays.
select is(
  (select tier from achievements
    where user_id = '00000000-0000-0000-0000-0000000ae002' and badge_key = 'park_courses'),
  'bronze',
  'exclusion keeps park_courses bronze, which the C1 effort still earns'
);

-- 12.
select results_eq(
  $$ select challenge_id from challenge_badges
      where user_id = '00000000-0000-0000-0000-0000000ae002' order by challenge_id $$,
  $$ values ('aea4aea4-0000-0000-0000-0000000000b1'::uuid) $$,
  'exclusion revokes the goal-2 challenge badge and keeps the goal-1 one'
);

-- 13.
select is(
  (select completed_at from challenge_participants
    where user_id = '00000000-0000-0000-0000-0000000ae002'
      and challenge_id = 'aea4aea4-0000-0000-0000-0000000000b2'),
  null,
  'exclusion clears the goal-2 completion'
);

-- 14. The C2 month notice is withdrawn: no ok effort remains for it.
select is(
  (select count(*)::int from notifications
    where user_id = '00000000-0000-0000-0000-0000000ae002' and kind = 'park_course_month_closed'),
  0,
  'exclusion withdraws the month notice the effort placed'
);

-- 15. The runner is told.
select results_eq(
  $$ select kind, run_id from notifications
      where user_id = '00000000-0000-0000-0000-0000000ae002' and kind like 'effort_%' $$,
  $$ values ('effort_off_board'::text, 'aea2aea2-0000-0000-0000-00000000a002'::uuid) $$,
  'exclusion enqueues the runner''s effort_off_board notice for the run'
);

-- ── The admin restores it ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae001","role":"authenticated"}';

-- 16.
select is(
  admin_set_segment_effort_state('aea3aea3-0000-0000-0000-0000000000f2', 'ok',
    'Checked against the watch file: the jump is a tunnel.'),
  'ok',
  'admin_set_segment_effort_state: the admin restores the effort'
);

-- 17. The history, newest first, as the admin sees it.
select results_eq(
  $$ select new_state, reason, decided_by_name
       from admin_segment_effort_history('aea3aea3-0000-0000-0000-0000000000f2') $$,
  $$ values ('ok'::text, 'Checked against the watch file: the jump is a tunnel.'::text, 'Effort Admin'::text),
            ('excluded', 'This time is off the board because the track jumps 2 km between two points.', 'Effort Admin') $$,
  'admin_segment_effort_history: both decisions, newest first, with the reason and the admin'
);

reset role;

-- 18.
select results_eq(
  $$ select state, state_reason from global_segment_efforts where id = 'aea3aea3-0000-0000-0000-0000000000f2' $$,
  $$ values ('ok'::text, null::text) $$,
  'a restored effort is ok with no runner-facing reason'
);

-- 19. The restore trigger gives park_complete back.
select is(
  (select tier from achievements
    where user_id = '00000000-0000-0000-0000-0000000ae002' and badge_key = 'park_complete'),
  'bronze',
  'restore re-awards park_complete bronze'
);

-- 20. The ended challenge is completed again.
select is(
  (select count(*)::int from challenge_badges
    where user_id = '00000000-0000-0000-0000-0000000ae002'
      and challenge_id = 'aea4aea4-0000-0000-0000-0000000000b2'),
  1,
  'restore re-awards the goal-2 challenge badge'
);

-- 21.
select is(
  (select count(*)::int from notifications
    where user_id = '00000000-0000-0000-0000-0000000ae002' and kind = 'effort_back_on_board'),
  1,
  'restore enqueues the runner''s effort_back_on_board notice'
);

-- ── The admin's recompute is limited to the restore path (§ 2633) ──

-- 22. The restore cleared its flag, so nothing later in the transaction
-- inherits it.
select is(
  coalesce(current_setting('threkir.effort_state_restore', true), ''),
  '',
  'the restore clears threkir.effort_state_restore when it is done'
);

-- Take the goal-2 award back by hand, so a recompute for R would award it.
delete from challenge_badges
 where user_id = '00000000-0000-0000-0000-0000000ae002'
   and challenge_id = 'aea4aea4-0000-0000-0000-0000000000b2';
update challenge_participants set completed_at = null
 where user_id = '00000000-0000-0000-0000-0000000ae002'
   and challenge_id = 'aea4aea4-0000-0000-0000-0000000000b2';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae001","role":"authenticated"}';

-- 23.
select throws_ok(
  $$ select recompute_challenge_completion('aea4aea4-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000ae002') $$,
  '42501', null,
  'recompute_challenge_completion: an admin calling directly for another user is refused'
);

set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae003","role":"authenticated"}';
select set_config('threkir.effort_state_restore', '00000000-0000-0000-0000-0000000ae002', true);

-- 24. The flag alone is not enough: the caller must also be an admin.
select throws_ok(
  $$ select recompute_challenge_completion('aea4aea4-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000ae002') $$,
  '42501', null,
  'recompute_challenge_completion: a non-admin is refused even with the restore flag set'
);

reset role;
select set_config('threkir.effort_state_restore', '', true);

-- 25. Neither refused call awarded anything.
select is(
  (select count(*)::int from challenge_badges
    where user_id = '00000000-0000-0000-0000-0000000ae002'
      and challenge_id = 'aea4aea4-0000-0000-0000-0000000000b2'),
  0,
  'the refused recompute calls award no goal-2 badge'
);

-- 26. Positive control: the same recompute on the server path awards it, so
-- the count above is a refusal and not a fixture that could not award.
-- `reset role` leaves the claims in place; clear them so auth.uid() is null.
set local "request.jwt.claims" = '{}';
select recompute_challenge_completion('aea4aea4-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000ae002');
select is(
  (select count(*)::int from challenge_badges
    where user_id = '00000000-0000-0000-0000-0000000ae002'
      and challenge_id = 'aea4aea4-0000-0000-0000-0000000000b2'),
  1,
  'the server-path recompute awards the goal-2 badge the refused calls did not'
);

select * from finish();
rollback;
