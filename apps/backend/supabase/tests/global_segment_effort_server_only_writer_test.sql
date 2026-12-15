-- segment-match is the only writer of catalogue efforts (20280214120000,
-- issue #1455, decisions § 2987). The web fallback that scored the owner's
-- run on view is retired, with the owner INSERT and DELETE policies, the
-- client INSERT and DELETE grants and the client-bounds trigger it needed.
--
--   1.  global_segment_efforts has no INSERT, UPDATE or DELETE policy.
--   2.  anon and authenticated hold no INSERT, UPDATE or DELETE on it.
--   3.  The client-bounds trigger and its function are gone.
--   4.  The owner cannot insert an effort on their own run.
--   5.  The owner cannot delete their own effort.
--   6.  anon cannot insert an effort.
--   7.  The refused writes changed nothing.
--   8.  record_segment_match, called by the service role, records a pass.
--   9.  The effort it wrote carries the pass's time and server_matched_at.
--  10.  The effort on a segment the pass did not score is left alone.

begin;
select plan(10);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('e5250000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'gsow@gsow.local', '', now(), now());

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('e5251111-0000-0000-0000-000000000001', 'GSOW Hill',
   '[{"lat":38.0,"lng":-77.0},{"lat":38.0036,"lng":-77.0}]', 400, true),
  ('e5251111-0000-0000-0000-000000000002', 'GSOW Flat',
   '[{"lat":38.0,"lng":-77.001},{"lat":38.0036,"lng":-77.001}]', 400, true);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, track_url)
values ('e5252222-0000-0000-0000-000000000001', 'e5250000-0000-0000-0000-000000000001',
        '2027-06-01 08:00:00+00', 5000, 1800, 'app', 'run', '{"activity_type":"run"}', true,
        'e5250000-0000-0000-0000-000000000001/e5252222-0000-0000-0000-000000000001.json.gz');
insert into storage.objects (bucket_id, name, version, metadata)
values ('runs', 'e5250000-0000-0000-0000-000000000001/e5252222-0000-0000-0000-000000000001.json.gz',
        'v1', '{"eTag":"etag-v1"}');

-- An effort a server pass wrote earlier, on the second segment.
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by)
values ('e5251111-0000-0000-0000-000000000002', 'e5252222-0000-0000-0000-000000000001',
        'e5250000-0000-0000-0000-000000000001', 130, '2027-06-01 08:10:00+00', 'gate');

-- 1.
select is(
  (select count(*)::int from pg_policy
    where polrelid = 'public.global_segment_efforts'::regclass and polcmd in ('a', 'w', 'd', '*')),
  0,
  'global_segment_efforts has no INSERT, UPDATE or DELETE policy'
);

-- 2.
select ok(
  not has_table_privilege('authenticated', 'public.global_segment_efforts', 'INSERT')
  and not has_table_privilege('authenticated', 'public.global_segment_efforts', 'UPDATE')
  and not has_table_privilege('authenticated', 'public.global_segment_efforts', 'DELETE')
  and not has_table_privilege('anon', 'public.global_segment_efforts', 'INSERT')
  and not has_table_privilege('anon', 'public.global_segment_efforts', 'UPDATE')
  and not has_table_privilege('anon', 'public.global_segment_efforts', 'DELETE'),
  'anon and authenticated hold no write privilege on global_segment_efforts'
);

-- 3.
select ok(
  not exists (select 1 from pg_trigger
               where tgrelid = 'public.global_segment_efforts'::regclass
                 and tgname = 'global_segment_efforts_client_bounds')
  and to_regprocedure('private.global_segment_effort_client_bounds()') is null,
  'the client-bounds trigger and its function are gone'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e5250000-0000-0000-0000-000000000001","role":"authenticated"}';

-- 4.
select throws_ok(
  $$ insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by)
     values ('e5251111-0000-0000-0000-000000000001', 'e5252222-0000-0000-0000-000000000001',
             'e5250000-0000-0000-0000-000000000001', 95, '2027-06-01 08:05:00+00', 'gate') $$,
  '42501', null,
  'the owner cannot insert an effort on their own run'
);

-- 5.
select throws_ok(
  $$ delete from global_segment_efforts where run_id = 'e5252222-0000-0000-0000-000000000001' $$,
  '42501', null,
  'the owner cannot delete their own effort'
);

reset role;
set local role anon;
set local "request.jwt.claims" = '';

-- 6.
select throws_ok(
  $$ insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by)
     values ('e5251111-0000-0000-0000-000000000001', 'e5252222-0000-0000-0000-000000000001',
             'e5250000-0000-0000-0000-000000000001', 1, '2027-06-01 08:05:00+00', 'gate') $$,
  '42501', null,
  'anon cannot insert an effort'
);

reset role;

-- 7.
select results_eq(
  $$ select global_segment_id::text, time_seconds from global_segment_efforts
      where run_id = 'e5252222-0000-0000-0000-000000000001' $$,
  $$ values ('e5251111-0000-0000-0000-000000000002', 130::numeric) $$,
  'the refused writes changed nothing'
);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';

-- 8.
select is(
  record_segment_match('e5252222-0000-0000-0000-000000000001', 'v1', 38.0, -77.0, 38.0036, -77.0,
    array['e5251111-0000-0000-0000-000000000001']::uuid[],
    '[{"global_segment_id":"e5251111-0000-0000-0000-000000000001","time_seconds":96.5,"started_at":"2027-06-01T08:05:00Z","matched_by":"gate"}]'::jsonb),
  'recorded',
  'record_segment_match, called by the service role, records the pass'
);

reset role;
set local "request.jwt.claims" = '';

-- 9.
select results_eq(
  $$ select time_seconds, matched_by, server_matched_at is not null
       from global_segment_efforts
      where run_id = 'e5252222-0000-0000-0000-000000000001'
        and global_segment_id = 'e5251111-0000-0000-0000-000000000001' $$,
  $$ values (96.5::numeric, 'gate'::text, true) $$,
  'the server-written effort carries the pass''s time and server_matched_at'
);

-- 10.
select results_eq(
  $$ select global_segment_id::text from global_segment_efforts
      where run_id = 'e5252222-0000-0000-0000-000000000001'
      order by global_segment_id $$,
  $$ values ('e5251111-0000-0000-0000-000000000001'), ('e5251111-0000-0000-0000-000000000002') $$,
  'the pass leaves the effort on a segment it did not score'
);

select * from finish();
rollback;
