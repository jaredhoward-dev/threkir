-- Pins 20280329100000 (issue #1684 P3.1, decisions § 3160): the record of
-- deleted runs a phone reads to drop its own copies.
--
--   1. Every way a run is deleted writes one row per run: the runner's own
--      delete, a bulk delete, the Strava repair that moves rows out of runs.
--   2. The runner reads only their own rows and writes none.
--   3. The run coming back under the same id clears it, whichever way it comes
--      back; another runner's run never does.
--   4. Kept 365 days, purged daily.
--   5. Account deletion takes the rows, and its own cascade adds none.
begin;
select plan(24);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('4f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@deletions.local', '', now(), now()),
  ('4f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@deletions.local', '', now(), now());
select tests.confirm_consent();

create or replace function pg_temp.add_run(p_user text, p_run text, p_source text default 'app', p_meta jsonb default '{"activity_type":"run"}')
returns void language sql as $$
  insert into public.runs (id, user_id, started_at, distance_m, duration_s, source, external_id, metadata)
  values (p_run::uuid, p_user::uuid, '2026-03-05 14:00+00', 5000, 1800, p_source,
          case when p_source = 'strava' then 'strava:' || p_run end, p_meta);
$$;

select pg_temp.add_run('4f000000-0000-4000-8000-0000000000a1', '4f000000-0000-4000-8000-00000000000' || n) from generate_series(1, 5) n;
select pg_temp.add_run('4f000000-0000-4000-8000-0000000000b2', '4f000000-0000-4000-8000-000000000011');
select pg_temp.add_run('4f000000-0000-4000-8000-0000000000b2', '4f000000-0000-4000-8000-000000000012');

select is((select count(*)::int from run_deletions where user_id::text like '4f000000-%'), 0, 'adding runs records nothing');

-- ── 1 and 2. The runner's own deletes, and who reads the record ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"4f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

delete from runs where id = '4f000000-0000-4000-8000-000000000001';
select is((select array_agg(run_id) from run_deletions), array['4f000000-0000-4000-8000-000000000001']::uuid[],
  'a runner''s own delete is recorded');
delete from runs where id = '4f000000-0000-4000-8000-000000000011';
select is((select count(*)::int from run_deletions), 1, 'a delete RLS refuses records nothing');
delete from runs where id in ('4f000000-0000-4000-8000-000000000002', '4f000000-0000-4000-8000-000000000003');
select is((select count(*)::int from run_deletions), 3, 'a bulk delete records each run');
select throws_ok(
  $$ insert into run_deletions (user_id, run_id) values ('4f000000-0000-4000-8000-0000000000a1', gen_random_uuid()) $$,
  '42501', null, 'no client inserts');
select throws_ok($$ update run_deletions set deleted_at = now() $$, '42501', null, 'or updates');
select throws_ok($$ delete from run_deletions $$, '42501', null, 'or deletes');

set local "request.jwt.claims" = '{"sub":"4f000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is((select count(*)::int from run_deletions), 0, 'another runner sees none of it');

set local role anon;
select throws_ok($$ select count(*) from run_deletions $$, '42501', null, 'a signed-out reader is refused');
reset role;
set local "request.jwt.claims" = '{}';

select ok(
  (select bool_and(d.deleted_at > now()) from run_deletions d where d.user_id = '4f000000-0000-4000-8000-0000000000a1'),
  'the stamp is the moment of the delete, not the start of its transaction');

-- ── The Strava repair ──
select pg_temp.add_run('4f000000-0000-4000-8000-0000000000a1', '4f000000-0000-4000-8000-000000000021', 'strava',
  '{"activity_type":"run","imported_from":"strava","strava_activity_type":"Ride"}');
select private.hold_misfiled_strava_activities(true);
select ok(exists (select 1 from run_deletions where run_id = '4f000000-0000-4000-8000-000000000021'),
  'an activity the repair moves out of runs is recorded');
select private.restore_held_strava_activities('4f000000-0000-4000-8000-0000000000a1');
select ok(exists (select 1 from runs where id = '4f000000-0000-4000-8000-000000000021'), 'put back, it is a run again');
select ok(not exists (select 1 from run_deletions where run_id = '4f000000-0000-4000-8000-000000000021'),
  'and no longer recorded as deleted');

-- ── 3. The same id again ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"4f000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata)
values ('4f000000-0000-4000-8000-000000000001', '4f000000-0000-4000-8000-0000000000b2', '2026-03-05 14:00+00', 5000, 1800, 'app', '{"activity_type":"run"}');
reset role;
select ok(exists (select 1 from run_deletions
   where user_id = '4f000000-0000-4000-8000-0000000000a1' and run_id = '4f000000-0000-4000-8000-000000000001'),
  'another runner''s run under the id does not clear the record');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"4f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata)
values ('4f000000-0000-4000-8000-000000000002', '4f000000-0000-4000-8000-0000000000a1', '2026-03-05 14:00+00', 5000, 1800, 'app', '{"activity_type":"run"}')
on conflict (id) do update set distance_m = excluded.distance_m;
select ok(not exists (select 1 from run_deletions where run_id = '4f000000-0000-4000-8000-000000000002'),
  'an upsert that brings the run back clears it');
delete from runs where id = '4f000000-0000-4000-8000-000000000002';
select ok(exists (select 1 from run_deletions where run_id = '4f000000-0000-4000-8000-000000000002'),
  'and deleting it again records it again');
reset role;
set local "request.jwt.claims" = '{}';

-- ── 4. Kept a year ──
insert into run_deletions (user_id, run_id, deleted_at) values
  ('4f000000-0000-4000-8000-0000000000a1', '4f000000-0000-4000-8000-000000000364', now() - interval '364 days'),
  ('4f000000-0000-4000-8000-0000000000a1', '4f000000-0000-4000-8000-000000000366', now() - interval '366 days');
select is(private.purge_stale_run_deletions(), 1, 'the purge takes the record past 365 days');
select ok(exists (select 1 from run_deletions where run_id = '4f000000-0000-4000-8000-000000000364'), 'and keeps the one from day 364');
select is((select command from cron.job where jobname = 'purge-stale-run-deletions'),
  'select private.purge_stale_run_deletions()', 'on its own schedule');
select ok(
  not has_function_privilege('authenticated', 'private.purge_stale_run_deletions()', 'execute')
  and not has_function_privilege('authenticated', 'private.record_run_deletions()', 'execute')
  and not has_function_privilege('authenticated', 'private.clear_run_deletions()', 'execute')
  and not has_function_privilege('anon', 'private.purge_stale_run_deletions()', 'execute'),
  'no client role runs the functions');
select ok(not has_table_privilege('mcp_connector', 'public.run_deletions', 'select'), 'the connector does not read it');

-- ── 5. Account deletion ──
select ok((select count(*) from runs where user_id = '4f000000-0000-4000-8000-0000000000a1') > 0,
  'the account still has runs for the cascade to delete');
select lives_ok($$ delete from auth.users where id = '4f000000-0000-4000-8000-0000000000a1' $$,
  'the account deletes, though its runs'' record would point at nobody');
select is((select count(*)::int from run_deletions where user_id = '4f000000-0000-4000-8000-0000000000a1'), 0,
  'and leaves nothing behind');

select * from finish();
rollback;
