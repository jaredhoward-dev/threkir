-- Pins migrations 20280221110000 (decisions § 3045) and 20280310110000
-- (§ 3114): the Claude connector logs a manual run and moves a planned
-- workout for its own user.
--
--   1. With a live grant session and the `mcp_training_write` flag on, a
--      manual run is inserted as the app's Add run writes it, private unless
--      the runner's privacy_default is public, and the insert fires the same
--      triggers an app save does (a personal record).
--      It also completes a joined challenge the run reaches, as the web's
--      recomputeChallengesForRun does after its insert.
--   2. Each payload rule is refused with its own message under MCPV1: a
--      duration of 864000 s (the repair placeholder) while 863999 s is
--      logged, a pace faster than any world record for that distance and
--      activity while the boundary itself is logged, a run that ends in the
--      future, and one from before 2000.
--   2b. A repeated request_id returns the first run and writes nothing; the
--      same id with other details is refused.
--   2c. A run already in the history is not logged again, whatever source
--      recorded it, without describing one Claude cannot see; a second run
--      the same day, or straight after another, is.
--   2d. A hand-logged run past the pace is no personal record however it got
--      into the table; the pace bounds match the web and phone forms'.
--   3. Creates stop at 30 a UTC day, spending nothing when refused.
--   4. A planned workout of the caller's own moves, trading days with the
--      row on the new day; a same-day move changes nothing.
--   5. Another runner's workout and a template's are refused as not found; a
--      completed workout, a day held by a completed workout or a race, a day
--      outside the plan week and a day already past are refused. A skipped
--      workout moves, and is traded, keeping its skip, as the app's picker
--      allows (plan_move.ts).
--   6. The flag off, or the session gone, refuses both writes.
--   7. Neither `authenticated` nor `anon` can call them.
begin;
select plan(75);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpt.local', '', now(), now()),
  ('3e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpt.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_training_write', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3e000000-0000-4000-8000-00000000005a', '3e000000-0000-4000-8000-0000000000a1', now(), now());

-- A's dense week in 2031 (every day holds a row, as the generator writes),
-- a week that started three days ago, a template, and B's plan.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template)
values
  ('3e000000-0000-4000-8000-000000000001', '3e000000-0000-4000-8000-0000000000a1', 'Dense', 'distance_10k', 10000, '2031-03-03', '2031-03-09', 4, 'active', false, false),
  ('3e000000-0000-4000-8000-000000000002', '3e000000-0000-4000-8000-0000000000a1', 'Now', 'distance_10k', 10000, current_date - 3, current_date + 3, 4, 'active', false, false),
  ('3e000000-0000-4000-8000-000000000003', '3e000000-0000-4000-8000-0000000000a1', 'Template', 'distance_10k', 10000, '2031-03-03', '2031-03-09', 4, 'completed', true, false),
  ('3e000000-0000-4000-8000-000000000004', '3e000000-0000-4000-8000-0000000000b2', 'B plan', 'distance_10k', 10000, '2031-03-03', '2031-03-09', 4, 'active', false, false);
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('3e000000-0000-4000-8000-000000000011', '3e000000-0000-4000-8000-000000000001', 0, 'base', 30000),
  ('3e000000-0000-4000-8000-000000000012', '3e000000-0000-4000-8000-000000000002', 0, 'base', 30000),
  ('3e000000-0000-4000-8000-000000000013', '3e000000-0000-4000-8000-000000000003', 0, 'base', 30000),
  ('3e000000-0000-4000-8000-000000000014', '3e000000-0000-4000-8000-000000000004', 0, 'base', 30000);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m) values
  ('3e000000-0000-4000-8000-000000000021', '3e000000-0000-4000-8000-000000000011', '2031-03-03', 'rest', null),
  ('3e000000-0000-4000-8000-000000000022', '3e000000-0000-4000-8000-000000000011', '2031-03-04', 'tempo', 8000),
  ('3e000000-0000-4000-8000-000000000023', '3e000000-0000-4000-8000-000000000011', '2031-03-05', 'easy', 6000),
  ('3e000000-0000-4000-8000-000000000024', '3e000000-0000-4000-8000-000000000011', '2031-03-06', 'rest', null),
  ('3e000000-0000-4000-8000-000000000025', '3e000000-0000-4000-8000-000000000011', '2031-03-07', 'easy', 6000),
  ('3e000000-0000-4000-8000-000000000026', '3e000000-0000-4000-8000-000000000011', '2031-03-08', 'race', 10000),
  ('3e000000-0000-4000-8000-000000000027', '3e000000-0000-4000-8000-000000000011', '2031-03-09', 'long', 10000),
  ('3e000000-0000-4000-8000-000000000031', '3e000000-0000-4000-8000-000000000012', current_date + 1, 'easy', 6000),
  ('3e000000-0000-4000-8000-000000000041', '3e000000-0000-4000-8000-000000000013', '2031-03-04', 'easy', 6000),
  ('3e000000-0000-4000-8000-000000000051', '3e000000-0000-4000-8000-000000000014', '2031-03-04', 'easy', 6000);
