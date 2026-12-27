-- Signal-quality enforcement (issue #1455, decisions § 2694, migration
-- 20280118131500): review_run_signal_quality holds a run's undecided park
-- course times under review when its STORED signal-quality row carries a flag
-- the detector version's review set names, and only while the
-- park_course_signal_quality_review gate is on.
--
-- One runner, one catalogue segment, runs each scored on it by
-- record_segment_match with track object version v1:
--   A  on foot, flagged fabricated_shape      -> held, system report, notice
--   B  a ride, flagged                        -> held directly, no report,
--                                                no notice
--   C  on foot, flagged weak_gnss only        -> 'none' for a fabricated_shape
--                                                review set: the caller's list
--                                                cannot add a flag the row
--                                                does not carry
--   D  on foot, no stored row                 -> 'stale'
-- After A is held, a person restores it; the next review leaves it on the
-- board (a review clears a time for good).

begin;

select plan(29);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000005a0001', 'authenticated', 'authenticated', 'sqr@sqr.local', '', now() - interval '365 days', now());

insert into user_profiles (id, display_name)
values ('00000000-0000-0000-0000-0000005a0001', 'Signal Runner');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('5a5a5a5a-0000-0000-0000-0000000000e1', 'Signal Loop',
        '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, metadata, is_public)
select ('5a5a5a5a-0000-0000-0000-00000000a00' || k)::uuid,
       '00000000-0000-0000-0000-0000005a0001',
       '2026-10-15T14:00:00Z'::timestamptz + make_interval(days => ascii(k) - ascii('a') + 1),
       5000, 1200, 'app', t,
       '00000000-0000-0000-0000-0000005a0001/5a5a5a5a-0000-0000-0000-00000000a00' || k || '.json.gz',
       jsonb_build_object('activity_type', t), true
  from (values ('a', 'run'), ('b', 'cycle'), ('c', 'run'), ('d', 'run')) v(k, t);

insert into storage.objects (bucket_id, name, version, metadata)
select 'runs',
       '00000000-0000-0000-0000-0000005a0001/5a5a5a5a-0000-0000-0000-00000000a00' || k || '.json.gz',
       'v1', '{"eTag":"\"e1\""}'::jsonb
  from unnest(array['a', 'b', 'c', 'd']) k;

select record_segment_match(('5a5a5a5a-0000-0000-0000-00000000a00' || k)::uuid, 'v1',
         37.2, -77.4, 37.4, -77.2,
         array['5a5a5a5a-0000-0000-0000-0000000000e1']::uuid[],
         '[{"global_segment_id":"5a5a5a5a-0000-0000-0000-0000000000e1","time_seconds":200,"started_at":"2026-10-15T14:05:00Z"}]'::jsonb)
  from unnest(array['a', 'b', 'c', 'd']) k;

select record_run_signal_quality(('5a5a5a5a-0000-0000-0000-00000000a00' || k)::uuid, 'v1', 2,
         '{"accuracy":{"fixes":3}}'::jsonb, f)
  from (values ('a', array['fabricated_shape', 'over_smooth_line']),
               ('b', array['fabricated_shape']),
               ('c', array['weak_gnss'])) v(k, f);

create temporary table effort_ids on commit drop as
select right(r.id::text, 1) as k, e.id
  from global_segment_efforts e join runs r on r.id = e.run_id
 where r.user_id = '00000000-0000-0000-0000-0000005a0001';

-- ── Privileges ──

-- 1-3.
select ok(not has_function_privilege('anon', 'public.review_run_signal_quality(uuid, text, integer, text[], text)', 'EXECUTE'),
  'anon cannot call the review');
select ok(not has_function_privilege('authenticated', 'public.review_run_signal_quality(uuid, text, integer, text[], text)', 'EXECUTE'),
  'a signed-in runner cannot call the review');
select ok(has_function_privilege('service_role', 'public.review_run_signal_quality(uuid, text, integer, text[], text)', 'EXECUTE'),
  'the service role calls the review');

-- ── The gate ──

-- 4.
select is(
  (select enabled from private.feature_flags where name = 'park_course_signal_quality_review'),
  false, 'the gate is seeded off');

-- 5-6.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00a', 'v1', 2, array['fabricated_shape']),
  'disabled', 'gate off: the review does nothing');
select is(
  (select state from global_segment_efforts where id = (select id from effort_ids where k = 'a')),
  'ok', 'gate off: the flagged time stays on the board');

update private.feature_flags set enabled = true where name = 'park_course_signal_quality_review';

-- ── Refusals ──

-- 7.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00f', 'v1', 2, array['fabricated_shape']),
  'missing', 'a missing run');
