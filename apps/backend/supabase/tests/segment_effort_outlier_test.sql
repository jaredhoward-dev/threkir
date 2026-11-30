-- The automatic outlier check on park course times (issue #1455, decisions
-- § 2641, migration 20280111120000).
--
-- Rule a, sudden improvement, on loop S1: runner R (an established account)
-- runs 1000 s, then 701 s (29.9 % faster: no report), then 490 s (30.1 %
-- faster than the 701 s best: a report). An excluded 300 s and a 300 s ride
-- file nothing. A re-score that makes the 701 s time faster files one on it.
--
-- Rule b, a top time from a new account, on loop S2, where twenty
-- established runners B01-B20 hold 600-790 s: N (an account made today)
-- runs 590 s, first place: a report. M (a year-old account with two earlier
-- runs) runs 589 s, first place: a report. O (a year-old account with ten
-- earlier runs) runs 580 s, first place: nothing. N2 (made today) runs
-- 700 s, mid-board: nothing. On loop S3 only nineteen runners hold a time,
-- so N's fastest time there files nothing.
--
-- No auto-exclusion: every reported time stays ok, counts on the boards and
-- has no state-log row. The report names no reporter, a second check files
-- no second report, and no client can file the reason itself.

begin;

select plan(24);

-- ── Fixture ──

-- Established accounts, a year old.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('00000000-0000-0000-0000-0000b0a100' || lpad(i::text, 2, '0'))::uuid,
       'authenticated', 'authenticated', format('outlier-b%s@seo.local', i), '',
       now() - interval '365 days', now()
  from generate_series(1, 20) i;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000b0a1a001', 'authenticated', 'authenticated', 'outlier-r@seo.local', '', now() - interval '365 days', now()),
  ('00000000-0000-0000-0000-0000b0a1a002', 'authenticated', 'authenticated', 'outlier-n@seo.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000b0a1a003', 'authenticated', 'authenticated', 'outlier-m@seo.local', '', now() - interval '365 days', now()),
  ('00000000-0000-0000-0000-0000b0a1a004', 'authenticated', 'authenticated', 'outlier-o@seo.local', '', now() - interval '365 days', now()),
  ('00000000-0000-0000-0000-0000b0a1a005', 'authenticated', 'authenticated', 'outlier-n2@seo.local', '', now(), now());

insert into user_profiles (id, display_name)
select u.id, 'Outlier ' || u.email
  from auth.users u
 where u.email like 'outlier-%@seo.local';

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('b0a1b0a1-0000-0000-0000-0000000000e1', 'Outlier Loop One',
        '[{"lat":37.6,"lng":-77.6},{"lat":37.604,"lng":-77.6}]', 450, true),
       ('b0a1b0a1-0000-0000-0000-0000000000e2', 'Outlier Loop Two',
        '[{"lat":37.7,"lng":-77.6},{"lat":37.704,"lng":-77.6}]', 450, true),
       ('b0a1b0a1-0000-0000-0000-0000000000e3', 'Outlier Loop Three',
        '[{"lat":37.8,"lng":-77.6},{"lat":37.804,"lng":-77.6}]', 450, true);

-- R's runs on S1: three on foot, one excluded later, one ride.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values
  ('b0a2b0a2-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-01T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-02T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-03T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000a004', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-04T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000a005', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-05T14:00:00Z', 5000, 900, 'app', 'cycle', true, '{"activity_type":"cycle"}');

-- One run each for B01-B20, N, M, O and N2 on 2026-10-20; M has two earlier
-- runs and O ten.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
select ('b0a2b0a2-0000-0000-0000-0000000b00' || lpad(i::text, 2, '0'))::uuid,
       ('00000000-0000-0000-0000-0000b0a100' || lpad(i::text, 2, '0'))::uuid,
       '2026-10-20T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'::jsonb
  from generate_series(1, 20) i;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values
  ('b0a2b0a2-0000-0000-0000-00000000c002', '00000000-0000-0000-0000-0000b0a1a002', '2026-10-20T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000c003', '00000000-0000-0000-0000-0000b0a1a003', '2026-10-20T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000c004', '00000000-0000-0000-0000-0000b0a1a004', '2026-10-20T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000c005', '00000000-0000-0000-0000-0000b0a1a005', '2026-10-20T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}');

