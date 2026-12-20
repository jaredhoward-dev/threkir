-- runs.elevation_gain_m filled from the stored track (migrations
-- 20280303100000-20280303100300, decisions § 3107).
--
-- Pinned: a run that lands with a track and no climb queues one run_climb job,
-- whether the track comes with the row or later, and a run with a climb, no
-- track or still in progress queues none; record_run_climb fills only a null,
-- only for the Storage version of the track it was computed from, and awards a
-- climb challenge the figure completes, ended or not, once; a null sent over a
-- stored climb is kept out while the run has its track; a track uploaded again
-- at the same path clears the climb and queues it, so neither an older client's
-- null nor a job that read the old bytes can keep the old figure; the backfill
-- holds one queued page; a row that names its track before the upload is
-- found by the id in the path; a rewrite the heart-rate erase declared keeps
-- the climb, and a declaration for other bytes does not; no client role may
-- call these functions.

begin;

select plan(40);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000c1000001', 'authenticated', 'authenticated', 'owner@cl.local', '', now(), now());

insert into user_profiles (id, display_name)
values ('00000000-0000-0000-0000-0000c1000001', 'Owner') on conflict (id) do nothing;

create or replace function pg_temp.climb_jobs(p_run uuid)
returns bigint language sql as $$
  select count(*) from jobs
   where kind = 'run_climb' and (payload ->> 'run_id')::uuid = p_run;
$$;

create or replace function pg_temp.climb(p_run uuid)
returns numeric language sql as $$
  select elevation_gain_m from runs where id = p_run;
$$;

-- The tracks are in Storage before their rows, as the phone uploads them.
insert into storage.objects (bucket_id, name, version) values
  ('runs', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz', 'v1'),
  ('runs', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000003.json.gz', 'v1'),
  ('runs', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000004.json.gz', 'v1');

-- ── what queues a job ────────────────────────────────────────────────────

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, elevation_gain_m, metadata) values
  ('c1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001',
   '2026-06-08 09:00:00+00', 5000, 1800, 'app', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz', null, '{"activity_type":"run"}'),
  ('c1000000-0000-4000-8000-000000000002', '00000000-0000-0000-0000-0000c1000001',
   '2026-06-09 09:00:00+00', 5000, 1800, 'watch', null, null, '{"activity_type":"run"}'),
  ('c1000000-0000-4000-8000-000000000003', '00000000-0000-0000-0000-0000c1000001',
   '2026-06-10 09:00:00+00', 5000, 1800, 'app', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000003.json.gz', 0, '{"activity_type":"run"}'),
  ('c1000000-0000-4000-8000-000000000004', '00000000-0000-0000-0000-0000c1000001',
   '2026-06-11 09:00:00+00', 5000, 1800, 'app', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000004.json.gz', null, '{"activity_type":"run","in_progress":true}');

select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000001'), 1::bigint,
  'a run with a track and no climb queues one job');
select is(
  (select payload from jobs where kind = 'run_climb'
      and (payload ->> 'run_id')::uuid = 'c1000000-0000-4000-8000-000000000001'),
  jsonb_build_object('run_id', 'c1000000-0000-4000-8000-000000000001',
                     'user_id', '00000000-0000-0000-0000-0000c1000001'),
  'the job names the run and its owner');
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000002'), 0::bigint,
  'a run with no track queues none');
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000003'), 0::bigint,
  'a flat run that sent 0 is known, so it queues none');
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000004'), 0::bigint,
  'a run in progress queues none');

update runs set track_url = '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000002.json.gz' where id = 'c1000000-0000-4000-8000-000000000002';
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000002'), 1::bigint,
  'a track that lands after its row queues the job');

update runs set metadata = '{"activity_type":"run"}' where id = 'c1000000-0000-4000-8000-000000000004';
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000004'), 1::bigint,
  'finishing the run queues it');

delete from jobs where kind = 'run_climb';
update runs set track_url = track_url, duration_s = 1801
 where id = 'c1000000-0000-4000-8000-000000000001';
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000001'), 0::bigint,
  'a later write that keeps the track queues nothing');

-- ── what the worker may write ────────────────────────────────────────────

-- The goal ended long ago; only run 1's climb reaches it.
insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public) values
  ('c1c1c1c1-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001',
   'Climb', 'vert', 'individual', 200, '2026-06-01 00:00:00+00', '2026-06-30 00:00:00+00', true);
insert into challenge_participants (challenge_id, user_id) values
  ('c1c1c1c1-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001');

set local role service_role;

select is(public.record_run_climb('c1000000-0000-4000-8000-000000000001', 'c1/other.json.gz', 'v1', 250), false,
  'a climb computed from another track is refused');
select is(public.record_run_climb('c1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz', 'v1', null), false,
  'an unknown climb writes nothing');
select is(public.record_run_climb('c1000000-0000-4000-8000-000000000003', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000003.json.gz', 'v1', 250), false,
  'a stored 0 is never overwritten');
select is(public.record_run_climb('c1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz', 'v1', 250), true,
  'a null is filled');
select is(public.record_run_climb('c1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz', 'v1', 999), false,
  'and only once');

reset role;

select is(pg_temp.climb('c1000000-0000-4000-8000-000000000001'), 250::numeric, 'the first figure stands');
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000003'), 0::numeric, 'the stored 0 stands');
select is(
  (select final_value from challenge_badges
    where challenge_id = 'c1c1c1c1-0000-4000-8000-000000000001'
      and user_id = '00000000-0000-0000-0000-0000c1000001'),
  250::numeric,
  'the climb challenge it completes is awarded, though it has ended');
select is(
  (select count(*) from notifications
    where kind = 'challenge_complete' and challenge_id = 'c1c1c1c1-0000-4000-8000-000000000001'),
  1::bigint,
  'with one notification');

-- ── an older client's null ───────────────────────────────────────────────

update runs set elevation_gain_m = null, duration_s = 1900
 where id = 'c1000000-0000-4000-8000-000000000001';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000001'), 250::numeric,
  'a null over a stored climb is kept out');
