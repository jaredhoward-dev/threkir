-- Boards skip manual, trainer and flagged imports (issue #1455 Phase 1,
-- decisions § 2623, migration 20280108141455).
--
-- One park course in America/New_York, October 2026, all runs on foot:
--   A  app run, no provenance (unknown)   300 s   counts
--   S  Strava import, `recorded`          320 s   counts
--   M  Strava import, `manual`            200 s   on no board
--   T  Health Connect import, `trainer`   210 s   on no board
--   F  Strava import, `flagged`           220 s   on no board
-- V reads the boards and has no effort. A sixth run, unknown to every reader,
-- carries a provenance word no reader has classified and has no effort.
--
-- The excluded runs keep their effort rows (exclude, never delete).

begin;

select plan(14);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000e0001', 'authenticated', 'authenticated', 'prov-a@pcp.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000e0002', 'authenticated', 'authenticated', 'prov-s@pcp.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000e0003', 'authenticated', 'authenticated', 'prov-m@pcp.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000e0004', 'authenticated', 'authenticated', 'prov-t@pcp.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000e0005', 'authenticated', 'authenticated', 'prov-f@pcp.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000e0006', 'authenticated', 'authenticated', 'prov-v@pcp.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000e0001', 'Prov App'),
  ('00000000-0000-0000-0000-0000000e0002', 'Prov Strava'),
  ('00000000-0000-0000-0000-0000000e0003', 'Prov Manual'),
  ('00000000-0000-0000-0000-0000000e0004', 'Prov Trainer'),
  ('00000000-0000-0000-0000-0000000e0005', 'Prov Flagged'),
  ('00000000-0000-0000-0000-0000000e0006', 'Prov Viewer');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('e1e1e1e1-0000-0000-0000-0000000000e1', 'Provenance Loop',
        '[{"lat":37.1,"lng":-77.1},{"lat":37.104,"lng":-77.1}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('e1e1e1e1-0000-0000-0000-0000000000a1', 'provenance-state-park', 'Provenance State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('e1e1e1e1-0000-0000-0000-0000000000c1', 'e1e1e1e1-0000-0000-0000-0000000000a1',
        'e1e1e1e1-0000-0000-0000-0000000000e1', 'provenance-loop', 'loop', 'osm');

create temp table pcp_efforts (run_id uuid, user_id uuid, source text, provenance text, t integer, at timestamptz);
insert into pcp_efforts values
  ('e2e2e2e2-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000e0001', 'app',           null,       300, '2026-10-15T14:00:00Z'),
  ('e2e2e2e2-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000e0002', 'strava',        'recorded', 320, '2026-10-16T14:00:00Z'),
  ('e2e2e2e2-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000e0003', 'strava',        'manual',   200, '2026-10-17T14:00:00Z'),
  ('e2e2e2e2-0000-0000-0000-000000000004', '00000000-0000-0000-0000-0000000e0004', 'healthconnect', 'trainer',  210, '2026-10-18T14:00:00Z'),
  ('e2e2e2e2-0000-0000-0000-000000000005', '00000000-0000-0000-0000-0000000e0005', 'strava',        'flagged',  220, '2026-10-19T14:00:00Z');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public)
select run_id, user_id, at, 5000, 1200, source, 'run',
       case when provenance is null then '{}'::jsonb
            else jsonb_build_object('import_provenance', provenance) end,
       true
from pcp_efforts;

-- The unclassified word, on a run with no effort.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public)
values ('e2e2e2e2-0000-0000-0000-000000000006', '00000000-0000-0000-0000-0000000e0001',
        '2026-10-20T14:00:00Z', 5000, 1200, 'strava', 'run',
        '{"import_provenance":"virtual"}', true);

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select 'e1e1e1e1-0000-0000-0000-0000000000e1', run_id, user_id, t, at from pcp_efforts;

-- ── The rule ──

