-- Course records require verified, behind park_course_records_verified
-- (issue #1455, decisions § 2702, migration 20280118140000).
--
-- Two park courses in one America/New_York park, every effort this season:
--   Course 1:
--     A  280 s  app run, no server pass matched it        counted, not verified
--     A  300 s  app run, scored and stamped                verified
--     B  310 s  watch run, scored and stamped               verified
--   Course 2:
--     C  320 s  Strava import, `recorded`, scored           counted, not verified
-- V reads and has no effort.
--
-- Gate off, the record is the board's top row (A 280). Gate on, it is the
-- fastest VERIFIED time, A's 300 rather than B's 310: A's faster unverified
-- time must not hide their slower verified one. Course 2 has no record.

begin;

select plan(12);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000c9001', 'authenticated', 'authenticated', 'crv-a@pcrv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000c9002', 'authenticated', 'authenticated', 'crv-b@pcrv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000c9003', 'authenticated', 'authenticated', 'crv-c@pcrv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000c9004', 'authenticated', 'authenticated', 'crv-v@pcrv.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000c9001', 'Crv A'),
  ('00000000-0000-0000-0000-0000000c9002', 'Crv B'),
  ('00000000-0000-0000-0000-0000000c9003', 'Crv C'),
  ('00000000-0000-0000-0000-0000000c9004', 'Crv Viewer');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('c9c9c9c9-0000-0000-0000-0000000000e1', 'Record Verified Loop',
        '[{"lat":37.6,"lng":-77.6},{"lat":37.604,"lng":-77.6}]', 450, true),
       ('c9c9c9c9-0000-0000-0000-0000000000e2', 'Record Import Loop',
        '[{"lat":37.7,"lng":-77.7},{"lat":37.704,"lng":-77.7}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('c9c9c9c9-0000-0000-0000-0000000000a1', 'record-verified-park', 'Record Verified Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('c9c9c9c9-0000-0000-0000-0000000000c1', 'c9c9c9c9-0000-0000-0000-0000000000a1',
        'c9c9c9c9-0000-0000-0000-0000000000e1', 'record-verified-loop', 'loop', 'osm'),
       ('c9c9c9c9-0000-0000-0000-0000000000c2', 'c9c9c9c9-0000-0000-0000-0000000000a1',
        'c9c9c9c9-0000-0000-0000-0000000000e2', 'record-import-loop', 'loop', 'osm');

create temp table pcrv (run_id uuid, user_id uuid, segment uuid, source text, provenance text, t integer, matched boolean);
insert into pcrv values
  ('c9d9d9d9-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000c9001', 'c9c9c9c9-0000-0000-0000-0000000000e1', 'app',    null,       280, false),
  ('c9d9d9d9-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000c9001', 'c9c9c9c9-0000-0000-0000-0000000000e1', 'app',    null,       300, true),
  ('c9d9d9d9-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000c9002', 'c9c9c9c9-0000-0000-0000-0000000000e1', 'watch',  null,       310, true),
  ('c9d9d9d9-0000-0000-0000-000000000004', '00000000-0000-0000-0000-0000000c9003', 'c9c9c9c9-0000-0000-0000-0000000000e2', 'strava', 'recorded', 320, true);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public)
select run_id, user_id, now(), 5000, 1200, source, 'run',
       case when provenance is null then '{}'::jsonb
            else jsonb_build_object('import_provenance', provenance) end,
       true
from pcrv;

-- What record_segment_match writes: the stamp on the efforts it matched.
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, server_matched_at)
select segment, run_id, user_id, t, now(), case when matched then now() end from pcrv;

insert into private.run_track_scored_hash (run_id, scored_version, scored_etag)
select run_id, 'v1', 'etag-v1' from pcrv
on conflict (run_id) do nothing;

-- ── Gate off: the board rule ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000c9004"}';

-- 1. The gate reads off, and the caller may read it.
select is(public.park_course_records_verified(), false,
  'park_course_records_verified: seeded off');

