-- Pins migration 20280111110000_run_signal_quality.sql (issue #1455, decisions
-- § 2640): the log-only signal-quality findings. The table is service-role
-- only (no client role holds any privilege, RLS on, no policy), the write is
-- reachable only by the service role, it replaces a run's row for the bytes
-- read and refuses stale bytes and a missing run, and the row goes with the
-- run.

begin;
select plan(23);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('a8000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
   'signal-owner@rsq.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('a8000000-0000-0000-0000-0000000000a1', 'Signal Owner');
select tests.confirm_consent();

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, track_url)
values ('a8b00000-0000-0000-0000-000000000001', 'a8000000-0000-0000-0000-0000000000a1',
        '2026-09-01 09:00:00+00', 5000, 1800, 'app', 'run', '{"activity_type":"run"}',
        'a8000000-0000-0000-0000-0000000000a1/a8b00000-0000-0000-0000-000000000001.json.gz');
insert into storage.objects (bucket_id, name, version) values
  ('runs', 'a8000000-0000-0000-0000-0000000000a1/a8b00000-0000-0000-0000-000000000001.json.gz', 'v1');

-- ── privileges ────────────────────────────────────────────────────────────

select ok(
  (select relrowsecurity from pg_class where oid = 'private.run_signal_quality'::regclass),
  'row level security is on');
select is(
  (select count(*)::int from pg_policies where schemaname = 'private' and tablename = 'run_signal_quality'),
  0, 'no policy admits any role');
select ok(not has_table_privilege('anon', 'private.run_signal_quality', 'SELECT'), 'anon cannot read the findings');
select ok(not has_table_privilege('authenticated', 'private.run_signal_quality', 'SELECT'),
  'a signed-in runner cannot read the findings, their own included');
select ok(not has_table_privilege('authenticated', 'private.run_signal_quality', 'INSERT'),
  'a signed-in runner cannot write the findings');
select ok(not has_table_privilege('authenticated', 'private.run_signal_quality', 'UPDATE'),
  'a signed-in runner cannot change the findings');
select ok(not has_table_privilege('authenticated', 'private.run_signal_quality', 'DELETE'),
  'a signed-in runner cannot delete the findings');
select ok(not has_function_privilege('anon', 'public.record_run_signal_quality(uuid, text, integer, jsonb, text[], text)', 'EXECUTE'),
  'anon cannot call the write');
select ok(not has_function_privilege('authenticated', 'public.record_run_signal_quality(uuid, text, integer, jsonb, text[], text)', 'EXECUTE'),
  'a signed-in runner cannot call the write');
select ok(has_function_privilege('service_role', 'public.record_run_signal_quality(uuid, text, integer, jsonb, text[], text)', 'EXECUTE'),
  'the service role calls the write');

-- ── the write ─────────────────────────────────────────────────────────────

set local role service_role;
select is(
  record_run_signal_quality('a8b00000-0000-0000-0000-000000000001', 'v1', 1,
    '{"accuracy":{"fixes":3}}'::jsonb, array['fabricated_shape']),
  'recorded', 'the processor records the findings for the bytes it read');
reset role;

select is(
  (select row(track_version, detector_version, findings, flags)::text
     from private.run_signal_quality where run_id = 'a8b00000-0000-0000-0000-000000000001'),
  row('v1', 1::smallint, '{"accuracy":{"fixes":3}}'::jsonb, array['fabricated_shape'])::text,
  'the row carries the bytes, the detector version, the findings and the flags');

select is(
  record_run_signal_quality('a8b00000-0000-0000-0000-000000000001', 'v1', 2, '{"line":{}}'::jsonb, '{}'),
  'recorded', 'a later pass on the same bytes records again');
select is(
  (select row(detector_version, findings, flags)::text
     from private.run_signal_quality where run_id = 'a8b00000-0000-0000-0000-000000000001'),
  row(2::smallint, '{"line":{}}'::jsonb, '{}'::text[])::text,
  'a later pass replaces the run''s row');

select is(
  record_run_signal_quality('a8b00000-0000-0000-0000-000000000001', 'v0', 3, '{}'::jsonb, '{}'),
  'stale', 'bytes that are no longer stored are refused');
select is(
  (select detector_version::int from private.run_signal_quality where run_id = 'a8b00000-0000-0000-0000-000000000001'),
  2, 'a stale write leaves the row as it was');

select is(
  record_run_signal_quality('a8b00000-0000-0000-0000-0000000000ff', 'v1', 1, '{}'::jsonb, '{}'),
  'missing', 'a run that is gone is missing');

select throws_ok(
  $$ select record_run_signal_quality('a8b00000-0000-0000-0000-000000000001', 'v1', 1, '[]'::jsonb, '{}') $$,
  '22023', null, 'p_findings must be an object');
select throws_ok(
  $$ select record_run_signal_quality('a8b00000-0000-0000-0000-000000000001', 'v1', 0, '{}'::jsonb, '{}') $$,
  '22023', null, 'p_detector_version must be positive');

select is(
  record_run_signal_quality('a8b00000-0000-0000-0000-000000000001', 'v1', 3, '{}'::jsonb, '{}',
    case (select activity_type from runs where id = 'a8b00000-0000-0000-0000-000000000001') when 'cycle' then 'run' else 'cycle' end),
  'stale', 'findings read under an activity type the run no longer has are refused');
select is(
  (select detector_version::int from private.run_signal_quality where run_id = 'a8b00000-0000-0000-0000-000000000001'),
  2, 'and leave the row as it was');
select is(
  record_run_signal_quality('a8b00000-0000-0000-0000-000000000001', 'v1', 3, '{}'::jsonb, '{}',
    (select activity_type from runs where id = 'a8b00000-0000-0000-0000-000000000001')),
  'recorded', 'findings under the run''s type are recorded');

-- ── the cascade ───────────────────────────────────────────────────────────

delete from runs where id = 'a8b00000-0000-0000-0000-000000000001';
select is(
  (select count(*)::int from private.run_signal_quality where run_id = 'a8b00000-0000-0000-0000-000000000001'),
  0, 'deleting the run deletes its findings');

select * from finish();
rollback;
