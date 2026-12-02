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
--
-- Since 20280112100000 (decisions § 2647) the triggers only queue the time
-- and the pg_cron sweep private.drain_segment_effort_outlier_queue runs the
-- check, so the fixture drains the queue after each write, as the sweep
-- would between them. The rewritten rules give the same sentences as
-- 20280111120000's on every time in the fixture (25, against that body kept
-- here as pg_temp.outlier_reasons_reference). Neither a queue that refuses
-- the write nor a check that fails can lose the time (27-32). Since
-- 20280112100100 a re-score during a sweep is never lost (34-35), and a
-- failing check is retried, behind fresh rows, and dropped after five tries
-- (36-38). Since 20280113100000 (decisions § 2654) a cancelled check ends
-- the run, leaving later efforts queued untouched (39), and a sweep whose
-- time budget is spent takes no effort (40). A null budget falls back to the
-- 20 s default rather than running unbounded (41), and the sweep carries its
-- lock_timeout of 5 s (42). The cron command's 50 s statement timeout binds
-- only while pg_cron runs jobs over libpq, its default and Supabase's
-- (decisions § 2658), so the database the suite runs on must not have
-- cron.use_background_workers on (43).

begin;

select plan(43);

-- ── Fixture ──

-- The sweep takes the whole queue, fewest attempts then oldest first, so a
-- time any other data queued would be taken before this suite's and counted
-- in what each sweep returns. Drain it first, as the minute's pg_cron run
-- would, so every later sweep reads only the rows this suite queues; a queue
-- that will not empty fails the fixture rather than the assertions.
do $$
begin
  for i in 1..1000 loop
    exit when not exists (select 1 from private.segment_effort_outlier_queue);
    perform private.drain_segment_effort_outlier_queue();
  end loop;
  if exists (select 1 from private.segment_effort_outlier_queue) then
    raise exception 'the outlier queue holds rows the sweep will not take';
  end if;
end;
$$;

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
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- 2.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a1'),
  0,
  'a first time on a course, with no earlier best and a near-empty board, files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000a2', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000b0a1a001', 701, '2026-10-02T14:05:00Z');
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- 3.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a2'),
  0,
  'rule a: 29.9 % faster than the runner''s earlier best files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000a3', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000b0a1a001', 490, '2026-10-03T14:05:00Z');
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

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
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;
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
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000a5'),
  0,
  'a ride, which counts on no board, files nothing'
);

-- 14. A re-score that makes a time faster checks it again.
update global_segment_efforts set time_seconds = 650
 where id = 'b0a3b0a3-0000-0000-0000-0000000000a2';
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;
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
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select 'b0a1b0a1-0000-0000-0000-0000000000e3',
       ('b0a2b0a2-0000-0000-0000-0000000b00' || lpad(i::text, 2, '0'))::uuid,
       ('00000000-0000-0000-0000-0000b0a100' || lpad(i::text, 2, '0'))::uuid,
       590 + 10 * i, '2026-10-20T14:05:00Z'
  from generate_series(1, 19) i;
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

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
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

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
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- 18.
select is(
  (select notes from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b2' and reason = 'outlier'),
  'Automatic check. Top time from a new account: place 1 of 22 runners on this course, from an account 365 days old with 2 earlier runs.',
  'rule b: a top time from an old account with fewer than 5 earlier runs files a report'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b3', 'b0a1b0a1-0000-0000-0000-0000000000e2',
        'b0a2b0a2-0000-0000-0000-00000000c004', '00000000-0000-0000-0000-0000b0a1a004', 580, '2026-10-20T14:05:00Z');
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- 19.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b3'),
  0,
  'rule b: a top time from an established account (a year old, 10 earlier runs) files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b4', 'b0a1b0a1-0000-0000-0000-0000000000e2',
        'b0a2b0a2-0000-0000-0000-00000000c005', '00000000-0000-0000-0000-0000b0a1a005', 700, '2026-10-20T14:05:00Z');
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- 20.
select is(
  (select count(*)::int from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000b4'),
  0,
  'rule b: a mid-board time from a new account files nothing'
);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000b5', 'b0a1b0a1-0000-0000-0000-0000000000e3',
        'b0a2b0a2-0000-0000-0000-00000000c002', '00000000-0000-0000-0000-0000b0a1a002', 500, '2026-10-20T14:05:00Z');
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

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

