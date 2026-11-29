-- Pins migration 20280108111455_catalogue_effort_rescore.sql (issue #1455,
-- decisions § 2621): private.requeue_catalogue_effort_rescore queues one
-- segment_match job for every run with a track that holds a catalogue effort,
-- writes nothing on its default dry run, counts what a live run would queue,
-- reaches no API role, and is called by nothing in the database (the live run
-- is an owner-approved ops task, docs/ops/catalogue_effort_rescore.md).
--
-- seed.sql holds catalogue efforts too, so the counts here are measured as
-- the change from a baseline taken before the fixtures.

begin;
select plan(16);

create temp table rescore_baseline on commit drop as
  select private.requeue_catalogue_effort_rescore() as would_queue;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('5e000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'rescore-owner@sm.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('5e000000-0000-0000-0000-0000000000a1', 'Rescore Owner');
select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('5e5e0000-0000-0000-0000-0000000000d1', 'Rescore One',
   '[{"lat":37.500,"lng":-77.500},{"lat":37.504,"lng":-77.500}]', 445, true),
  ('5e5e0000-0000-0000-0000-0000000000d2', 'Rescore Two',
   '[{"lat":37.510,"lng":-77.500},{"lat":37.514,"lng":-77.500}]', 445, true);

-- r1: a track and two efforts (one job, not two)
-- r2: a track and no effort
-- r3: an effort and no track (the job could score nothing)
-- r4: a track, an effort and a segment_match job already queued
-- r5: a track and one effort
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url)
values
  ('5f000000-0000-0000-0000-000000000001', '5e000000-0000-0000-0000-0000000000a1',
   '2026-09-01 09:00:00+00', 5000, 1800, 'app', 'cycle',
   '5e000000-0000-0000-0000-0000000000a1/5f000000-0000-0000-0000-000000000001.json.gz'),
  ('5f000000-0000-0000-0000-000000000002', '5e000000-0000-0000-0000-0000000000a1',
   '2026-09-02 09:00:00+00', 5000, 1800, 'app', 'run',
   '5e000000-0000-0000-0000-0000000000a1/5f000000-0000-0000-0000-000000000002.json.gz'),
  ('5f000000-0000-0000-0000-000000000003', '5e000000-0000-0000-0000-0000000000a1',
   '2026-09-03 09:00:00+00', 5000, 1800, 'app', 'run', null),
  ('5f000000-0000-0000-0000-000000000004', '5e000000-0000-0000-0000-0000000000a1',
   '2026-09-04 09:00:00+00', 5000, 1800, 'app', 'run',
   '5e000000-0000-0000-0000-0000000000a1/5f000000-0000-0000-0000-000000000004.json.gz'),
  ('5f000000-0000-0000-0000-000000000005', '5e000000-0000-0000-0000-0000000000a1',
   '2026-09-05 09:00:00+00', 5000, 1800, 'app', 'run',
   '5e000000-0000-0000-0000-0000000000a1/5f000000-0000-0000-0000-000000000005.json.gz');

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
values
  ('5e5e0000-0000-0000-0000-0000000000d1', '5f000000-0000-0000-0000-000000000001',
   '5e000000-0000-0000-0000-0000000000a1', 120, '2026-09-01 09:05:00+00'),
  ('5e5e0000-0000-0000-0000-0000000000d2', '5f000000-0000-0000-0000-000000000001',
   '5e000000-0000-0000-0000-0000000000a1', 130, '2026-09-01 09:10:00+00'),
  ('5e5e0000-0000-0000-0000-0000000000d1', '5f000000-0000-0000-0000-000000000003',
   '5e000000-0000-0000-0000-0000000000a1', 140, '2026-09-03 09:05:00+00'),
  ('5e5e0000-0000-0000-0000-0000000000d1', '5f000000-0000-0000-0000-000000000004',
   '5e000000-0000-0000-0000-0000000000a1', 150, '2026-09-04 09:05:00+00'),
  ('5e5e0000-0000-0000-0000-0000000000d2', '5f000000-0000-0000-0000-000000000005',
   '5e000000-0000-0000-0000-0000000000a1', 160, '2026-09-05 09:10:00+00');

-- Every first scoring pass ran; r4 has a re-score queued since.
update jobs set status = 'done'
 where kind = 'segment_match' and payload ->> 'run_id' like '5f000000-%';
insert into jobs (kind, payload)
values ('segment_match', jsonb_build_object('run_id', '5f000000-0000-0000-0000-000000000004'));

select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued' and payload ->> 'run_id' like '5f000000-%'),
  1, 'the fixture starts with only r4''s job queued');

create temp table jobs_before on commit drop as select count(*) as n from jobs;

select is(
  private.requeue_catalogue_effort_rescore(),
  (select would_queue from rescore_baseline) + 2,
  'the dry run counts r1 and r5: a run with a track and an effort, once per run, not one with a job queued, none without a track or an effort');
select is(
  private.requeue_catalogue_effort_rescore(false, 1),
  (select would_queue from rescore_baseline) + 2,
  'the same count when every batch holds one run');
select is(
  (select count(*) from jobs), (select n from jobs_before),
  'the dry run writes no job');

create temp table would_queue on commit drop as
  select private.requeue_catalogue_effort_rescore() as n;

select is(
  private.requeue_catalogue_effort_rescore(true, 2),
  (select n from would_queue),
  'a live run queues exactly what the dry run counted');
select is(
  (select count(*) from jobs) - (select n from jobs_before),
  (select n from would_queue),
  'and that many rows land in jobs');

select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' = '5f000000-0000-0000-0000-000000000001'),
  1, 'a run with two efforts gets one segment_match job');
select is(
  (select payload from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' = '5f000000-0000-0000-0000-000000000005'),
  jsonb_build_object('run_id', '5f000000-0000-0000-0000-000000000005'),
  'with the payload the triggers queue');
select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' = '5f000000-0000-0000-0000-000000000004'),
  1, 'a run whose job is already queued is not queued twice');
select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' in ('5f000000-0000-0000-0000-000000000002',
                                   '5f000000-0000-0000-0000-000000000003')),
  0, 'no job for a run without an effort or without a track');

select is(
  private.requeue_catalogue_effort_rescore(true),
  0::bigint, 'a second live run while the jobs wait queues nothing');
select is(
  private.requeue_catalogue_effort_rescore(),
  0::bigint, 'and the dry run then counts nothing');

select throws_ok(
  $$ select private.requeue_catalogue_effort_rescore(false, 0) $$,
  '22023', null, 'a batch size below 1 is refused');

select ok(
  not has_function_privilege('anon', 'private.requeue_catalogue_effort_rescore(boolean, int)', 'execute')
  and not has_function_privilege('authenticated', 'private.requeue_catalogue_effort_rescore(boolean, int)', 'execute')
  and not has_function_privilege('service_role', 'private.requeue_catalogue_effort_rescore(boolean, int)', 'execute'),
  'no API role can run the re-score; only an operator connected as the owner can');

select ok(
  exists (select 1 from pg_proc p
           where p.oid = 'private.requeue_catalogue_effort_rescore(boolean, int)'::regprocedure
             and 'search_path=""' = any (p.proconfig)),
  'its search_path is pinned empty');

select ok(
  not exists (select 1 from pg_proc p
               where p.prosrc ~ 'requeue_catalogue_effort_rescore\s*\('
                 and p.proname <> 'requeue_catalogue_effort_rescore')
  and not exists (select 1 from cron.job where command ~ 'requeue_catalogue_effort_rescore'),
  'nothing in the database calls the re-score: no function body, trigger or cron job');

select * from finish();
rollback;