-- 1. No provenance and `recorded` count; manual, trainer, flagged and a word
--    nobody classified do not.
select results_eq(
  $$ select private.run_counts_on_boards('e2e2e2e2-0000-0000-0000-000000000001'),
            private.run_counts_on_boards('e2e2e2e2-0000-0000-0000-000000000002'),
            private.run_counts_on_boards('e2e2e2e2-0000-0000-0000-000000000003'),
            private.run_counts_on_boards('e2e2e2e2-0000-0000-0000-000000000004'),
            private.run_counts_on_boards('e2e2e2e2-0000-0000-0000-000000000005'),
            private.run_counts_on_boards('e2e2e2e2-0000-0000-0000-000000000006') $$,
  $$ values (true, true, false, false, false, false) $$,
  'run_counts_on_boards: unknown and recorded count; manual, trainer, flagged and an unclassified word do not'
);

-- ── Boards, read by V ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e0006"}';

-- 2. The three faster imports get no season place; the app run and the
--    recorded import rank.
select results_eq(
  $$ select user_id::text, time_seconds
     from global_segment_leaderboard('e1e1e1e1-0000-0000-0000-0000000000e1'::uuid, p_season => 2026) $$,
  $$ values ('00000000-0000-0000-0000-0000000e0001', 300),
            ('00000000-0000-0000-0000-0000000e0002', 320) $$,
  'season board: manual, trainer and flagged runs get no place; the app run and the recorded import rank'
);

-- 3. The month board, the same rule.
select results_eq(
  $$ select user_id::text, time_seconds
     from global_segment_leaderboard('e1e1e1e1-0000-0000-0000-0000000000e1'::uuid,
                                     p_season => 2026, p_month => 10) $$,
  $$ values ('00000000-0000-0000-0000-0000000e0001', 300),
            ('00000000-0000-0000-0000-0000000e0002', 320) $$,
  'October board: manual, trainer and flagged runs get no place'
);

-- 4. Most completions: none of the three is a completion.
select is(
  (select count(*)::int
     from global_segment_completions('e1e1e1e1-0000-0000-0000-0000000000e1'::uuid, 2026)
    where user_id in ('00000000-0000-0000-0000-0000000e0003',
                      '00000000-0000-0000-0000-0000000e0004',
                      '00000000-0000-0000-0000-0000000e0005')),
  0,
  'completions board: manual, trainer and flagged runs are not counted'
);

-- 5. The season record is the app run, not the faster manual entry.
--    park_course_records() reads the season now() is in, so the efforts are
--    moved to now() for this one read: a fixed date passes only in its own year.
reset role;
create temp table season_dates on commit drop as
  select id, started_at from global_segment_efforts
   where global_segment_id = 'e1e1e1e1-0000-0000-0000-0000000000e1';
update global_segment_efforts set started_at = now()
 where global_segment_id = 'e1e1e1e1-0000-0000-0000-0000000000e1';
set local role authenticated;
select results_eq(
  $$ select user_id::text, time_seconds from park_course_records()
     where course_id = 'e1e1e1e1-0000-0000-0000-0000000000c1' $$,
  $$ values ('00000000-0000-0000-0000-0000000e0001', 300) $$,
  'park_course_records: the season record is the app run, not a faster manual entry'
);
reset role;
update global_segment_efforts e set started_at = d.started_at
  from season_dates d where d.id = e.id;
set local role authenticated;

-- 6. The app run's rank ignores the three faster imports.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e0001"}';
select results_eq(
  $$ select rank from global_segment_effort_ranks('e2e2e2e2-0000-0000-0000-000000000001') $$,
  $$ values (1) $$,
  'effort ranks: manual, trainer and flagged runs are not rivals'
);

-- ── The manual runner's own view ──
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e0003"}';