-- ── The rewritten rules read the same as the first ones (§ 2647) ──

-- 20280111120000's body (its logic unchanged, comments dropped), as the reference.
create function pg_temp.outlier_reasons_reference(p_effort_id uuid)
returns text[]
language plpgsql
stable
set search_path = public, private, pg_temp
as $fn$
declare
  v_effort      global_segment_efforts%rowtype;
  v_reasons     text[] := '{}';
  v_prior_best  numeric;
  v_others      bigint;
  v_faster      bigint;
  v_top_places  bigint;
  v_account_at  timestamptz;
  v_run_start   timestamptz;
  v_prior_runs  bigint;
  v_age_days    integer;
begin
  select * into v_effort from global_segment_efforts where id = p_effort_id;
  if not found or not private.effort_counts_on_boards(v_effort.run_id, v_effort.state) then
    return v_reasons;
  end if;
  select min(e.time_seconds) into v_prior_best
    from global_segment_efforts e
   where e.global_segment_id = v_effort.global_segment_id
     and e.user_id = v_effort.user_id
     and e.id <> v_effort.id
     and e.started_at < v_effort.started_at
     and private.effort_counts_on_boards(e.run_id, e.state);
  if v_prior_best is not null
     and v_effort.time_seconds
         <= v_prior_best * (1 - private.segment_effort_outlier_improvement_fraction()) then
    v_reasons := v_reasons || format(
      'Sudden improvement: %s%% faster than this runner''s earlier best on this course (%s s before, %s s now).',
      round((1 - v_effort.time_seconds / v_prior_best) * 100),
      round(v_prior_best, 1),
      round(v_effort.time_seconds, 1));
  end if;
  select count(*), count(*) filter (where b.best < v_effort.time_seconds)
    into v_others, v_faster
    from (
      select e.user_id, min(e.time_seconds) as best
        from global_segment_efforts e
       where e.global_segment_id = v_effort.global_segment_id
         and e.user_id <> v_effort.user_id
         and private.effort_counts_on_boards(e.run_id, e.state)
       group by e.user_id
    ) b;
  v_top_places := ceil((v_others + 1) * private.segment_effort_outlier_top_fraction());
  if v_others >= private.segment_effort_outlier_min_runners()
     and v_faster + 1 <= v_top_places then
    select u.created_at into v_account_at from auth.users u where u.id = v_effort.user_id;
    select r.started_at into v_run_start from runs r where r.id = v_effort.run_id;
    select count(*) into v_prior_runs
      from runs r
     where r.user_id = v_effort.user_id
       and r.id <> v_effort.run_id
       and r.started_at < v_run_start;
    v_age_days := floor(extract(epoch from (now() - v_account_at)) / 86400);
    if v_age_days < private.segment_effort_outlier_new_account_days()
       or v_prior_runs < private.segment_effort_outlier_few_prior_runs() then
      v_reasons := v_reasons || format(
        'Top time from a new account: place %s of %s runners on this course, from an account %s days old with %s earlier runs.',
        v_faster + 1, v_others + 1, v_age_days, v_prior_runs);
    end if;
  end if;
  return v_reasons;
end;
$fn$;

-- 25.
select results_eq(
  $$ select e.id, private.segment_effort_outlier_reasons(e.id)
       from global_segment_efforts e
      where e.global_segment_id in ('b0a1b0a1-0000-0000-0000-0000000000e1',
                                    'b0a1b0a1-0000-0000-0000-0000000000e2',
                                    'b0a1b0a1-0000-0000-0000-0000000000e3')
      order by e.id $$,
  $$ select e.id, pg_temp.outlier_reasons_reference(e.id)
       from global_segment_efforts e
      where e.global_segment_id in ('b0a1b0a1-0000-0000-0000-0000000000e1',
                                    'b0a1b0a1-0000-0000-0000-0000000000e2',
                                    'b0a1b0a1-0000-0000-0000-0000000000e3')
      order by e.id $$,
  'the rewritten rules give the first rules'' sentences on every time in the fixture (both rules firing and not)'
);

-- ── The check is off the write path ──

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values
  ('b0a2b0a2-0000-0000-0000-00000000a006', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-06T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000a007', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-07T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}');

