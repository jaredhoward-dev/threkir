-- Boards count only on-foot activities (issue #1455 Phase 1, decisions § 2617,
-- migration 20280108051455).
--
-- One park course in America/New_York, October 2026:
--   R  run    300 s   the runner
--   H  hike   350 s   a trail run filed as a hike: on foot, counts
--   C  cycle  200 s   a ride, the fastest time, and on no board
-- V reads the boards and has no effort.
--
-- The ride keeps its effort row (exclude, never delete): its owner still sees
-- the time on run detail, with no place.

begin;

select plan(18);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000f0001', 'authenticated', 'authenticated', 'onfoot-r@pcf.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f0002', 'authenticated', 'authenticated', 'onfoot-h@pcf.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f0003', 'authenticated', 'authenticated', 'onfoot-c@pcf.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f0004', 'authenticated', 'authenticated', 'onfoot-v@pcf.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000f0001', 'Onfoot Runner'),
  ('00000000-0000-0000-0000-0000000f0002', 'Onfoot Hiker'),
  ('00000000-0000-0000-0000-0000000f0003', 'Onfoot Cyclist'),
  ('00000000-0000-0000-0000-0000000f0004', 'Onfoot Viewer');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('f1f1f1f1-0000-0000-0000-0000000000e1', 'Onfoot Loop',
        '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('f1f1f1f1-0000-0000-0000-0000000000a1', 'onfoot-state-park', 'Onfoot State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('f1f1f1f1-0000-0000-0000-0000000000c1', 'f1f1f1f1-0000-0000-0000-0000000000a1',
        'f1f1f1f1-0000-0000-0000-0000000000e1', 'onfoot-loop', 'loop', 'osm');

create temp table pcf_efforts (run_id uuid, user_id uuid, activity text, t integer, at timestamptz);
insert into pcf_efforts values
  ('f2f2f2f2-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000f0001', 'run',   300, '2026-10-15T14:00:00Z'),
  ('f2f2f2f2-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000f0002', 'hike',  350, '2026-10-16T14:00:00Z'),
  ('f2f2f2f2-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000f0003', 'cycle', 200, '2026-10-17T14:00:00Z');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public)
select run_id, user_id, at, 5000, 1200, 'app', activity, jsonb_build_object('activity_type', activity), true
from pcf_efforts;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select 'f1f1f1f1-0000-0000-0000-0000000000e1', run_id, user_id, t, at from pcf_efforts;

-- ── The rule ──

-- 1. The allowlist: run, walk, hike and stroller are on foot; cycle is not; a
--    missing type is the column's default, run.
select results_eq(
  $$ select a, private.is_on_foot_activity(a)
     from (values ('run'), ('walk'), ('hike'), ('stroller'), ('cycle'), (null)) v(a) $$,
  $$ values ('run', true), ('walk', true), ('hike', true), ('stroller', true),
            ('cycle', false), (null::text, true) $$,
  'is_on_foot_activity: run, walk, hike and stroller count; cycle does not'
);

-- 2. Applied to a run, and an unknown run counts nowhere.
select results_eq(
  $$ select private.run_counts_on_boards('f2f2f2f2-0000-0000-0000-000000000001'),
            private.run_counts_on_boards('f2f2f2f2-0000-0000-0000-000000000003'),
            private.run_counts_on_boards('f2f2f2f2-0000-0000-0000-0000000000ff') $$,
  $$ values (true, false, false) $$,
  'run_counts_on_boards: the run counts, the ride and an unknown run do not'
);

-- ── Boards, read by V ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0004"}';

-- 3. A ride gets no board place, though it is the fastest time.
select results_eq(
  $$ select user_id::text, time_seconds
     from global_segment_leaderboard('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid, p_season => 2026) $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001', 300),
            ('00000000-0000-0000-0000-0000000f0002', 350) $$,
  'season board: the ride gets no place; the run and the hike rank'
);

-- 4. The month board, the same rule.
select results_eq(
  $$ select user_id::text, time_seconds
     from global_segment_leaderboard('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid,
                                     p_season => 2026, p_month => 10) $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001', 300),
            ('00000000-0000-0000-0000-0000000f0002', 350) $$,
  'October board: the ride gets no place'
);