insert into runs (user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
select '00000000-0000-0000-0000-0000b0a1a003'::uuid, '2026-09-01T14:00:00Z'::timestamptz + make_interval(days => i),
       3000, 1200, 'app', 'run', true, '{"activity_type":"run"}'::jsonb
  from generate_series(1, 2) i;

insert into runs (user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
select '00000000-0000-0000-0000-0000b0a1a004'::uuid, '2026-09-01T14:00:00Z'::timestamptz + make_interval(days => i),
       3000, 1200, 'app', 'run', true, '{"activity_type":"run"}'::jsonb
  from generate_series(1, 10) i;

-- ── The thresholds are named constants ──

-- 1.
select is(
  array[
    private.segment_effort_outlier_improvement_fraction(),
    private.segment_effort_outlier_top_fraction(),
    private.segment_effort_outlier_min_runners()::numeric,
    private.segment_effort_outlier_new_account_days()::numeric,
    private.segment_effort_outlier_few_prior_runs()::numeric
  ],
  array[0.30, 0.01, 20, 30, 5]::numeric[],
  'the outlier thresholds: 30 % improvement, top 1 %, 20 runners, 30 days, 5 runs'
);

-- ── Rule a: sudden improvement ──

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000a1', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000b0a1a001', 1000, '2026-10-01T14:05:00Z');

-- 2.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a1'),
  0,
  'a first time on a course, with no earlier best and a near-empty board, files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000a2', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000b0a1a001', 701, '2026-10-02T14:05:00Z');

-- 3.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a2'),
  0,
  'rule a: 29.9 % faster than the runner''s earlier best files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000a3', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000b0a1a001', 490, '2026-10-03T14:05:00Z');

-- 4.
select results_eq(
  $$ select target_kind, reason, status, reporter_id is null, signed_out from reports
      where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a3' $$,
  $$ values ('segment_effort'::text, 'outlier'::text, 'pending'::text, true, false) $$,
  'rule a: 30.1 % faster than the earlier best (701 s) files one pending outlier report with no reporter'
);

-- 5.
select is(
  (select notes from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a3'),
  'Automatic check. Sudden improvement: 30% faster than this runner''s earlier best on this course (701.0 s before, 490.0 s now).',
  'rule a: the note names the rule and both times'
);

-- 6. No auto-exclusion.
select is(
  (select state from global_segment_efforts where id = 'b0a3b0a3-0000-0000-0000-0000000000a3'),
  'ok',
  'no auto-exclusion: the reported time stays ok'
);

-- 7.
select ok(
  (select private.effort_counts_on_boards(e.run_id, e.state) from global_segment_efforts e
    where e.id = 'b0a3b0a3-0000-0000-0000-0000000000a3'),
  'no auto-exclusion: the reported time still counts on the boards'
);

-- 8.
select is(
  (select count(*)::int from private.segment_effort_state_log
    where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000a3'),
  0,
  'no auto-exclusion: no state decision is logged for the reported time'
);

-- 9. One pending report per time.
select is(
  private.check_segment_effort_outlier('b0a3b0a3-0000-0000-0000-0000000000a3'),
  null::uuid,
  'a second check of the same time files no second report while one is pending'
);

-- 10.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a3'),
  1,
  'the time still has exactly one outlier report'
);

-- 11. Off-board times are not checked.
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
values ('b0a3b0a3-0000-0000-0000-0000000000a4', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a004', '00000000-0000-0000-0000-0000b0a1a001', 300, '2026-10-04T14:05:00Z',
        'excluded', 'This time is off the board.');
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a4'),
  0,
  'an excluded time files nothing'
);

-- 12.
select is(
  private.segment_effort_outlier_reasons('b0a3b0a3-0000-0000-0000-0000000000a4'),
  '{}'::text[],
  'the rules read nothing into an excluded time'
);

-- 13.
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000a5', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a005', '00000000-0000-0000-0000-0000b0a1a001', 300, '2026-10-05T14:05:00Z');
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a5'),
  0,
  'a ride, which counts on no board, files nothing'
);

-- 14. A re-score that makes a time faster checks it again.
update global_segment_efforts set time_seconds = 650
 where id = 'b0a3b0a3-0000-0000-0000-0000000000a2';
