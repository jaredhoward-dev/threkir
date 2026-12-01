-- App attestation as the verified tier's fifth condition (issue #1455,
-- decisions § 2670, migration 20280115120000).
--
-- One catalogue segment, three app runs scored at Storage version v1:
--   P  attested, passed, for v1             verified with the gate on
--   F  attested, failed                      not verified with the gate on
--   O  attested, passed, but for v0 (older)  not verified with the gate on
--   U  never attested                        not verified with the gate on
-- With the gate off (its seeded state) all four are verified, which is
-- § 2639's rule unchanged.
--
-- Decisions § 2677 (migration 20280117104500): a fifth run W recorded by a
-- watch and attested with App Attest (by the iPhone that relayed it) verifies
-- like P; the summary records the watch as recorder and the attester the
-- database derives from the platform.

begin;

select plan(20);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000fa001', 'authenticated', 'authenticated', 'att@ra.local', '', now(), now());
insert into user_profiles (id, display_name) values ('00000000-0000-0000-0000-0000000fa001', 'Att Runner');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('fafafafa-0000-0000-0000-0000000000e1', 'Attested Loop',
        '[{"lat":37.4,"lng":-77.4},{"lat":37.404,"lng":-77.4}]', 450, true);

create temp table ra_runs (run_id uuid, t integer);
insert into ra_runs values
  ('fbfbfbfb-0000-0000-0000-000000000001', 300),
  ('fbfbfbfb-0000-0000-0000-000000000002', 310),
  ('fbfbfbfb-0000-0000-0000-000000000003', 320),
  ('fbfbfbfb-0000-0000-0000-000000000004', 330);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, track_url)
select run_id, '00000000-0000-0000-0000-0000000fa001', '2026-10-15T14:00:00Z'::timestamptz + (t || ' minutes')::interval,
       5000, 1200, 'app', 'run', '{}', true,
       '00000000-0000-0000-0000-0000000fa001/' || run_id || '.json.gz'
from ra_runs;

insert into storage.objects (bucket_id, name, version, metadata)
select 'runs', '00000000-0000-0000-0000-0000000fa001/' || run_id || '.json.gz', 'v1', '{"eTag":"etag-v1"}'
from ra_runs;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, server_matched_at)
select 'fafafafa-0000-0000-0000-0000000000e1', run_id, '00000000-0000-0000-0000-0000000fa001', t,
       '2026-10-15T14:00:00Z'::timestamptz + (t || ' minutes')::interval, now()
from ra_runs;

insert into private.run_track_scored_hash (run_id, scored_version, scored_etag)
select run_id, 'v1', 'etag-v1' from ra_runs
on conflict (run_id) do nothing;

-- W: a watch-recorded run, relayed and uploaded by the paired phone.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, track_url)
values ('fbfbfbfb-0000-0000-0000-000000000005', '00000000-0000-0000-0000-0000000fa001', '2026-10-16T14:00:00Z',
        5000, 1200, 'watch', 'run', '{}', true,
        '00000000-0000-0000-0000-0000000fa001/fbfbfbfb-0000-0000-0000-000000000005.json.gz');
insert into storage.objects (bucket_id, name, version, metadata)
values ('runs', '00000000-0000-0000-0000-0000000fa001/fbfbfbfb-0000-0000-0000-000000000005.json.gz', 'v1', '{"eTag":"etag-v1"}');
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, server_matched_at)
values ('fafafafa-0000-0000-0000-0000000000e1', 'fbfbfbfb-0000-0000-0000-000000000005',
        '00000000-0000-0000-0000-0000000fa001', 340, '2026-10-16T14:00:00Z', now());
insert into private.run_track_scored_hash (run_id, scored_version, scored_etag)
values ('fbfbfbfb-0000-0000-0000-000000000005', 'v1', 'etag-v1')
on conflict (run_id) do nothing;

-- ── 1. the gate is seeded off ──
select is(
  (select enabled from private.feature_flags where name = 'park_course_attestation'),
  false,
  'park_course_attestation is seeded off'
);

-- ── 2-4. record_run_attestation ──
select is(
  public.record_run_attestation('fbfbfbfb-0000-0000-0000-000000000001', 'v1', 'play_integrity', true,
    '{}', '{MEETS_DEVICE_INTEGRITY}', 1, 'PLAY_RECOGNIZED', 'LICENSED', now()),
  'recorded',
  'record_run_attestation stores a verdict for the current bytes'
);

select is(
  public.record_run_attestation('fbfbfbfb-0000-0000-0000-000000000003', 'v0', 'play_integrity', true,
    '{}', '{MEETS_DEVICE_INTEGRITY}', 1),
  'stale',
  'record_run_attestation refuses a verdict for bytes the run no longer holds'
);

select is(
  public.record_run_attestation('fbfbfbfb-0000-0000-0000-00000000dead', 'v1', 'play_integrity', true,
    '{}', '{}', 1),
  'missing',
  'record_run_attestation answers missing for an unknown run'
);

select public.record_run_attestation('fbfbfbfb-0000-0000-0000-000000000002', 'v1', 'play_integrity', false,
  '{device_integrity}', '{MEETS_BASIC_INTEGRITY}', 1, 'PLAY_RECOGNIZED', 'LICENSED', now());