-- 03-05's easy run is ticked done; 03-07's is skipped.
update plan_workouts set manually_completed = true where id = '3e000000-0000-4000-8000-000000000023';
update plan_workouts set skipped_at = now() where id = '3e000000-0000-4000-8000-000000000025';

-- A joined distance challenge A's first logged run (5 km) completes.
insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
values ('3e000000-0000-4000-8000-000000000061', '3e000000-0000-4000-8000-0000000000a1', 'Three km', 'distance', 'individual', 3000,
        now() - interval '3 days', now() + interval '3 days', true);
insert into challenge_participants (challenge_id, user_id)
values ('3e000000-0000-4000-8000-000000000061', '3e000000-0000-4000-8000-0000000000a1');

create temporary table mcpt (k text primary key, id uuid, is_public boolean, followers_only boolean, repeated boolean) on commit drop;
grant all on mcpt to mcp_connector;
grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Log a manual run ──
insert into mcpt (k, id, is_public, followers_only)
select 'a', id, is_public, followers_only from mcp_log_manual_run(jsonb_build_object(
  'started_at', to_char((now() - interval '1 day') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
  'distance_m', 5000, 'duration_s', 1500, 'elevation_gain_m', 40));

reset role;
select ok((select user_id = '3e000000-0000-4000-8000-0000000000a1' and source = 'app' and activity_type = 'run'
                  and track_url is null and distance_m = 5000 and duration_s = 1500 and elevation_gain_m = 40
             from runs where id = (select id from mcpt where k = 'a')),
  'the run is the token user''s, source app, no track, with the distance, time and climb sent');
select is((select metadata from runs where id = (select id from mcpt where k = 'a')), '{"manual_entry": true}'::jsonb,
  'the run carries only manual_entry in its metadata, as the app''s Add run writes it');
select ok((select not is_public and not followers_only from mcpt where k = 'a'),
  'with no privacy_default the run is owner-only');
select ok(exists (select 1 from personal_records
                   where user_id = '3e000000-0000-4000-8000-0000000000a1' and distance = '5k'
                     and run_id = (select id from mcpt where k = 'a')),
  'the insert fires the personal-records trigger, as an app save does');
select ok(exists (select 1 from challenge_badges
                   where user_id = '3e000000-0000-4000-8000-0000000000a1'
                     and challenge_id = '3e000000-0000-4000-8000-000000000061'),
  'the run that reaches a joined challenge''s goal awards its badge, as the web''s recompute after a save does');
select ok((select completed_at is not null from challenge_participants
            where user_id = '3e000000-0000-4000-8000-0000000000a1'
              and challenge_id = '3e000000-0000-4000-8000-000000000061'),
  'and stamps the challenge completed');

insert into user_settings (user_id, prefs) values ('3e000000-0000-4000-8000-0000000000a1', '{"privacy_default":"public"}')
  on conflict (user_id) do update set prefs = excluded.prefs;
set local role mcp_connector;
insert into mcpt (k, id, is_public, followers_only)
select 'p', id, is_public, followers_only from mcp_log_manual_run(jsonb_build_object(
  'activity_type', 'walk',
  'started_at', to_char((now() - interval '2 days') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
  'distance_m', 3000, 'duration_s', 1800));
reset role;
select ok((select is_public from mcpt where k = 'p'), 'a privacy_default of public publishes the run, as the app does');
select is((select activity_type from runs where id = (select id from mcpt where k = 'p')), 'walk',
  'the activity type is stored on the column');
update user_settings set prefs = '{}' where user_id = '3e000000-0000-4000-8000-0000000000a1';

-- ── 2. Validation ──
set local role mcp_connector;
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2031-01-01T00:00:00Z","distance_m":5000,"duration_s":1500}') $$,
  'MCPV1', 'started_at is in the future; only a run already done can be logged.', 'a start in the future is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":0}') $$,
  'MCPV1', 'duration_s must be a whole number of seconds over 0.', 'a zero duration is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500.5}') $$,
  'MCPV1', 'duration_s must be a whole number of seconds over 0.', 'a fractional duration is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":1000000,"duration_s":864000}') $$,
  'MCPV1', 'duration_s must be under 240 hours (864000 s); no single activity is that long.',
  'a duration of exactly 864000 s, the repair placeholder, is refused');