select is(
  (select reason from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a2'),
  'outlier',
  'rule a: a re-score that makes a time 35 % faster than the earlier best files a report'
);

-- ── Rule b: a top time from a new account ──

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select 'b0a1b0a1-0000-0000-0000-0000000000e2',
       ('b0a2b0a2-0000-0000-0000-0000000b00' || lpad(i::text, 2, '0'))::uuid,
       ('00000000-0000-0000-0000-0000b0a100' || lpad(i::text, 2, '0'))::uuid,
       590 + 10 * i, '2026-10-20T14:05:00Z'
  from generate_series(1, 20) i;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select 'b0a1b0a1-0000-0000-0000-0000000000e3',
       ('b0a2b0a2-0000-0000-0000-0000000b00' || lpad(i::text, 2, '0'))::uuid,
       ('00000000-0000-0000-0000-0000b0a100' || lpad(i::text, 2, '0'))::uuid,
       590 + 10 * i, '2026-10-20T14:05:00Z'
  from generate_series(1, 19) i;

-- 15.
select is(
  (select count(*)::int from reports r
     join global_segment_efforts e on e.id = r.target_id
    where e.global_segment_id in ('b0a1b0a1-0000-0000-0000-0000000000e2', 'b0a1b0a1-0000-0000-0000-0000000000e3')),
  0,
  'established runners filling a board file nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b1', 'b0a1b0a1-0000-0000-0000-0000000000e2',
        'b0a2b0a2-0000-0000-0000-00000000c002', '00000000-0000-0000-0000-0000b0a1a002', 590, '2026-10-20T14:05:00Z');

-- 16.
select is(
  (select notes from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b1' and reason = 'outlier'),
  'Automatic check. Top time from a new account: place 1 of 21 runners on this course, from an account 0 days old with 0 earlier runs.',
  'rule b: first place among 21 from an account made today files a report naming the place and the account'
);

-- 17.
select is(
  (select state from global_segment_efforts where id = 'b0a3b0a3-0000-0000-0000-0000000000b1'),
  'ok',
  'no auto-exclusion: the new account''s top time stays ok and on the board'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b2', 'b0a1b0a1-0000-0000-0000-0000000000e2',
        'b0a2b0a2-0000-0000-0000-00000000c003', '00000000-0000-0000-0000-0000b0a1a003', 589, '2026-10-20T14:05:00Z');

-- 18.
select is(
  (select notes from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b2' and reason = 'outlier'),
  'Automatic check. Top time from a new account: place 1 of 22 runners on this course, from an account 365 days old with 2 earlier runs.',
  'rule b: a top time from an old account with fewer than 5 earlier runs files a report'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b3', 'b0a1b0a1-0000-0000-0000-0000000000e2',
        'b0a2b0a2-0000-0000-0000-00000000c004', '00000000-0000-0000-0000-0000b0a1a004', 580, '2026-10-20T14:05:00Z');

-- 19.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b3'),
  0,
  'rule b: a top time from an established account (a year old, 10 earlier runs) files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b4', 'b0a1b0a1-0000-0000-0000-0000000000e2',
        'b0a2b0a2-0000-0000-0000-00000000c005', '00000000-0000-0000-0000-0000b0a1a005', 700, '2026-10-20T14:05:00Z');

-- 20.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b4'),
  0,
  'rule b: a mid-board time from a new account files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b5', 'b0a1b0a1-0000-0000-0000-0000000000e3',
        'b0a2b0a2-0000-0000-0000-00000000c002', '00000000-0000-0000-0000-0000b0a1a002', 500, '2026-10-20T14:05:00Z');

-- 21.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b5'),
  0,
  'rule b: a new account''s fastest time on a course only 19 others have run files nothing'
);

-- ── Only the system files the reason ──

-- 22.
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values ('00000000-0000-0000-0000-0000b0a1a004', 'segment_effort',
             'b0a3b0a3-0000-0000-0000-0000000000b1', 'outlier') $$,
  '23514', null,
  'reports_outlier_check: an outlier report naming a reporter is refused'
);

-- 23.
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values (null, 'run', 'b0a2b0a2-0000-0000-0000-00000000c002', 'outlier') $$,
  '23514', null,
  'reports_segment_effort_check: outlier is a segment_effort reason only'
);

-- 24. Only the server reaches the check.
select ok(
  not has_function_privilege('authenticated', 'private.check_segment_effort_outlier(uuid)', 'execute')
  and not has_function_privilege('anon', 'private.check_segment_effort_outlier(uuid)', 'execute'),
  'no client role can run the outlier check'
);

select * from finish();
rollback;