-- 7. The manual entry keeps its time in its owner's history, with no place.
select results_eq(
  $$ select time_seconds, season_rank, month_rank, counts_on_boards
     from run_park_course_times('e2e2e2e2-0000-0000-0000-000000000003') $$,
  $$ values (200, null::integer, null::integer, false) $$,
  'run_park_course_times: the manual entry keeps its time, has no place and says it does not count'
);

reset role;

-- ── Badges ──

-- 8. A manual entry completes no park course for the park badges.
select is(
  (select count(*)::int from achievement_tiers_met('00000000-0000-0000-0000-0000000e0003')
    where badge_key in ('park_courses', 'park_complete', 'park_passport', 'park_months')),
  0,
  'achievement_tiers_met: a manual entry earns no park badge'
);

-- 9. A flagged import neither.
select is(
  (select count(*)::int from achievement_tiers_met('00000000-0000-0000-0000-0000000e0005')
    where badge_key in ('park_courses', 'park_complete', 'park_passport', 'park_months')),
  0,
  'achievement_tiers_met: a flagged import earns no park badge'
);

-- 10. The recorded import does.
select is(
  (select tier from achievement_tiers_met('00000000-0000-0000-0000-0000000e0002')
    where badge_key = 'park_courses'),
  'bronze',
  'achievement_tiers_met: a recorded import earns the park_courses bronze'
);

-- ── A park_courses challenge with no activity type ──
insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
values ('e3e3e3e3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000e0001',
        'Any park course, provenance', 'park_courses', 'individual', 1,
        '2026-10-01T00:00:00Z', '2026-11-01T00:00:00Z', true);
insert into challenge_participants (challenge_id, user_id)
values ('e3e3e3e3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000e0001'),
       ('e3e3e3e3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000e0004');

-- No signed-in caller here, so the function's own-user check doesn't apply.
set local "request.jwt.claims" = '';
select recompute_challenge_completion('e3e3e3e3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000e0001');
select recompute_challenge_completion('e3e3e3e3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000e0004');
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e0001"}';

-- 11. The challenge board counts the app run's course and not the trainer run's.
select results_eq(
  $$ select user_id::text, value::int
     from challenge_leaderboard('e3e3e3e3-0000-0000-0000-0000000000e1', false)
     order by user_id $$,
  $$ values ('00000000-0000-0000-0000-0000000e0001', 1),
            ('00000000-0000-0000-0000-0000000e0004', 0) $$,
  'challenge_leaderboard: a trainer run completes no park course'
);

-- ── Month-close notice ──
update private.feature_flags set enabled = true where name = 'park_course_month_notices';

-- 12. October closes: the app runner and the recorded import are told.
-- The sweep closes the month on every course in the database, so its
-- return counts any other data's notices too: read this course's rows.
create temp table pcp_month_notices on commit drop as
  select public.enqueue_park_course_month_notices('2026-11-02T12:00:00Z') as enqueued;

select results_eq(
  $$ select user_id::text from notifications
      where kind = 'park_course_month_closed'
        and park_course_id = 'e1e1e1e1-0000-0000-0000-0000000000c1'
      order by user_id $$,
  $$ values ('00000000-0000-0000-0000-0000000e0001'),
            ('00000000-0000-0000-0000-0000000e0002') $$,
  'month-close notices: two, for the app run and the recorded import'
);

-- 13. The return is the number of notices the sweep wrote.
select is(
  (select enqueued from pcp_month_notices),
  (select count(*)::int from notifications
    where kind = 'park_course_month_closed' and created_at = now()),
  'month-close notices: the sweep returns the number it wrote'
);

-- 14. None for the manual, trainer or flagged runners.
select is(
  (select count(*)::int from notifications
    where user_id in ('00000000-0000-0000-0000-0000000e0003',
                      '00000000-0000-0000-0000-0000000e0004',
                      '00000000-0000-0000-0000-0000000e0005')
      and kind = 'park_course_month_closed'),
  0,
  'month-close notices: none for manual, trainer or flagged runs'
);

select * from finish();
rollback;