select lives_ok($$ select mcp_log_manual_run('{"started_at":"2025-03-01T07:00:00Z","distance_m":300000,"duration_s":863999}') $$,
  'a duration of 863999 s is logged');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":724}') $$,
  'MCPV1', 'That is faster than 145 s a km, quicker than any world record for a run of that distance; the distance or the time is wrong, or in the wrong unit. Send distance_m in metres and duration_s in seconds.',
  'a 5 km run faster than any person has run one is refused');
select lives_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":725}') $$,
  'a 5 km run at exactly the bound is logged');
select throws_ok($$ select mcp_log_manual_run('{"activity_type":"walk","started_at":"2026-01-01T12:00:00Z","distance_m":5000,"duration_s":999}') $$,
  'MCPV1', 'That is faster than 200 s a km, quicker than any world record for a walk of that distance; the distance or the time is wrong, or in the wrong unit. Send distance_m in metres and duration_s in seconds.',
  'a walk is held to a walking pace');
select throws_ok(
  format($$ select mcp_log_manual_run(jsonb_build_object('started_at', %L::text, 'distance_m', 5000, 'duration_s', 1500)) $$,
    to_char((now() - interval '10 minutes') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
  'MCPV1', 'That run would end in the future; check started_at (when it started, not when it ended) and duration_s.',
  'a run that would still be going is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"1999-12-31T23:59:59Z","distance_m":5000,"duration_s":1500}') $$,
  'MCPV1', 'started_at is before the year 2000; check the year.', 'a run from before 2000 is refused');
select throws_ok($$ select mcp_log_manual_run('{"activity_type":"cycle","started_at":"2026-01-01T07:00:00Z","distance_m":10000,"duration_s":359}') $$,
  'MCPV1', 'That is faster than 36 s a km, quicker than any world record for a cycle of that distance; the distance or the time is wrong, or in the wrong unit. Send distance_m in metres and duration_s in seconds.',
  'a ride faster than 36 s/km (100 km/h) is refused as a unit slip');
select lives_ok($$ select mcp_log_manual_run('{"activity_type":"cycle","started_at":"2026-01-01T17:00:00Z","distance_m":10000,"duration_s":360}') $$,
  'a ride at exactly 36 s/km is logged');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500,"request_id":"x"}') $$,
  'MCPV1', 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID.', 'a malformed request_id is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":0,"duration_s":1500}') $$,
  'MCPV1', 'distance_m must be more than 0.', 'a zero distance is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":2000001,"duration_s":86400}') $$,
  'MCPV1', 'distance_m is over 2000 km; check it is in metres.', 'a distance over 2000 km is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5,"duration_s":1500}') $$,
  'MCPV1', 'That is slower than 1 km an hour; check the distance and the time. If it is right, add it in the Threkir app.',
  'a pace slower than 1 km/h is refused');
select throws_ok($$ select mcp_log_manual_run('{"activity_type":"swim","started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500}') $$,
  'MCPV1', 'activity_type must be one of run, walk, hike, cycle or stroller.', 'an activity type outside the CHECK set is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500,"avg_bpm":150}') $$,
  'MCPV1', 'A manual run has no field "avg_bpm".', 'a field the app does not set, such as heart rate, is refused');
