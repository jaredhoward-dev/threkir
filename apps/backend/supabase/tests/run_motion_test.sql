-- run_motion: moving time and splits stored from the track (migrations
-- 20280320100000-20280320100410, decisions § 3123).
--
-- Pinned: a finished run with a track queues one run_motion job, whether the
-- track comes with the row, lands later or the run finishes; a run with no
-- track or still in progress queues none; record_run_motion stores only for
-- the Storage version the figures came from, replaces older bytes' figures,
-- keeps null moving time null, and refuses a split that is not the four
-- stored keys; a track uploaded again, or a change to the distance a
-- recorder's splits are scaled to (decisions § 3262), queues the job and hides
-- the stored figures from the connector until they are recomputed; mcp_run_motion
-- answers only the token's own runs, never a left-out source; the backfill
-- holds one queued page; deleting the run deletes its row; no client role may
-- call the worker's functions, and the owner can read only their own rows.

begin;

select plan(33);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000007a1', 'authenticated', 'authenticated', 'a@motion.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000007b2', 'authenticated', 'authenticated', 'b@motion.local', '', now(), now());

select tests.confirm_consent();

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000075a', '3f000000-0000-4000-8000-0000000007a1', now(), now());

create or replace function pg_temp.motion_jobs(p_run uuid)
returns bigint language sql as $$
  select count(*) from jobs
   where kind = 'run_motion' and (payload ->> 'run_id')::uuid = p_run;
$$;

create or replace function pg_temp.path(p_user text, p_run text)
returns text language sql as $$ select p_user || '/' || p_run || '.json.gz' $$;

insert into storage.objects (bucket_id, name, version) values
  ('runs', pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v1'),
  ('runs', pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c3'), 'v1'),
  ('runs', pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c4'), 'v1'),
  ('runs', pg_temp.path('3f000000-0000-4000-8000-0000000007b2', '3f000000-0000-4000-8000-0000000007d1'), 'v1');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, metadata) values
  ('3f000000-0000-4000-8000-0000000007c1', '3f000000-0000-4000-8000-0000000007a1', '2026-03-05 14:00+00', 5000, 1800, 'app',
   pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), '{"activity_type":"run"}'),
  ('3f000000-0000-4000-8000-0000000007c2', '3f000000-0000-4000-8000-0000000007a1', '2026-03-06 14:00+00', 5000, 1800, 'app',
   null, '{"activity_type":"run"}'),
  ('3f000000-0000-4000-8000-0000000007c3', '3f000000-0000-4000-8000-0000000007a1', '2026-03-07 14:00+00', 5000, 1800, 'garmin',
   pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c3'), '{"activity_type":"run"}'),
  ('3f000000-0000-4000-8000-0000000007c4', '3f000000-0000-4000-8000-0000000007a1', '2026-03-08 14:00+00', 5000, 1800, 'app',
   pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c4'), '{"activity_type":"run","in_progress":true}'),
  ('3f000000-0000-4000-8000-0000000007d1', '3f000000-0000-4000-8000-0000000007b2', '2026-03-05 14:00+00', 5000, 1800, 'app',
   pg_temp.path('3f000000-0000-4000-8000-0000000007b2', '3f000000-0000-4000-8000-0000000007d1'), '{"activity_type":"run"}');

-- ── what queues a job ────────────────────────────────────────────────────

select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c1'), 1::bigint,
  'a finished run with a track queues one job');
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c2'), 0::bigint,
  'a run with no track queues none');
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c4'), 0::bigint,
  'a run in progress queues none');

update runs set track_url = pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c2')
 where id = '3f000000-0000-4000-8000-0000000007c2';
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c2'), 1::bigint,
  'a track that lands after its row queues the job');

update runs set metadata = '{"activity_type":"run"}' where id = '3f000000-0000-4000-8000-0000000007c4';
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c4'), 1::bigint,
  'finishing the run queues it');

delete from jobs where kind = 'run_motion';
update runs set duration_s = 1801 where id = '3f000000-0000-4000-8000-0000000007c1';
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c1'), 0::bigint,
  'a later write that keeps the track queues nothing');

-- ── what the worker may write ────────────────────────────────────────────

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v0', 5000,
    1700, '[]'::jsonb, '[]'::jsonb), false,
  'figures from bytes that are no longer the track are refused');

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v1', 5000,
    1700, '[{"n":1,"distance_m":1000,"pace_s_per_km":300,"elevation_m":null,"avg_bpm":150}]'::jsonb, '[]'::jsonb), false,
  'a split carrying any key past the four stored ones is refused');

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v1', 5000,
    -1, '[]'::jsonb, '[]'::jsonb), false,
  'a negative moving time is refused');

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v1', 5000,
    1700, '[{"n":1,"distance_m":1000,"pace_s_per_km":300,"avg_bpm":150}, [1]]'::jsonb, '[]'::jsonb), false,
  'a split with another key in place of one of the four, or a split that is not an object, is refused');

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v1', 5000,
    1700, '[{"n":1,"distance_m":1000,"pace_s_per_km":300,"elevation_m":4}]'::jsonb,
    '[{"n":1,"distance_m":1609,"pace_s_per_km":301,"elevation_m":null}]'::jsonb), true,
  'the current bytes'' figures are stored');
select is((select moving_time_s from run_motion where run_id = '3f000000-0000-4000-8000-0000000007c1'), 1700,
  'moving time is stored');

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c2',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c2'), 'v1', 5000,
    null, '[]'::jsonb, '[]'::jsonb), false,
  'a run whose track object is missing stores nothing');

insert into storage.objects (bucket_id, name, version) values
  ('runs', pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c2'), 'v1');
select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c2',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c2'), 'v1', 5000,
    null, '[]'::jsonb, '[]'::jsonb), true,
  'a track with no timestamps stores its row');