select is(
  (select duration_s from runs where id = 'c1000000-0000-4000-8000-000000000001'), 1900,
  'and the rest of that write lands');
insert into runs (id, user_id, started_at, distance_m, duration_s, source, elevation_gain_m, metadata) values
  ('c1000000-0000-4000-8000-000000000005', '00000000-0000-0000-0000-0000c1000001',
   '2026-07-12 09:00:00+00', 5000, 1800, 'app', 120, '{"activity_type":"run","manual_entry":true}');
update runs set elevation_gain_m = null where id = 'c1000000-0000-4000-8000-000000000005';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000005'), null::numeric,
  'a run with no track can still have its climb cleared');

-- ── the track uploaded again at the same path ───────────────────────────

delete from jobs where kind = 'run_climb';
update storage.objects set version = 'v2' where bucket_id = 'runs' and name = '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000001'), null::numeric,
  'a new version of the track clears the climb of the old bytes');
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000001'), 1::bigint,
  'and queues the job for the new ones');
update runs set elevation_gain_m = null, duration_s = 1950
 where id = 'c1000000-0000-4000-8000-000000000001';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000001'), null::numeric,
  'an older client''s null after the rewrite does not bring the old figure back');
set local role service_role;
select is(public.record_run_climb('c1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz', 'v1', 250), false,
  'a job that read the old bytes cannot store their figure');
select is(public.record_run_climb('c1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz', 'v2', 310), true,
  'the figure for the stored bytes lands');
reset role;
update storage.objects set metadata = '{"cacheControl":"max-age=60"}' where bucket_id = 'runs' and name = '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000001.json.gz';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000001'), 310::numeric,
  'a write to the object that is not a new upload keeps the climb');
update storage.objects set version = 'v2' where bucket_id = 'runs' and name = '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000003.json.gz';
update runs set elevation_gain_m = 12 where id = 'c1000000-0000-4000-8000-000000000003';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000003'), 12::numeric,
  'a client that sends its own figure with the re-upload keeps it');

-- ── a row that names its track before the upload ────────────────────────

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, elevation_gain_m, metadata) values
  ('c1000000-0000-4000-8000-000000000006', '00000000-0000-0000-0000-0000c1000001',
   '2026-07-13 09:00:00+00', 5000, 1800, 'app', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000006.json.gz', 40, '{"activity_type":"run"}');
delete from jobs where kind = 'run_climb';
insert into storage.objects (bucket_id, name, version) values ('runs', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000006.json.gz', 'v1');
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000006'), null::numeric,
  'an upload under a path the row already names clears the climb it carried');
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000006'), 1::bigint,
  'and queues the job for the uploaded bytes');
insert into storage.objects (bucket_id, name, version) values
  ('runs', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000006.hr.json.gz', 'h1'),
  ('runs', '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000009.json.gz', 'x1');
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000006'), 1::bigint,
  'a sidecar beside the track, and a track no run names, queue nothing');

-- ── a rewrite that keeps every altitude sample ──────────────────────────

delete from jobs where kind = 'run_climb';
set local role service_role;
select lives_ok(
  $$ select public.mark_run_track_same_samples('c1000000-0000-4000-8000-000000000003', 'v2') $$,
  'the heart-rate erase declares its rewrite of the version it read');
reset role;
update storage.objects set version = 'v3' where bucket_id = 'runs' and name = '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000003.json.gz';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000003'), 12::numeric,
  'a declared rewrite keeps the climb');
select is(pg_temp.climb_jobs('c1000000-0000-4000-8000-000000000003'), 0::bigint,
  'and queues nothing');
select is((select count(*) from private.run_track_same_samples
            where run_id = 'c1000000-0000-4000-8000-000000000003'), 0::bigint,
  'the declaration is spent by that upload');
set local role service_role;
select public.mark_run_track_same_samples('c1000000-0000-4000-8000-000000000003', 'v1');
reset role;
update storage.objects set version = 'v4' where bucket_id = 'runs' and name = '00000000-0000-0000-0000-0000c1000001/c1000000-0000-4000-8000-000000000003.json.gz';
select is(pg_temp.climb('c1000000-0000-4000-8000-000000000003'), null::numeric,
  'a declaration naming bytes already replaced does not keep the climb');

-- ── the backfill ─────────────────────────────────────────────────────────

set local role service_role;
select is(public.enqueue_run_climb_backfill(), true, 'the backfill queues its first page');
select is(public.enqueue_run_climb_backfill('c1000000-0000-4000-8000-000000000001'), false,
  'a second page is not queued beside it');
reset role;

-- ── who may call them ────────────────────────────────────────────────────

select ok(
  not has_function_privilege('authenticated', 'public.record_run_climb(uuid, text, text, numeric)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.record_run_climb(uuid, text, text, numeric)', 'EXECUTE'),
  'no client role may write a climb');
select ok(
  not has_function_privilege('authenticated', 'public.mark_run_track_same_samples(uuid, text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.mark_run_track_same_samples(uuid, text)', 'EXECUTE'),
  'no client role may declare a rewrite');
select ok(
  not has_function_privilege('authenticated', 'public.enqueue_run_climb_backfill(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.enqueue_run_climb_backfill(uuid)', 'EXECUTE'),
  'no client role may start the backfill');

select * from finish();

rollback;