-- 5. All time, the same rule.
select is(
  (select count(*)::int
     from global_segment_leaderboard('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid)
    where user_id = '00000000-0000-0000-0000-0000000f0003'),
  0,
  'all-time board: the ride gets no place'
);

-- 6. Most completions: the ride is no completion.
select is(
  (select count(*)::int
     from global_segment_completions('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid, 2026)
    where user_id = '00000000-0000-0000-0000-0000000f0003'),
  0,
  'completions board: the ride is not counted'
);

-- 7. The season record is the run, not the faster ride.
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
  'park_course_records: the season record is the run, not the ride'
);
reset role;
update global_segment_efforts e set started_at = d.started_at
  from season_dates d where d.id = e.id;
set local role authenticated;

-- 8. The runner's rank ignores the faster ride.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0001"}';
select results_eq(
  $$ select rank from global_segment_effort_ranks('f2f2f2f2-0000-0000-0000-000000000001') $$,
  $$ values (1) $$,
  'effort ranks: the faster ride is not a rival'
);

-- ── The cyclist's own view ──
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0003"}';

-- 9. The ride keeps its time in its owner's history, with no place.
select results_eq(
  $$ select time_seconds, season_rank, month_rank
     from run_park_course_times('f2f2f2f2-0000-0000-0000-000000000003') $$,
  $$ values (200, null::integer, null::integer) $$,
  'run_park_course_times: the ride keeps its time and has no season or month place'
);

-- 10. And no rank on run detail.
select is(
  (select count(*)::int from global_segment_effort_ranks('f2f2f2f2-0000-0000-0000-000000000003')),
  0,
  'effort ranks: the ride has no rank'
);

reset role;

-- ── Badges ──

-- 11. The ride completes no park course for the park badges.
select is(
  (select count(*)::int from achievement_tiers_met('00000000-0000-0000-0000-0000000f0003')
    where badge_key in ('park_courses', 'park_complete', 'park_passport', 'park_months')),
  0,
  'achievement_tiers_met: a ride earns no park badge'
);

-- 12. The run does.
select is(
  (select tier from achievement_tiers_met('00000000-0000-0000-0000-0000000f0001')
    where badge_key = 'park_courses'),
  'bronze',
  'achievement_tiers_met: the run earns the park_courses bronze'
);

-- ── A park_courses challenge with no activity type ──
-- One course in the window is the goal. R (run) and C (ride) both join.
insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
values ('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0001',
        'Any park course', 'park_courses', 'individual', 1,
        '2026-10-01T00:00:00Z', '2026-11-01T00:00:00Z', true);
insert into challenge_participants (challenge_id, user_id)
values ('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0001'),
       ('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0003');

-- No signed-in caller here, so the function's own-user check doesn't apply.
set local "request.jwt.claims" = '';
select recompute_challenge_completion('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0001');
select recompute_challenge_completion('f3f3f3f3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000f0003');
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f0001"}';

-- 13. The challenge board counts the run's course and not the ride's.
select results_eq(
  $$ select user_id::text, value::int
     from challenge_leaderboard('f3f3f3f3-0000-0000-0000-0000000000e1', false)
     order by user_id $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001', 1),
            ('00000000-0000-0000-0000-0000000f0003', 0) $$,
  'challenge_leaderboard: a ride completes no park course on a challenge with no activity type'
);

-- 14. The run earns the challenge badge.
select is(
  (select count(*)::int from challenge_badges
    where challenge_id = 'f3f3f3f3-0000-0000-0000-0000000000e1'
      and user_id = '00000000-0000-0000-0000-0000000f0001'),
  1,
  'recompute_challenge_completion: the run earns the challenge badge'
);

-- 15. The ride does not.
select is(
  (select count(*)::int from challenge_badges
    where challenge_id = 'f3f3f3f3-0000-0000-0000-0000000000e1'
      and user_id = '00000000-0000-0000-0000-0000000f0003'),
  0,
  'recompute_challenge_completion: a ride earns no park_courses challenge badge'
);

-- ── Month-close notice ──
update private.feature_flags set enabled = true where name = 'park_course_month_notices';

-- 16. October closes: the runner and the hiker are told, the cyclist is not.
-- The sweep closes the month on every course in the database, so its
-- return counts any other data's notices too: read this course's rows.
create temp table pcf_month_notices on commit drop as
  select public.enqueue_park_course_month_notices('2026-11-02T12:00:00Z') as enqueued;

select results_eq(
  $$ select user_id::text from notifications
      where kind = 'park_course_month_closed'
        and park_course_id = 'f1f1f1f1-0000-0000-0000-0000000000c1'
      order by user_id $$,
  $$ values ('00000000-0000-0000-0000-0000000f0001'),
            ('00000000-0000-0000-0000-0000000f0002') $$,
  'month-close notices: two, for the run and the hike'
);

-- 17. The return is the number of notices the sweep wrote.
select is(
  (select enqueued from pcf_month_notices),
  (select count(*)::int from notifications
    where kind = 'park_course_month_closed' and created_at = now()),
  'month-close notices: the sweep returns the number it wrote'
);

-- 18. None for the ride.
select is(
  (select count(*)::int from notifications
    where user_id = '00000000-0000-0000-0000-0000000f0003'
      and kind = 'park_course_month_closed'),
  0,
  'month-close notices: none for the ride'
);

select * from finish();
rollback;