select ok((select moving_time_s is null from run_motion where run_id = '3f000000-0000-4000-8000-0000000007c2'),
  'an unknown moving time stays null, not 0');

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007d1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007b2', '3f000000-0000-4000-8000-0000000007d1'), 'v1', 5000,
    900, '[]'::jsonb, '[]'::jsonb), true,
  'the other runner''s run is stored too');

-- ── a track uploaded again ───────────────────────────────────────────────

delete from jobs where kind = 'run_motion';
update storage.objects set version = 'v2'
 where bucket_id = 'runs'
   and name = pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1');
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c1'), 1::bigint,
  'a track uploaded again queues the job');

-- ── the connector's read ─────────────────────────────────────────────────

grant usage on schema extensions to mcp_connector;
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000007a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000075a","client_id":"c1"}';

select is(
  (select count(*) from public.mcp_run_motion(array[
     '3f000000-0000-4000-8000-0000000007c1', '3f000000-0000-4000-8000-0000000007c2',
     '3f000000-0000-4000-8000-0000000007d1']::uuid[])),
  1::bigint,
  'the connector reads only its own runs'' current figures: not the rewritten track''s, not another runner''s');
select is(
  (select moving_time_s from public.mcp_run_motion(array['3f000000-0000-4000-8000-0000000007c2']::uuid[])),
  null::integer,
  'a null moving time reaches the connector as null');

reset role;
select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v2', 5000,
    1650, '[]'::jsonb, '[]'::jsonb), true,
  'the new bytes'' figures replace the old ones');
-- A left-out source stored by the worker stays out of the connector's reply.
insert into run_motion (run_id, user_id, track_url, track_version, moving_time_s)
values ('3f000000-0000-4000-8000-0000000007c3', '3f000000-0000-4000-8000-0000000007a1',
        pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c3'), 'v1', 1500);

set local role mcp_connector;
select is(
  (select array_agg(run_id order by run_id) from public.mcp_run_motion(array[
     '3f000000-0000-4000-8000-0000000007c1', '3f000000-0000-4000-8000-0000000007c3']::uuid[])),
  array['3f000000-0000-4000-8000-0000000007c1']::uuid[],
  'recomputed figures are read again, and a Garmin run''s never are');
reset role;

-- ── a recorder's distance changes ────────────────────────────────────────

delete from jobs where kind = 'run_motion';
update runs set distance_m = 5040 where id = '3f000000-0000-4000-8000-0000000007c1';
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c1'), 1::bigint,
  'a recompute of a recorder''s distance queues the job');

set local role mcp_connector;
select is(
  (select array_agg(run_id) from public.mcp_run_motion(array[
     '3f000000-0000-4000-8000-0000000007c1', '3f000000-0000-4000-8000-0000000007c2']::uuid[])),
  array['3f000000-0000-4000-8000-0000000007c2']::uuid[],
  'splits scaled to the old distance are no longer read, another run''s still are');
reset role;

select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v2', 5000,
    1650, '[]'::jsonb, '[]'::jsonb), false,
  'figures scaled to a distance the run no longer has are refused');
select is(public.record_run_motion('3f000000-0000-4000-8000-0000000007c1',
    pg_temp.path('3f000000-0000-4000-8000-0000000007a1', '3f000000-0000-4000-8000-0000000007c1'), 'v2', 5040,
    1650, '[]'::jsonb, '[]'::jsonb), true,
  'figures on the new distance are stored');

set local role mcp_connector;
select is(
  (select count(*) from public.mcp_run_motion(array['3f000000-0000-4000-8000-0000000007c1']::uuid[])),
  1::bigint,
  'and read again');
reset role;

delete from jobs where kind = 'run_motion';
update runs set distance_m = 5100 where id = '3f000000-0000-4000-8000-0000000007c3';
select is(pg_temp.motion_jobs('3f000000-0000-4000-8000-0000000007c3'), 0::bigint,
  'an import''s distance is not its split axis, so a change to it queues nothing');

update run_motion set axis_distance_m = null where run_id = '3f000000-0000-4000-8000-0000000007c1';
set local role mcp_connector;
select is(
  (select array_agg(run_id) from public.mcp_run_motion(array[
     '3f000000-0000-4000-8000-0000000007c1', '3f000000-0000-4000-8000-0000000007c2']::uuid[])),
  array['3f000000-0000-4000-8000-0000000007c2']::uuid[],
  'a recorder''s row that names no distance is not read, one that names its own is');
reset role;

-- ── backfill, deletion, grants ───────────────────────────────────────────

select is(public.enqueue_run_motion_backfill(), true, 'the backfill queues its first page');
select is(public.enqueue_run_motion_backfill(), false, 'the backfill holds one queued page');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000007b2","role":"authenticated"}';
select is((select array_agg(run_id) from run_motion), array['3f000000-0000-4000-8000-0000000007d1']::uuid[],
  'a runner reads their own figures and no one else''s');
reset role;
set local "request.jwt.claims" = '';

delete from runs where id = '3f000000-0000-4000-8000-0000000007d1';
select is((select count(*) from run_motion where run_id = '3f000000-0000-4000-8000-0000000007d1'), 0::bigint,
  'deleting the run deletes its figures');

select is(
  array(select f.sig from unnest(array[
      'public.record_run_motion(uuid, text, text, numeric, integer, jsonb, jsonb)',
      'public.enqueue_run_motion_backfill(uuid)']) f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')
       or has_function_privilege('mcp_connector', f.sig, 'execute')),
  array[]::text[],
  'no client role may call the worker''s functions');


select * from finish();
rollback;