-- 2. Off, the record is the fastest counted time, verified or not.
select results_eq(
  $$ select user_id::text, time_seconds from park_course_records()
     where course_id = 'c9c9c9c9-0000-0000-0000-0000000000c1' $$,
  $$ values ('00000000-0000-0000-0000-0000000c9001', 280) $$,
  'gate off: the record is the fastest counted time'
);

-- 3. Off, a course whose only time is an unverified import still has a record.
select results_eq(
  $$ select time_seconds from park_course_records()
     where course_id = 'c9c9c9c9-0000-0000-0000-0000000000c2' $$,
  $$ values (320) $$,
  'gate off: an unverified import holds the record'
);

-- 4. The board's default is unchanged: each athlete's fastest counted time.
select results_eq(
  $$ select user_id::text, time_seconds, verified
       from global_segment_leaderboard('c9c9c9c9-0000-0000-0000-0000000000e1') $$,
  $$ values ('00000000-0000-0000-0000-0000000c9001', 280, false),
            ('00000000-0000-0000-0000-0000000c9002', 310, true) $$,
  'board default: the fastest counted time per athlete, marked'
);

-- 5. p_verified_only ranks each athlete's fastest verified time.
select results_eq(
  $$ select user_id::text, time_seconds, verified
       from global_segment_leaderboard('c9c9c9c9-0000-0000-0000-0000000000e1',
                                       p_verified_only => true) $$,
  $$ values ('00000000-0000-0000-0000-0000000c9001', 300, true),
            ('00000000-0000-0000-0000-0000000c9002', 310, true) $$,
  'p_verified_only: A''s faster unverified time does not hide their verified one'
);

-- ── Gate on ──
reset role;
update private.feature_flags set enabled = true where name = 'park_course_records_verified';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000c9004"}';

-- 6. The gate reads on.
select is(public.park_course_records_verified(), true,
  'park_course_records_verified: reads the flag');

-- 7. On, the record is the fastest verified time.
select results_eq(
  $$ select user_id::text, time_seconds from park_course_records()
     where course_id = 'c9c9c9c9-0000-0000-0000-0000000000c1' $$,
  $$ values ('00000000-0000-0000-0000-0000000c9001', 300) $$,
  'gate on: the record is the fastest verified time'
);

-- 8. On, a course with no verified time has no record.
select is_empty(
  $$ select 1 from park_course_records()
     where course_id = 'c9c9c9c9-0000-0000-0000-0000000000c2' $$,
  'gate on: a course whose times are all unverified has no record'
);

-- 9. The board itself keeps every counted time with the gate on.
select is(
  (select count(*)::int from global_segment_leaderboard('c9c9c9c9-0000-0000-0000-0000000000e2')),
  1,
  'gate on: the board still lists the unverified import'
);

-- ── With attestation required too ──
reset role;
update private.feature_flags set enabled = true where name = 'park_course_attestation';
insert into private.run_attestations (run_id, platform, track_version, passed, verifier_version, recorder, attested_by)
values ('c9d9d9d9-0000-0000-0000-000000000003', 'app_attest', 'v1', true, 1, 'watch', 'paired_phone');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000c9004"}';

-- 10. Both gates on: only an attested verified time holds the record, so B's
--     relayed Apple Watch run takes it from A's unattested one.
select results_eq(
  $$ select user_id::text, time_seconds from park_course_records()
     where course_id = 'c9c9c9c9-0000-0000-0000-0000000000c1' $$,
  $$ values ('00000000-0000-0000-0000-0000000c9002', 310) $$,
  'both gates on: the record is the fastest attested verified time'
);

reset role;
set local "request.jwt.claims" = '{}';

-- 11. anon may not read the gate.
select ok(
  not has_function_privilege('anon', 'public.park_course_records_verified()', 'execute'),
  'anon cannot call park_course_records_verified'
);

-- 12. Exactly one board signature: the seven-argument form is gone, so no
--     caller resolves to a copy without the verified filter.
select is(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'global_segment_leaderboard'),
  1,
  'one global_segment_leaderboard overload'
);

select * from finish();
rollback;
