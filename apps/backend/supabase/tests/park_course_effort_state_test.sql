-- The catalogue effort state (issue #1455 Phase 2, decisions § 2626,
-- migrations 20280108154723 + 20280108154724).
--
-- One park course in America/New_York, October 2026, all public app runs on
-- foot:
--   A  state ok             300 s   counts
--   X  state excluded       200 s   on no board; its owner sees it and why
--   U  state under_review   210 s   on no board
-- V reads the boards and has no effort. X has a second run with no effort,
-- for the forged-insert check.
--
-- The non-ok efforts keep their rows (exclude, never delete).

begin;

select plan(24);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000f0001', 'authenticated', 'authenticated', 'state-a@pces.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f0002', 'authenticated', 'authenticated', 'state-x@pces.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f0003', 'authenticated', 'authenticated', 'state-u@pces.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f0004', 'authenticated', 'authenticated', 'state-v@pces.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000f0001', 'State Ok'),
  ('00000000-0000-0000-0000-0000000f0002', 'State Excluded'),
  ('00000000-0000-0000-0000-0000000f0003', 'State Review'),
  ('00000000-0000-0000-0000-0000000f0004', 'State Viewer');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('f1f1f1f1-0000-0000-0000-0000000000e1', 'State Loop',
        '[{"lat":37.2,"lng":-77.2},{"lat":37.204,"lng":-77.2}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('f1f1f1f1-0000-0000-0000-0000000000a1', 'effort-state-park', 'Effort State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('f1f1f1f1-0000-0000-0000-0000000000c1', 'f1f1f1f1-0000-0000-0000-0000000000a1',
        'f1f1f1f1-0000-0000-0000-0000000000e1', 'state-loop', 'loop', 'osm');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public)
values
  ('f2f2f2f2-0000-0000-0000-00000000f001', '00000000-0000-0000-0000-0000000f0001', '2026-10-15T14:00:00Z', 5000, 1200, 'app', 'run', true),
  ('f2f2f2f2-0000-0000-0000-00000000f002', '00000000-0000-0000-0000-0000000f0002', '2026-10-16T14:00:00Z', 5000, 1200, 'app', 'run', true),
  ('f2f2f2f2-0000-0000-0000-00000000f003', '00000000-0000-0000-0000-0000000f0003', '2026-10-17T14:00:00Z', 5000, 1200, 'app', 'run', true),
  ('f2f2f2f2-0000-0000-0000-00000000f004', '00000000-0000-0000-0000-0000000f0002', '2026-10-18T14:00:00Z', 5000, 1200, 'app', 'run', true);

-- A is written without a state, as every existing row and every writer does.
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
values ('f1f1f1f1-0000-0000-0000-0000000000e1', 'f2f2f2f2-0000-0000-0000-00000000f001',
        '00000000-0000-0000-0000-0000000f0001', 300, '2026-10-15T14:00:00Z');

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at,
                                    state, state_reason)
values
  ('f1f1f1f1-0000-0000-0000-0000000000e1', 'f2f2f2f2-0000-0000-0000-00000000f002',
   '00000000-0000-0000-0000-0000000f0002', 200, '2026-10-16T14:00:00Z',
   'excluded', 'This time is off the board because the track jumps 2 km between two points.'),
  ('f1f1f1f1-0000-0000-0000-0000000000e1', 'f2f2f2f2-0000-0000-0000-00000000f003',
   '00000000-0000-0000-0000-0000000f0003', 210, '2026-10-17T14:00:00Z',
   'under_review', 'This time is held while someone checks it.');

-- ── The column and the rule ──

-- 1. A row written without a state is `ok`.
select is(
  (select state from global_segment_efforts where run_id = 'f2f2f2f2-0000-0000-0000-00000000f001'),
  'ok',
  'state defaults to ok'
);

-- 2. Only ok counts, and only on a run that counts.
select results_eq(
  $$ select private.effort_counts_on_boards('f2f2f2f2-0000-0000-0000-00000000f001', 'ok'),
            private.effort_counts_on_boards('f2f2f2f2-0000-0000-0000-00000000f001', 'excluded'),
            private.effort_counts_on_boards('f2f2f2f2-0000-0000-0000-00000000f001', 'under_review'),
            private.effort_counts_on_boards('f2f2f2f2-0000-0000-0000-00000000f001', null),
            private.effort_counts_on_boards('f2f2f2f2-0000-0000-0000-0000000000ff', 'ok') $$,
  $$ values (true, false, false, false, false) $$,
  'effort_counts_on_boards: ok on a counting run counts; excluded, under_review, null and an unknown run do not'
);