-- 8.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00d', 'v1', 2, array['fabricated_shape']),
  'stale', 'no stored findings for the run: nothing to read the flags from');
-- 9.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00a', 'v1', 1, array['fabricated_shape']),
  'stale', 'another detector version than the stored row''s');
-- 10.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00a', 'v0', 2, array['fabricated_shape']),
  'stale', 'bytes other than the stored track''s');
-- 11-12.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00c', 'v1', 2, array['fabricated_shape']),
  'none', 'the caller cannot add a flag the stored row does not carry');
select is(
  (select state from global_segment_efforts where id = (select id from effort_ids where k = 'c')),
  'ok', 'C stays on the board');

-- The run is not a ride any more, so a ride's pass may not hold it.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00a', 'v1', 2, array['fabricated_shape'], 'cycle'),
  'stale', 'a pass that read another activity type');
select is(
  (select state from global_segment_efforts where id = (select id from effort_ids where k = 'a')),
  'ok', 'A is not held by it');

-- ── The hold ──

set local role service_role;
-- 13.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00a', 'v1', 2, array['fabricated_shape']),
  'held', 'a stored flag in the review set holds the run''s times');
reset role;

-- 14.
select results_eq(
  $$ select state, state_reason from global_segment_efforts where id = (select id from effort_ids where k = 'a') $$,
  $$ values ('under_review'::text,
             'This time is off the board while a person checks it, because the run''s GPS recording looked unusual.'::text) $$,
  'A is under review, never excluded, with the sentence the runner reads');
-- 15.
select results_eq(
  $$ select old_state, new_state, decided_by is null from private.segment_effort_state_log
      where effort_id = (select id from effort_ids where k = 'a') $$,
  $$ values ('ok'::text, 'under_review'::text, true) $$,
  'the log records a system decision');
-- 16.
select results_eq(
  $$ select target_kind, reason, status, reporter_id is null, signed_out from reports
      where target_id = (select id from effort_ids where k = 'a') $$,
  $$ values ('segment_effort'::text, 'signal_quality'::text, 'pending'::text, true, false) $$,
  'one system report reaches the queue');
-- 17.
select is(
  (select notes from reports where target_id = (select id from effort_ids where k = 'a')),
  'Automatic signal-quality check, detector version 2: fabricated_shape. The findings are on /admin/signal-quality.',
  'the report names the version and only the reviewed flags');
-- 18.
select is(
  (select count(*)::int from notifications
    where run_id = '5a5a5a5a-0000-0000-0000-00000000a00a' and kind = 'effort_off_board'),
  1, 'the runner is told the time left the board');

-- 19-21. A ride never had a board place: held so a retype cannot publish it,
-- with no report and no notice.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00b', 'v1', 2, array['fabricated_shape']),
  'held', 'a ride''s time is held too');
select is(
  (select count(*)::int from reports where target_id = (select id from effort_ids where k = 'b')),
  0, 'no report for a time no board shows');
select is(
  (select count(*)::int from notifications
    where run_id = '5a5a5a5a-0000-0000-0000-00000000a00b' and kind = 'effort_off_board'),
  0, 'no notice for a time that was never on a board');

-- 22-23. A second pass changes nothing and files no second report.
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00a', 'v1', 2, array['fabricated_shape']),
  'none', 'a held time is not held again');
select is(
  (select count(*)::int from reports where target_id = (select id from effort_ids where k = 'a')),
  1, 'one report per time');

-- 24. A person restores A; the next pass leaves it on the board.
-- Through perform: the function returns the new state, and a bare select
-- would print 'ok' on a line of its own, which pg_prove reads as a test.
do $$ begin
  perform private.set_segment_effort_state((select id from effort_ids where k = 'a'), 'ok', 'Checked: a real run.');
end $$;
select is(
  review_run_signal_quality('5a5a5a5a-0000-0000-0000-00000000a00a', 'v1', 2, array['fabricated_shape']),
  'none', 'a restored time is never held again by the same check');

-- ── Only the system files the reason ──

-- 25.
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values ('00000000-0000-0000-0000-0000005a0001', 'segment_effort',
             (select id from effort_ids where k = 'c'), 'signal_quality') $$,
  '23514', null,
  'reports_signal_quality_check: a signal-quality report naming a reporter is refused');
-- 26.
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values (null, 'run', '5a5a5a5a-0000-0000-0000-00000000a00c', 'signal_quality') $$,
  '23514', null,
  'reports_segment_effort_check: signal_quality is a segment_effort reason only');
-- 27.
select ok(
  (select convalidated from pg_constraint where conname = 'reports_signal_quality_check'),
  'the constraint is validated');

select * from finish();
rollback;