select throws_ok($$ select mcp_log_manual_run('{"distance_m":5000,"duration_s":1500}') $$,
  'MCPV1', 'started_at is required, as a date and time with its offset.', 'a run with no start is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"yesterday-ish","distance_m":5000,"duration_s":1500}') $$,
  'MCPV1', 'started_at is not a date and time.', 'an unreadable start is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-12-18T07:30:00","distance_m":5000,"duration_s":1500}') $$,
  'MCPV1', 'started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.',
  'a start without an offset is refused, not read in the server''s zone');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-12-18","distance_m":5000,"duration_s":1500}') $$,
  'MCPV1', 'started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.',
  'a bare date is refused');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500,"elevation_gain_m":-5}') $$,
  'MCPV1', 'elevation_gain_m must be between 0 and 20000 metres.', 'a negative climb is refused');
reset role;
select is((select count(*)::int from runs where user_id = '3e000000-0000-4000-8000-0000000000a1'), 5,
  'no refused run was stored');

-- ── 2b. Idempotent by request_id ──
set local role mcp_connector;
insert into mcpt (k, id, repeated)
select 'r1', id, repeated from mcp_log_manual_run(
  '{"started_at":"2026-01-02T07:00:00Z","distance_m":6000,"duration_s":1800,"request_id":"0b6f2f5e-req-0001"}');
insert into mcpt (k, id, repeated)
select 'r2', id, repeated from mcp_log_manual_run(
  '{"started_at":"2026-01-02T07:00:00Z","distance_m":6000,"duration_s":1800,"request_id":"0b6f2f5e-req-0001"}');
reset role;
select is((select id from mcpt where k = 'r2'), (select id from mcpt where k = 'r1'),
  'a call repeating a request_id returns the run the first call logged');
select ok((select not repeated from mcpt where k = 'r1') and (select repeated from mcpt where k = 'r2'),
  'the first call reports a new run, the repeat reports repeated');
select is((select external_id from runs where id = (select id from mcpt where k = 'r1')), 'mcp:0b6f2f5e-req-0001',
  'the run carries mcp: and its request_id as its external_id, under the runs'' unique (user_id, external_id)');
select is((select count(*)::int from runs where user_id = '3e000000-0000-4000-8000-0000000000a1'), 6,
  'the repeat wrote no second run');
set local role mcp_connector;
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-02T07:00:00Z","distance_m":6500,"duration_s":1800,"request_id":"0b6f2f5e-req-0001"}') $$,
  'MCPV1', 'That request_id already belongs to a run with different details, so nothing was saved. Send a new request_id for a different run; to change a run already logged, use the Threkir app.',
  'the same request_id with another distance is refused, not answered as logged');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-02T07:00:00Z","distance_m":6000,"duration_s":1800,"elevation_gain_m":10,"request_id":"0b6f2f5e-req-0001"}') $$,
  'MCPV1', null, 'and with a climb the first did not have');

-- ── 2c. Already in the history ──
select throws_ok(
  format($$ select mcp_log_manual_run('{"started_at":"2026-01-02T07:05:00Z","distance_m":6100,"duration_s":1800,"request_id":"0b6f2f5e-req-0002"}') $$),
  'MCPV1',
  format('A run is already in the history at that time (run_id %s), so this looks like the same one. If it really is a second activity, the runner can add it in the Threkir app.',
    (select id from mcpt where k = 'r1')),
  'the same run under a new request_id and a slightly different start is refused, and named');
reset role;
-- B's rows refresh B's records, which A's claims may not.
set local "request.jwt.claims" = '';
insert into runs (id, user_id, started_at, duration_s, distance_m, source) values
  ('3e000000-0000-4000-8000-0000000000e1', '3e000000-0000-4000-8000-0000000000a1', '2026-01-05T07:04:10Z', 2712, 8040, 'garmin'),
  ('3e000000-0000-4000-8000-0000000000e2', '3e000000-0000-4000-8000-0000000000a1', '2026-01-06T07:12:00Z', 600, 2000, 'app'),
  ('3e000000-0000-4000-8000-0000000000e3', '3e000000-0000-4000-8000-0000000000b2', '2026-01-07T07:00:00Z', 1800, 5000, 'app');
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"c1"}';
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-05T07:00:00Z","distance_m":8000,"duration_s":2700}') $$,
  'MCPV1', 'An activity is already in the history at that time, from a source Claude cannot see (Apple Health, Health Connect, Strava or Garmin). The runner can look at it in the Threkir app, and add this one there if it really is a second activity.',
  'a run from a hidden source is refused without its id, time or distance');
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-06T07:00:00Z","distance_m":2000,"duration_s":600}') $$,
  'MCPV1', null, 'a short run whose rounded start leaves no overlap is still the same run');