-- 3. A state outside the three is refused.
select throws_ok(
  $$ update global_segment_efforts set state = 'banned', state_reason = 'x'
      where run_id = 'f2f2f2f2-0000-0000-0000-00000000f001' $$,
  '23514', null,
  'state check: a value outside ok, excluded and under_review is refused'
);

-- 4. A non-ok state needs a reason.
select throws_ok(
  $$ update global_segment_efforts set state = 'excluded'
      where run_id = 'f2f2f2f2-0000-0000-0000-00000000f001' $$,
  '23514', null,
  'decision check: excluded with no reason is refused'
);

-- ── Boards, read by V ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0004"}';

-- 5. The season board is A alone.
select results_eq(
  $$ select user_id::text, time_seconds
     from global_segment_leaderboard('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid, p_season => 2026) $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001', 300) $$,
  'season board: excluded and under-review efforts get no place'
);

-- 6. The month board, the same.
select results_eq(
  $$ select user_id::text, time_seconds
     from global_segment_leaderboard('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid,
                                     p_season => 2026, p_month => 10) $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001', 300) $$,
  'October board: excluded and under-review efforts get no place'
);

-- 7. Neither is a completion.
select is(
  (select count(*)::int
     from global_segment_completions('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid, 2026)
    where user_id in ('00000000-0000-0000-0000-0000000f0002',
                      '00000000-0000-0000-0000-0000000f0003')),
  0,
  'completions board: excluded and under-review efforts are not counted'
);

-- 8. The season record is A, not the faster excluded time.
--    park_course_records() reads the season now() is in, so the efforts are
--    moved to now() for this one read: a fixed date passes only in its own year.
reset role;
create temp table season_dates on commit drop as
  select id, started_at from global_segment_efforts
   where global_segment_id = 'f1f1f1f1-0000-0000-0000-0000000000e1';
update global_segment_efforts set started_at = now()
 where global_segment_id = 'f1f1f1f1-0000-0000-0000-0000000000e1';
set local role authenticated;
select results_eq(
  $$ select user_id::text, time_seconds from park_course_records()
     where course_id = 'f1f1f1f1-0000-0000-0000-0000000000c1' $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001', 300) $$,
  'park_course_records: the record is the ok effort, not a faster excluded one'
);
reset role;
update global_segment_efforts e set started_at = d.started_at
  from season_dates d where d.id = e.id;
set local role authenticated;

-- 9. The base table shows V only the ok effort.
select results_eq(
  $$ select user_id::text from global_segment_efforts
     where global_segment_id = 'f1f1f1f1-0000-0000-0000-0000000000e1' $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001') $$,
  'select policy: the public sees only ok efforts'
);

-- 10. A's rank ignores the two faster non-ok efforts.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0001"}';
select results_eq(
  $$ select rank from global_segment_effort_ranks('f2f2f2f2-0000-0000-0000-00000000f001') $$,
  $$ values (1) $$,
  'effort ranks: excluded and under-review efforts are not rivals'
);

-- ── X's own view ──
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0002"}';

-- 11. X sees its own excluded effort and the reason.
select results_eq(
  $$ select state, state_reason from global_segment_efforts
     where global_segment_id = 'f1f1f1f1-0000-0000-0000-0000000000e1'
       and user_id = '00000000-0000-0000-0000-0000000f0002' $$,
  $$ values ('excluded'::text, 'This time is off the board because the track jumps 2 km between two points.'::text) $$,
  'select policy: the owner sees their own excluded effort and its reason'
);

-- 12. Run detail keeps the time, with no place, and says why.
select results_eq(
  $$ select time_seconds, season_rank, month_rank, state, state_reason, counts_on_boards
     from run_park_course_times('f2f2f2f2-0000-0000-0000-00000000f002') $$,
  $$ values (200, null::integer, null::integer, 'excluded'::text,
             'This time is off the board because the track jumps 2 km between two points.'::text, false) $$,
  'run_park_course_times: the excluded effort keeps its time, has no place and carries its reason'
);

-- 13. X cannot delete the excluded effort (and so cannot re-insert it as ok).
select throws_ok(
  $$ delete from global_segment_efforts
      where run_id = 'f2f2f2f2-0000-0000-0000-00000000f002' $$,
  '42501', null,
  'no client delete: the owner cannot delete an excluded effort'
);

-- 14. X cannot write a decided row itself.
select throws_ok(
  $$ insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at,
                                         state, state_reason)
     values ('f1f1f1f1-0000-0000-0000-0000000000e1', 'f2f2f2f2-0000-0000-0000-00000000f004',
             '00000000-0000-0000-0000-0000000f0002', 400, '2026-10-18T14:00:00Z',
             'excluded', 'forged') $$,
  '42501', null,
  'no client insert: the owner cannot write a non-ok state'
);

