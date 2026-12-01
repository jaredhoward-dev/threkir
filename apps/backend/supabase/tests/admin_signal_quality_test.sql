-- Pins migrations 20280112110000_admin_signal_quality.sql and
-- 20280112110100_admin_signal_quality_flagged_measured.sql (issue #1455,
-- decisions § 2650): the two operator reads behind /admin/signal-quality.
--
--   * the boundary: anon has no EXECUTE, a signed-in non-admin is refused
--     (42501) rather than handed an empty result;
--   * the shape: no user id in either result type;
--   * the summary: one row per measured value, one detector version at a time
--     (the newest by default), nearest-rank percentiles, the cadence value only
--     for runs the detector checked, the flagged count per flag over the runs
--     that row measured (never more than `measured`, so the page's share
--     stays a share of the row);
--   * the flagged list: flagged runs only, newest first, one flag at a time,
--     the run's catalogue efforts, keyset paging and a refused half cursor,
--     and an asked-for version honoured while a newer one exists (the page
--     pins every page to the summary's version, decisions § 2657).
--
-- Both reads see every row of the table, so its rows are deleted first
-- (inside this rolled-back transaction) and the figures below are absolute.

begin;
select plan(21);

delete from private.run_signal_quality;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5c000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'sq-admin@asq.local', '', now(), now()),
  ('5c000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'sq-runner@asq.local', '', now(), now());
insert into user_profiles (id, display_name)
values
  ('5c000000-0000-0000-0000-0000000000a1', 'Signal Admin'),
  ('5c000000-0000-0000-0000-0000000000b1', 'Signal Runner');
select tests.confirm_consent();

insert into app_admins (user_id) values ('5c000000-0000-0000-0000-0000000000a1');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata)
values
  ('5c100000-0000-0000-0000-000000000001', '5c000000-0000-0000-0000-0000000000b1',
   '2026-10-01 09:00:00+00', 5000, 1500, 'app', 'run', '{"activity_type":"run"}'),
  ('5c100000-0000-0000-0000-000000000002', '5c000000-0000-0000-0000-0000000000b1',
   '2026-10-02 09:00:00+00', 5000, 1500, 'app', 'run', '{"activity_type":"run"}'),
  ('5c100000-0000-0000-0000-000000000003', '5c000000-0000-0000-0000-0000000000b1',
   '2026-10-03 09:00:00+00', 5000, 1500, 'app', 'run', '{"activity_type":"run"}'),
  ('5c100000-0000-0000-0000-000000000004', '5c000000-0000-0000-0000-0000000000b1',
   '2026-10-04 09:00:00+00', 5000, 1500, 'app', 'run', '{"activity_type":"run"}'),
  ('5c100000-0000-0000-0000-000000000005', '5c000000-0000-0000-0000-0000000000b1',
   '2026-10-05 09:00:00+00', 5000, 1500, 'app', 'run', '{"activity_type":"run"}');

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('5c200000-0000-0000-0000-0000000000e1', 'Signal Loop',
        '[{"lat":37.5,"lng":-77.5},{"lat":37.504,"lng":-77.5}]', 450, true);
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('5c300000-0000-0000-0000-0000000000f1', '5c200000-0000-0000-0000-0000000000e1',
        '5c100000-0000-0000-0000-000000000001', '5c000000-0000-0000-0000-0000000000b1', 300,
        '2026-10-01 09:05:00+00');