select lives_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-05T18:00:00Z","distance_m":8000,"duration_s":2700}') $$,
  'an evening run the same day is logged');
select lives_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-05T07:45:00Z","distance_m":2000,"duration_s":720}') $$,
  'a cool-down that starts a few minutes before the run''s recorded end is logged');
select lives_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-07T07:00:00Z","distance_m":5000,"duration_s":1800}') $$,
  'another runner''s run at the same time is no clash');
reset role;

-- ── 2d. The pace bound ──
set local "request.jwt.claims" = '';
insert into runs (user_id, started_at, duration_s, distance_m, source, metadata) values
  ('3e000000-0000-4000-8000-0000000000b2', '2026-02-01T07:00:00Z', 600, 5000, 'app', '{"manual_entry":true}'),
  ('3e000000-0000-4000-8000-0000000000b2', '2026-02-02T07:00:00Z', 1700, 5000, 'app', '{"manual_entry":true}');
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"c1"}';
select is((select best_time_s from personal_records
            where user_id = '3e000000-0000-4000-8000-0000000000b2' and distance = '5k'), 1700,
  'a hand-logged 10-minute 5 km is no record; the runner''s possible time is, typed or not');
-- The cases run_duration.test.ts and run_duration_test.dart pin.
select results_eq(
  $$ select private.fastest_plausible_s_per_km(a, d)
       from (values (1, 'run', 399), (2, 'run', 400), (3, 'run', 5000), (4, 'stroller', 10000), (5, 'run', 21097.5),
                    (6, 'run', 42195), (7, 'run', 100000), (8, 'run', 386243), (9, 'walk', 5000), (10, 'hike', 50000),
                    (11, 'cycle', 10000), (12, 'cycle', 100000)) t(n, a, d)
      order by n $$,
  $$ values (90::numeric), (103), (145), (150), (155), (163), (210), (260), (200), (240), (36), (60) $$,
  'the pace bounds are the forms''');
select ok(private.run_pace_is_impossible('run', 5000, 724) and not private.run_pace_is_impossible('run', 5000, 725)
          and not private.run_pace_is_impossible('run', 0, 600) and not private.run_pace_is_impossible('run', 5000, 0),
  'the bound itself is possible, and with no distance or time there is no pace to judge');
select is((select count(*)::int from runs where user_id = '3e000000-0000-4000-8000-0000000000a1'
              and source = 'app' and metadata ->> 'manual_entry' = 'true'), 9,
  'only the runs that passed every rule were stored');

-- ── 3. The daily cap ──
select is((select sum(count)::int from rate_limits
            where user_id = '3e000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_manual_run_create_day'), 9,
  'each logged run spends one slot of the day, and a refused one or a repeat spends none');
update rate_limits set count = 30
 where user_id = '3e000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_manual_run_create_day';
set local role mcp_connector;
select throws_like(
  $$ select mcp_log_manual_run('{"started_at":"2026-03-01T07:00:00Z","distance_m":5000,"duration_s":1500}') $$,
  'Claude can log at most 30 runs a day; try again in %',
  'the 31st run of the day is refused');
reset role;
select is((select sum(count)::int from rate_limits
            where user_id = '3e000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_manual_run_create_day'), 30,
  'the refused run spent nothing');

-- ── 4. Move a planned workout ──
set local role mcp_connector;
select is((select swapped_workout_id from mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-06')),
  '3e000000-0000-4000-8000-000000000024'::uuid, 'moving onto a rest day trades days with it, and names the rest day');
reset role;
select is((select scheduled_date from plan_workouts where id = '3e000000-0000-4000-8000-000000000022'), '2031-03-06'::date,
  'the workout is on its new day');
select is((select scheduled_date from plan_workouts where id = '3e000000-0000-4000-8000-000000000024'), '2031-03-04'::date,
  'the rest day took the old day');
set local role mcp_connector;
select is((select row(from_date, to_date, swapped_workout_id)::text
             from mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-06')),
  row('2031-03-06'::date, '2031-03-06'::date, null::uuid)::text, 'a move to the day it is already on changes nothing');

-- ── 5. Refusals ──
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000051', '2031-03-05') $$,
  'MCPN1', 'No planned workout of yours has that id.', 'another runner''s workout is refused as not found');
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000041', '2031-03-05') $$,
  'MCPN1', 'No planned workout of yours has that id.', 'a template''s workout is refused as not found');
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000023', '2031-03-03') $$,
  'MCPV1', 'That workout is done, so it keeps its day.', 'a completed workout keeps its day');