-- O: passed, but for older bytes than the scored ones (written directly, as
-- record_run_attestation would have before a rewrite).
insert into private.run_attestations (run_id, platform, track_version, passed, verifier_version)
values ('fbfbfbfb-0000-0000-0000-000000000003', 'play_integrity', 'v0', true, 1);

-- ── 5. gate off: § 2639's rule, unchanged ──
select results_eq(
  $$ select private.effort_is_verified(e.id) from global_segment_efforts e
       join ra_runs r on r.run_id = e.run_id order by r.t $$,
  $$ values (true), (true), (true), (true) $$,
  'gate off: every clean app effort is verified, attested or not'
);

-- ── 6. gate on: only a passing attestation of the scored bytes ──
update private.feature_flags set enabled = true where name = 'park_course_attestation';

select results_eq(
  $$ select private.effort_is_verified(e.id) from global_segment_efforts e
       join ra_runs r on r.run_id = e.run_id order by r.t $$,
  $$ values (true), (false), (false), (false) $$,
  'gate on: passed for the scored bytes verifies; failed, older bytes and unattested do not'
);

select is(public.run_attestation_enabled(), true, 'run_attestation_enabled reads the gate');

-- ── § 2677: a watch run attested by the paired phone ──
select is(
  public.record_run_attestation('fbfbfbfb-0000-0000-0000-000000000001', 'v1', 'app_attest', true,
    '{}', '{assertion}', 1, 'production'),
  'recorded',
  'record_run_attestation stores an App Attest verdict for a phone-recorded run'
);

select is(
  public.record_run_attestation('fbfbfbfb-0000-0000-0000-000000000005', 'v1', 'app_attest', true,
    '{}', '{assertion}', 1, 'production'),
  'recorded',
  'record_run_attestation stores an App Attest verdict for a watch run'
);

select results_eq(
  $$ select recorder, attested_by from private.run_attestations
      where run_id in ('fbfbfbfb-0000-0000-0000-000000000001', 'fbfbfbfb-0000-0000-0000-000000000005')
      order by run_id $$,
  $$ values ('phone'::text, 'recorder'::text), ('watch'::text, 'paired_phone'::text) $$,
  'the database derives the attester: App Attest on a watch run is the relaying iPhone, on a phone run the recorder'
);

select is(
  private.effort_is_verified((select id from global_segment_efforts
                               where run_id = 'fbfbfbfb-0000-0000-0000-000000000005')),
  true,
  'gate on: a watch run attested by the paired phone for the scored bytes verifies'
);

select throws_ok(
  $$ update private.run_attestations set attested_by = 'paired_phone'
      where run_id = 'fbfbfbfb-0000-0000-0000-000000000001' $$,
  '23514',
  null,
  'the table refuses paired_phone on a phone-recorded run'
);

-- A Play Integrity verdict on a watch run is the watch's own (a Wear OS watch
-- uploads directly; no Android phone relays one).
select is(
  public.record_run_attestation('fbfbfbfb-0000-0000-0000-000000000005', 'v1', 'play_integrity', true,
    '{}', '{MEETS_DEVICE_INTEGRITY}', 1, 'PLAY_RECOGNIZED', 'LICENSED', now()),
  'recorded',
  'record_run_attestation stores a Play Integrity verdict for a watch run'
);

select is(
  (select attested_by from private.run_attestations where run_id = 'fbfbfbfb-0000-0000-0000-000000000005'),
  'recorder',
  'a Play Integrity verdict on a watch run is attested by the recorder'
);

-- ── 7. a re-attestation replaces the row ──
select public.record_run_attestation('fbfbfbfb-0000-0000-0000-000000000002', 'v1', 'play_integrity', true,
  '{}', '{MEETS_DEVICE_INTEGRITY}', 1, 'PLAY_RECOGNIZED', 'LICENSED', now());
select is(
  private.effort_is_verified((select id from global_segment_efforts
                               where run_id = 'fbfbfbfb-0000-0000-0000-000000000002')),
  true,
  'a later passing attestation of the same bytes replaces a failed one'
);

update private.feature_flags set enabled = false where name = 'park_course_attestation';

-- ── grants ──
select ok(
  not has_function_privilege('authenticated',
    'public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz)', 'execute')
  and not has_function_privilege('anon',
    'public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz)', 'execute'),
  'record_run_attestation is service role only'
);

select ok(
  not has_function_privilege('authenticated', 'public.run_attestation_source(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.run_attestation_source(uuid)', 'execute'),
  'run_attestation_source is service role only'
);

select ok(
  has_function_privilege('authenticated', 'public.run_attestation_enabled()', 'execute')
  and not has_function_privilege('anon', 'public.run_attestation_enabled()', 'execute'),
  'run_attestation_enabled is readable by a signed-in client only'
);

select ok(
  not has_table_privilege('authenticated', 'private.run_attestations', 'select')
  and not has_table_privilege('anon', 'private.run_attestations', 'select'),
  'run_attestations is not readable by anon or authenticated'
);

select ok(
  not has_function_privilege('authenticated', 'private.run_attestation_required()', 'execute'),
  'run_attestation_required is not executable by authenticated'
);

select * from finish();
rollback;