-- 15. The runner cannot read the decision log, so never sees the decider.
select throws_ok(
  $$ select decided_by from private.segment_effort_state_log $$,
  '42501', null,
  'the decision log is not readable by an authenticated runner'
);

-- 16. Their own row carries no decider either.
select hasnt_column('public', 'global_segment_efforts', 'state_decided_by',
  'global_segment_efforts has no decider column for the runner to read');

reset role;

-- ── The decision log ──

-- 17. Inserting a decided row logged it, with no decider (no JWT: the system).
select results_eq(
  $$ select old_state, new_state, decided_by
     from private.segment_effort_state_log l
     join global_segment_efforts e on e.id = l.effort_id
     where e.run_id = 'f2f2f2f2-0000-0000-0000-00000000f002' $$,
  $$ values (null::text, 'excluded'::text, null::uuid) $$,
  'state log: a decided insert writes one row, decided_by null for a system write'
);

-- 18. A state change under an admin's JWT logs that admin, old and new state and the reason.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0004"}';
update global_segment_efforts
   set state = 'excluded', state_reason = 'This time is off the board: the run was recorded on a bike.'
 where run_id = 'f2f2f2f2-0000-0000-0000-00000000f003';
set local "request.jwt.claims" = '';
select results_eq(
  $$ select old_state, new_state, reason, decided_by
     from private.segment_effort_state_log l
     join global_segment_efforts e on e.id = l.effort_id
     where e.run_id = 'f2f2f2f2-0000-0000-0000-00000000f003'
     order by l.id desc limit 1 $$,
  $$ values ('under_review'::text, 'excluded'::text, 'This time is off the board: the run was recorded on a bike.'::text,
             '00000000-0000-0000-0000-0000000f0004'::uuid) $$,
  'state log: a change records old and new state, the reason and the deciding admin'
);
-- ── Badges ──

-- 15. The excluded effort completes no park course for the park badges.
select is(
  (select count(*)::int from achievement_tiers_met('00000000-0000-0000-0000-0000000f0002')
    where badge_key in ('park_courses', 'park_complete', 'park_passport', 'park_months')),
  0,
  'achievement_tiers_met: an excluded effort earns no park badge'
);

-- 16. Nor the held one.
select is(
  (select count(*)::int from achievement_tiers_met('00000000-0000-0000-0000-0000000f0003')
    where badge_key in ('park_courses', 'park_complete', 'park_passport', 'park_months')),
  0,
  'achievement_tiers_met: an effort held and then excluded earns no park badge'
);

-- ── A park_courses challenge ──
insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
values ('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0001',
        'Any park course, effort state', 'park_courses', 'individual', 1,
        '2026-10-01T00:00:00Z', '2026-11-01T00:00:00Z', true);
insert into challenge_participants (challenge_id, user_id)
values ('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0001'),
       ('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0003');

-- No signed-in caller here, so the function's own-user check doesn't apply.
set local "request.jwt.claims" = '';
select recompute_challenge_completion('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0001');
select recompute_challenge_completion('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0003');
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0001"}';

-- 17. The challenge board counts A's course and not the held one.
select results_eq(
  $$ select user_id::text, value::int
     from challenge_leaderboard('f3f3f3f3-0000-0000-0000-0000000000e1', false)
     order by user_id $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001', 1),
            ('00000000-0000-0000-0000-0000000f0003', 0) $$,
  'challenge_leaderboard: a held-then-excluded effort completes no park course'
);

-- ── Month-close notice ──
update private.feature_flags set enabled = true where name = 'park_course_month_notices';

-- 18. October closes: only A is told.
-- The sweep closes the month on every course in the database, so its
-- return counts any other data's notices too: read this course's rows.
create temp table pces_month_notices on commit drop as
  select public.enqueue_park_course_month_notices('2026-11-02T12:00:00Z') as enqueued;

select results_eq(
  $$ select user_id::text from notifications
      where kind = 'park_course_month_closed'
        and park_course_id = 'f1f1f1f1-0000-0000-0000-0000000000c1'
      order by user_id $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001') $$,
  'month-close notices: one, for the ok effort'
);

-- 19. The return is the number of notices the sweep wrote.
select is(
  (select enqueued from pces_month_notices),
  (select count(*)::int from notifications
    where kind = 'park_course_month_closed' and created_at = now()),
  'month-close notices: the sweep returns the number it wrote'
);

-- 20. None for X or U.
select is(
  (select count(*)::int from notifications
    where user_id in ('00000000-0000-0000-0000-0000000f0002',
                      '00000000-0000-0000-0000-0000000f0003')
      and kind = 'park_course_month_closed'),
  0,
  'month-close notices: none for excluded or under-review efforts'
);

select * from finish();
rollback;