select is((select swapped_workout_id from mcp_move_planned_workout('3e000000-0000-4000-8000-000000000025', '2031-03-03')),
  '3e000000-0000-4000-8000-000000000021'::uuid, 'a skipped workout moves, as the app''s picker allows, trading days with the rest day');
reset role;
select ok((select scheduled_date = '2031-03-03' and skipped_at is not null
             from plan_workouts where id = '3e000000-0000-4000-8000-000000000025'),
  'the skipped workout is on its new day and still skipped');
set local role mcp_connector;
select is((select swapped_workout_id from mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-03')),
  '3e000000-0000-4000-8000-000000000025'::uuid, 'a day held by a skipped workout is offered, as in the app, and the two trade days');
reset role;
select ok((select scheduled_date = '2031-03-06' and skipped_at is not null
             from plan_workouts where id = '3e000000-0000-4000-8000-000000000025')
          and (select scheduled_date = '2031-03-03' and skipped_at is null
                 from plan_workouts where id = '3e000000-0000-4000-8000-000000000022'),
  'the skip stays with the skipped workout on its traded day');
set local role mcp_connector;
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-05') $$,
  'MCPV1', 'The workout on 2031-03-05 is done, so it keeps its day.', 'a day held by a completed workout is refused');
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-08') $$,
  'MCPV1', 'A race is on 2031-03-08, so it keeps its day.', 'a day held by a race is refused');
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-10') $$,
  'MCPV1', 'A workout moves only within its own plan week, 2031-03-03 to 2031-03-09.', 'a day outside the plan week is refused');
select throws_like(
  format($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000031', %L) $$, current_date - 1),
  '% is already past; a workout can move only to today or later.', 'a day already past is refused');
select lives_ok(
  format($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000031', %L) $$, current_date),
  'a move to today is allowed');
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', null) $$,
  'MCPV1', 'A new date is required.', 'a missing date is refused');
reset role;
select is((select scheduled_date from plan_workouts where id = '3e000000-0000-4000-8000-000000000026'), '2031-03-08'::date,
  'the race kept its day');

-- ── 6. Flag off, then session gone ──
update private.feature_flags set enabled = false where name = 'mcp_training_write';
set local role mcp_connector;
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500}') $$,
  'MCPF1', 'Changing your training from Claude is not switched on.', 'logging is refused with the flag off');
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-04') $$,
  'MCPF1', 'Changing your training from Claude is not switched on.', 'moving is refused with the flag off');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_training_write';
delete from auth.sessions where id = '3e000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok($$ select mcp_log_manual_run('{"started_at":"2026-01-01T07:00:00Z","distance_m":5000,"duration_s":1500}') $$,
  'MCPF1', 'Access to Threkir was revoked or has expired; reconnect the connector.', 'logging is refused once the session is gone');
select throws_ok($$ select mcp_move_planned_workout('3e000000-0000-4000-8000-000000000022', '2031-03-04') $$,
  'MCPF1', 'Access to Threkir was revoked or has expired; reconnect the connector.', 'moving is refused once the session is gone');

-- ── 7. Not for first-party sessions ──
reset role;
select ok(not has_function_privilege('authenticated', 'public.mcp_log_manual_run(jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_move_planned_workout(uuid, date)', 'execute')
          and not has_function_privilege('anon', 'public.mcp_log_manual_run(jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.mcp_move_planned_workout(uuid, date)', 'execute'),
  'authenticated and anon cannot call the connector training writes');
select ok(has_function_privilege('mcp_connector', 'public.mcp_log_manual_run(jsonb)', 'execute')
          and has_function_privilege('mcp_connector', 'public.mcp_move_planned_workout(uuid, date)', 'execute'),
  'mcp_connector can call both');

select * from finish();
rollback;