-- Version 7 (the newest):
--   run 1  p90 40 m, 3 used, 20 dB-Hz, cadence checked at 120 spm, flagged
--          poor_accuracy + weak_gnss, computed an hour ago
--   run 2  p90 10 m, no GNSS summary, cadence NOT checked (160 spm stored), no flag
--   run 3  p90 30 m, flagged poor_accuracy, computed two hours ago
--   run 5  no accuracy summary, 2 used, NO C/N0, flagged weak_gnss on the
--          satellite count alone, computed two and a half hours ago
-- Version 6: run 4  p90 99 m, flagged poor_accuracy (never pooled with 7).
insert into private.run_signal_quality (run_id, track_version, detector_version, findings, flags, computed_at)
values
  ('5c100000-0000-0000-0000-000000000001', 'v1', 7,
   '{"accuracy":{"fixes":900,"with_accuracy":900,"median_m":12,"p90_m":40},
     "gnss":{"present":true,"used_median":3,"cn0_median_dbhz":20,"cn0_p10_dbhz":15},
     "cadence":{"spm":120,"source":"steps","speed_mps":4.2,"checked":true},
     "timing":{"intervals":899,"mode_ms":1000,"mode_share":0.99,"hop_speed_cv":0.01},
     "line":{"turns":800,"straight_share":0.9}}',
   array['poor_accuracy', 'weak_gnss'], now() - interval '1 hour'),
  ('5c100000-0000-0000-0000-000000000002', 'v1', 7,
   '{"accuracy":{"fixes":900,"with_accuracy":900,"median_m":5,"p90_m":10},
     "gnss":{"present":false,"used_median":null,"cn0_median_dbhz":null,"cn0_p10_dbhz":null},
     "cadence":{"spm":160,"source":"steps","speed_mps":3.1,"checked":false},
     "timing":{"intervals":899,"mode_ms":1000,"mode_share":0.6,"hop_speed_cv":0.2},
     "line":{"turns":800,"straight_share":0.2}}',
   '{}', now() - interval '30 minutes'),
  ('5c100000-0000-0000-0000-000000000003', 'v1', 7,
   '{"accuracy":{"fixes":900,"with_accuracy":900,"median_m":9,"p90_m":30}}',
   array['poor_accuracy'], now() - interval '2 hours'),
  ('5c100000-0000-0000-0000-000000000005', 'v1', 7,
   '{"gnss":{"present":true,"used_median":2,"cn0_median_dbhz":null,"cn0_p10_dbhz":null}}',
   array['weak_gnss'], now() - interval '150 minutes'),
  ('5c100000-0000-0000-0000-000000000004', 'v1', 6,
   '{"accuracy":{"fixes":900,"with_accuracy":900,"median_m":50,"p90_m":99}}',
   array['poor_accuracy'], now() - interval '3 hours');

-- ── 1. the boundary ─────────────────────────────────────────────────────────
select ok(
  not has_function_privilege('anon', 'public.admin_signal_quality_summary(integer)', 'EXECUTE'),
  'anon has no EXECUTE on the summary');
select ok(
  not has_function_privilege('anon', 'public.admin_signal_quality_flagged(text, integer, integer, timestamptz, uuid)', 'EXECUTE'),
  'anon has no EXECUTE on the flagged list');
select ok(
  has_function_privilege('authenticated', 'public.admin_signal_quality_summary(integer)', 'EXECUTE')
    and has_function_privilege('authenticated', 'public.admin_signal_quality_flagged(text, integer, integer, timestamptz, uuid)', 'EXECUTE'),
  'authenticated may call both (the body does the gating)');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5c000000-0000-0000-0000-0000000000b1","role":"authenticated"}';

select throws_ok(
  $$select * from public.admin_signal_quality_summary()$$,
  '42501', null, 'a signed-in non-admin is refused the summary');
select throws_ok(
  $$select * from public.admin_signal_quality_flagged()$$,
  '42501', null, 'a signed-in non-admin is refused the flagged list, their own runs included');

reset role;

-- ── 2. the shape ────────────────────────────────────────────────────────────
select is(
  pg_get_function_result('public.admin_signal_quality_summary(integer)'::regprocedure),
  'TABLE(detector_version integer, metric text, flag text, runs bigint, measured bigint, flagged bigint, p10 numeric, p50 numeric, p90 numeric, p99 numeric)',
  'the summary carries a version, a metric and aggregates, no user id');
select is(
  pg_get_function_result('public.admin_signal_quality_flagged(text, integer, integer, timestamptz, uuid)'::regprocedure),
  'TABLE(run_id uuid, detector_version integer, flags text[], findings jsonb, computed_at timestamp with time zone, started_at timestamp with time zone, activity_type text, distance_m numeric, duration_s numeric, effort_ids uuid[])',
  'the flagged list names the run and its efforts, no user id');