-- R's 300 s after a 490 s best: rule a would fire.
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000c1', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a006', '00000000-0000-0000-0000-0000b0a1a001', 300, '2026-10-06T14:05:00Z');

-- 26.
select ok(
  not exists (select 1 from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000c1')
  and exists (select 1 from private.segment_effort_outlier_queue
               where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000c1'),
  'the write only queues the time: no report is filed inside the scorer''s write'
);

-- 27.
select is(
  private.drain_segment_effort_outlier_queue(),
  1,
  'the sweep takes the one queued time'
);

-- 28.
select ok(
  exists (select 1 from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000c1' and reason = 'outlier')
  and not exists (select 1 from private.segment_effort_outlier_queue),
  'the sweep files the outlier report and empties the queue'
);

-- ── A failure never loses the time ──

-- The queue refuses every row for the span of this test.
alter table private.segment_effort_outlier_queue
  add constraint outlier_queue_refuses check (false) not valid;

-- 29.
select lives_ok(
  $$ insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
     values ('b0a3b0a3-0000-0000-0000-0000000000c2', 'b0a1b0a1-0000-0000-0000-0000000000e1',
             'b0a2b0a2-0000-0000-0000-00000000a007', '00000000-0000-0000-0000-0000b0a1a001', 290,
             '2026-10-07T14:05:00Z') $$,
  'a queue that refuses the row does not fail the scorer''s write'
);

alter table private.segment_effort_outlier_queue drop constraint outlier_queue_refuses;

-- 30.
select ok(
  (select private.effort_counts_on_boards(e.run_id, e.state) from global_segment_efforts e
    where e.id = 'b0a3b0a3-0000-0000-0000-0000000000c2'),
  'the time the queue refused is kept, ok and on the board'
);

-- The check itself fails: reports refuses an outlier row.
alter table reports
  add constraint reports_refuse_outlier_for_test check (reason <> 'outlier') not valid;

-- A re-score to 200 s (a third faster than the 300 s best: rule a fires)
-- queues it again.
update global_segment_efforts set time_seconds = 200
 where id = 'b0a3b0a3-0000-0000-0000-0000000000c2';

-- 31.
select lives_ok(
  $$ select private.drain_segment_effort_outlier_queue() $$,
  'a check that fails does not fail the sweep'
);

alter table reports drop constraint reports_refuse_outlier_for_test;

-- 32.
select ok(
  (select e.time_seconds = 200 and private.effort_counts_on_boards(e.run_id, e.state)
     from global_segment_efforts e where e.id = 'b0a3b0a3-0000-0000-0000-0000000000c2')
  and not exists (select 1 from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000c2')
  and (select array_agg(attempts) from private.segment_effort_outlier_queue
        where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000c2') = array[1],
  'check fails, time kept: the re-scored time stays ok on the board, no report, and its row waits for a retry'
);

-- 33. The sweep is scheduled and only the server reaches it.
select ok(
  exists (select 1 from cron.job
           where jobname = 'segment-effort-outlier-sweep'
             and schedule = '* * * * *'
             and command ~ 'drain_segment_effort_outlier_queue'
             and command ~ 'statement_timeout')
  and not has_function_privilege('authenticated', 'private.drain_segment_effort_outlier_queue(integer, interval)', 'execute')
  and not has_function_privilege('anon', 'private.drain_segment_effort_outlier_queue(integer, interval)', 'execute'),
  'pg_cron runs the sweep every minute under a statement timeout and no client role can run it'
);

-- The retry of c2 succeeds now that reports accept the reason; clear it.
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- ── A re-score during a sweep is not lost (20280112100100) ──

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values
  ('b0a2b0a2-0000-0000-0000-00000000a008', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-08T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000a009', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-09T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}'),
  ('b0a2b0a2-0000-0000-0000-00000000a00a', '00000000-0000-0000-0000-0000b0a1a001', '2026-10-10T14:00:00Z', 5000, 1800, 'app', 'run', true, '{"activity_type":"run"}');

-- The scorer lowers X's time in the window between the sweep checking X's
-- old time and deleting the rows it took: a BEFORE DELETE hook on the queue
-- makes that re-score, whose trigger queues X again.
create function tests.outlier_rescore_mid_sweep()
returns trigger
language plpgsql
set search_path = public, private, pg_temp
as $fn$
begin
  if old.effort_id = 'b0a3b0a3-0000-0000-0000-0000000000d1'
     and (select time_seconds from global_segment_efforts
           where id = 'b0a3b0a3-0000-0000-0000-0000000000d1') = 190 then
    update global_segment_efforts set time_seconds = 100
     where id = 'b0a3b0a3-0000-0000-0000-0000000000d1';
  end if;
  return old;
end;
$fn$;

create trigger outlier_rescore_mid_sweep
  before delete on private.segment_effort_outlier_queue
  for each row execute function tests.outlier_rescore_mid_sweep();

-- X: 190 s after R's 200 s best is no outlier; 100 s would be.
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000d1', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a008', '00000000-0000-0000-0000-0000b0a1a001', 190, '2026-10-08T14:05:00Z');
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

drop trigger outlier_rescore_mid_sweep on private.segment_effort_outlier_queue;

-- 34.
select ok(
  (select time_seconds from global_segment_efforts where id = 'b0a3b0a3-0000-0000-0000-0000000000d1') = 100
  and not exists (select 1 from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000d1')
  and (select count(*) from private.segment_effort_outlier_queue
        where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000d1') = 1,
  'a re-score while the sweep checks the old time leaves its own row queued: the sweep deleted only the rows it took'
);

do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- 35.
select is(
  (select notes from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000d1' and reason = 'outlier'),
  'Automatic check. Sudden improvement: 50% faster than this runner''s earlier best on this course (200.0 s before, 100.0 s now).',
  'the next sweep checks the faster time and files its report'
);

-- ── A failing check is retried, behind fresh rows, then dropped ──

-- Z's check is cancelled every time it files its report (query_canceled,
-- which OTHERS does not catch).
create function tests.outlier_cancel_report()
returns trigger
language plpgsql
set search_path = public, private, pg_temp
as $fn$
begin
  if new.target_id = 'b0a3b0a3-0000-0000-0000-0000000000d2' then
    raise exception 'test: cancel this check' using errcode = 'query_canceled';
  end if;
  return new;
end;
$fn$;

create trigger outlier_cancel_report
  before insert on reports
  for each row execute function tests.outlier_cancel_report();

-- Z (50 s after the 100 s best) is queued before W (30 s after Z's 50 s).
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000d2', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a009', '00000000-0000-0000-0000-0000b0a1a001', 50, '2026-10-09T14:05:00Z');
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('b0a3b0a3-0000-0000-0000-0000000000d3', 'b0a1b0a1-0000-0000-0000-0000000000e1',
        'b0a2b0a2-0000-0000-0000-00000000a00a', '00000000-0000-0000-0000-0000b0a1a001', 30, '2026-10-10T14:05:00Z');

-- 36.
select lives_ok(
  $$ select private.drain_segment_effort_outlier_queue(1) $$,
  'a cancelled check does not abort the sweep'
);

-- 37. The next sweep of one takes W, not the failed Z again.
do $$ begin perform private.drain_segment_effort_outlier_queue(1); end $$;
select ok(
  (select array_agg(attempts) from private.segment_effort_outlier_queue
    where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000d2') = array[1]
  and exists (select 1 from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000d3' and reason = 'outlier')
  and not exists (select 1 from private.segment_effort_outlier_queue
                   where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000d3'),
  'a failed row waits behind fresh ones: Z keeps its row at one attempt and the next sweep checks W'
);

-- Four more failures make five.
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;
do $$ begin perform private.drain_segment_effort_outlier_queue(); end $$;

-- 38.
select ok(
  private.segment_effort_outlier_max_attempts() = 5
  and not exists (select 1 from private.segment_effort_outlier_queue
                   where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000d2')
  and not exists (select 1 from reports where target_id = 'b0a3b0a3-0000-0000-0000-0000000000d2')
  and (select private.effort_counts_on_boards(e.run_id, e.state) from global_segment_efforts e
        where e.id = 'b0a3b0a3-0000-0000-0000-0000000000d2'),
  'after five failed checks the sweep gives the row up, and the time stays ok on the board'
);

-- ── A cancel ends the run; a spent budget takes nothing (20280113100000) ──

-- Z is queued again ahead of an effort with no row in global_segment_efforts
-- (its check finds nothing and would succeed). Z's check is cancelled, which
-- ends the run: the second effort is not taken.
insert into private.segment_effort_outlier_queue (effort_id)
values ('b0a3b0a3-0000-0000-0000-0000000000d2'), ('b0a3b0a3-0000-0000-0000-0000000000f1');

-- The sweep runs in its own statement: a subquery in the asserting statement
-- would read that statement's snapshot, from before the sweep.
create temp table outlier_sweep_taken (step text primary key, taken integer);
insert into outlier_sweep_taken
select 'cancel', private.drain_segment_effort_outlier_queue();

-- 39.
select ok(
  (select taken from outlier_sweep_taken where step = 'cancel') = 1
  and (select array_agg(attempts) from private.segment_effort_outlier_queue
        where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000d2') = array[1]
  and (select array_agg(attempts) from private.segment_effort_outlier_queue
        where effort_id = 'b0a3b0a3-0000-0000-0000-0000000000f1') = array[0],
  'a cancelled check ends the run: it counts one attempt and the next effort stays queued untouched'
);

drop trigger outlier_cancel_report on reports;

-- A second effort queued behind them; a spent budget takes none of the three.
insert into private.segment_effort_outlier_queue (effort_id)
values ('b0a3b0a3-0000-0000-0000-0000000000f2');

insert into outlier_sweep_taken
select 'spent', private.drain_segment_effort_outlier_queue(200, interval '0 seconds');
create temp table outlier_queue_after_spent as
select array_agg(attempts order by id) as attempts from private.segment_effort_outlier_queue;
insert into outlier_sweep_taken
select 'next', private.drain_segment_effort_outlier_queue();

-- 40.
select ok(
  (select taken from outlier_sweep_taken where step = 'spent') = 0
  and (select attempts from outlier_queue_after_spent) = array[1, 0, 0]
  and (select taken from outlier_sweep_taken where step = 'next') = 3
  and not exists (select 1 from private.segment_effort_outlier_queue),
  'a sweep whose budget is spent takes no effort and leaves every row and attempt as it was; the next sweep takes them'
);

-- ── A null budget is the default; lock waits are capped (20280113100000) ──

-- Called with p_budget => null the exit test used to compare against null and
-- never fire, so the sweep ran unbounded. Telling that apart from the 20 s
-- default by behaviour alone would take a 20 s check, so 41 pairs the
-- behaviour (a null budget completes and takes the queue, as the default does)
-- with the exit test's coalesce, which the pre-fix body did not have.
insert into private.segment_effort_outlier_queue (effort_id)
values ('b0a3b0a3-0000-0000-0000-0000000000f1'), ('b0a3b0a3-0000-0000-0000-0000000000f2');
insert into outlier_sweep_taken
select 'null budget', private.drain_segment_effort_outlier_queue(200, null);

-- 41.
select ok(
  (select taken from outlier_sweep_taken where step = 'null budget') = 2
  and not exists (select 1 from private.segment_effort_outlier_queue)
  and (select prosrc from pg_proc
        where oid = 'private.drain_segment_effort_outlier_queue(integer, interval)'::regprocedure)
      ~ 'exit when clock_timestamp\(\) - v_started >= coalesce\(p_budget, interval ''20 seconds''\)',
  'a null budget falls back to the 20 s default: the sweep completes, takes the queue, and its exit test coalesces the budget'
);

-- 42.
select ok(
  (select proconfig from pg_proc
    where oid = 'private.drain_segment_effort_outlier_queue(integer, interval)'::regprocedure)
  @> array['lock_timeout=5s'],
  'the sweep carries lock_timeout=5s as a function setting, so a check stuck on a lock fails after five seconds'
);

-- 43. In background-worker mode pg_cron arms one statement timer from the
-- job role's session default before the command string runs, so the SET in
-- the cron command never applies there (decisions § 2658). The suite runs
-- as postgres, which reads this superuser-only setting through pg_monitor's
-- pg_read_all_settings. missing_ok keeps a stack without pg_cron preloaded
-- to this one failure (null is not 'off') rather than aborting the file. It
-- checks the CLI's Docker image that CI runs, which matches hosted Supabase;
-- the CLI's native (non-Docker) stack turns background workers on, so this
-- test fails there on purpose.
select is(
  current_setting('cron.use_background_workers', true),
  'off',
  'pg_cron runs jobs over libpq, so the sweep''s set statement_timeout = ''50s'' bounds the drain call'
);

select * from finish();
rollback;