-- ── 3. the admin's summary ──────────────────────────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5c000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select is(
  (select array_agg(detector_version::text || ':' || metric) from public.admin_signal_quality_summary()),
  array['7:accuracy_p90_m', '7:gnss_used_median', '7:gnss_cn0_median_dbhz', '7:cadence_spm',
        '7:cadence_speed_mps', '7:timing_mode_share', '7:timing_hop_speed_cv', '7:line_straight_share'],
  'one row per measured value, in detector order, for the newest version by default');
select is(
  (select array[runs, measured, flagged, p10, p50, p90, p99]::numeric[]
     from public.admin_signal_quality_summary() where metric = 'accuracy_p90_m'),
  array[4, 3, 2, 10, 30, 40, 40]::numeric[],
  'accuracy: four runs, three measured, two flagged, nearest-rank percentiles of 10, 30, 40');
select is(
  (select array[runs, measured, flagged, p50]::numeric[]
     from public.admin_signal_quality_summary() where metric = 'cadence_spm'),
  array[4, 1, 0, 120]::numeric[],
  'cadence: only the run the detector checked is measured');
select is(
  (select array[measured, p50]::numeric[]
     from public.admin_signal_quality_summary() where metric = 'cadence_speed_mps'),
  array[1, 4.2]::numeric[],
  'cadence: the checked run''s speed is read beside its cadence, for the speed cut');
select is(
  (select array[measured, flagged, p50]::numeric[]
     from public.admin_signal_quality_summary() where metric = 'gnss_used_median'),
  array[2, 2, 2]::numeric[],
  'GNSS: a run with no satellite summary is not measured');
select is(
  (select array[measured, flagged, p50]::numeric[]
     from public.admin_signal_quality_summary() where metric = 'gnss_cn0_median_dbhz'),
  array[1, 1, 20]::numeric[],
  'weak_gnss raised on the satellite count of a run with no C/N0 is not counted on the C/N0 row: flagged never exceeds measured');
select is(
  (select array[detector_version, runs, measured, flagged, p50]::numeric[]
     from public.admin_signal_quality_summary(6) where metric = 'accuracy_p90_m'),
  array[6, 1, 1, 1, 99]::numeric[],
  'an older version is read on its own, never pooled with the newest');

-- ── 4. the flagged list ─────────────────────────────────────────────────────
select is(
  (select array_agg(run_id::text) from public.admin_signal_quality_flagged()),
  array['5c100000-0000-0000-0000-000000000001', '5c100000-0000-0000-0000-000000000003',
        '5c100000-0000-0000-0000-000000000005'],
  'the newest version''s flagged runs, newest first; an unflagged run and an older version are left out');
select is(
  (select array_agg(detector_version::text || ':' || run_id::text) from public.admin_signal_quality_flagged(null, 6)),
  array['6:5c100000-0000-0000-0000-000000000004'],
  'an asked-for older version is listed on its own while a newer one exists');
select is(
  (select array_agg(run_id::text) from public.admin_signal_quality_flagged('weak_gnss')),
  array['5c100000-0000-0000-0000-000000000001', '5c100000-0000-0000-0000-000000000005'],
  'one flag at a time');
select is(
  (select effort_ids from public.admin_signal_quality_flagged()
    where run_id = '5c100000-0000-0000-0000-000000000001'),
  array['5c300000-0000-0000-0000-0000000000f1']::uuid[],
  'a flagged run carries its catalogue effort ids for the effort panel');
select is(
  (select array_agg(run_id::text) from public.admin_signal_quality_flagged(null, null, 1)),
  array['5c100000-0000-0000-0000-000000000001'],
  'a page of one holds the newest flagged run');
select is(
  (select array_agg(f.run_id::text)
     from public.admin_signal_quality_flagged(
       null, null, 1,
       (select computed_at from public.admin_signal_quality_flagged(null, null, 1)),
       '5c100000-0000-0000-0000-000000000001') f),
  array['5c100000-0000-0000-0000-000000000003'],
  'the cursor of the last row reads the next page');
select throws_ok(
  $$select * from public.admin_signal_quality_flagged(null, null, 50, now(), null)$$,
  '22023', null, 'half a cursor is refused');

reset role;

select * from finish();
rollback;
