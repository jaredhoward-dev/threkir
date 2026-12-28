-- Pins 20280726500000_run_timing_pass_pending.sql (decisions § 3541): when a
-- timing pass counts as on its way, when a lost one stops counting, and that
-- nobody but the run's owner is told anything.

begin;
select plan(26);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('d4000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'pass-owner@rtp.local', '', now(), now()),
  ('d4000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'pass-other@rtp.local', '', now(), now());
insert into user_profiles (id, display_name)
values
  ('d4000000-0000-0000-0000-0000000000a1', 'Pass Owner'),
  ('d4000000-0000-0000-0000-0000000000b2', 'Pass Other');
select tests.confirm_consent();

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values
  ('d4100000-0000-0000-0000-000000000001', 'd4000000-0000-0000-0000-0000000000a1', 'Pass Own',
   '[{"lat":37.500,"lng":-77.500},{"lat":37.520,"lng":-77.500}]', 2224, false),
  ('d4100000-0000-0000-0000-000000000002', 'd4000000-0000-0000-0000-0000000000b2', 'Pass Public',
   '[{"lat":37.500,"lng":-77.500},{"lat":37.520,"lng":-77.500}]', 2224, true);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, is_public)
values
  ('d4300000-0000-0000-0000-000000000005', 'd4000000-0000-0000-0000-0000000000a1',
   '2026-09-01 09:00:00+00', 2200, 700, 'app', 'run',
   'd4000000-0000-0000-0000-0000000000a1/d4300000-0000-0000-0000-000000000005.json.gz', true),
  ('d4300000-0000-0000-0000-000000000006', 'd4000000-0000-0000-0000-0000000000a1',
   '2026-09-02 09:00:00+00', 2200, 700, 'app', 'run', null, false),
  ('d4300000-0000-0000-0000-000000000007', 'd4000000-0000-0000-0000-0000000000a1',
   '2026-09-03 09:00:00+00', 2200, 700, 'app', 'run',
   'd4000000-0000-0000-0000-0000000000a1/d4300000-0000-0000-0000-000000000007.json.gz', false);
insert into storage.objects (bucket_id, name, version) values
  ('runs', 'd4000000-0000-0000-0000-0000000000a1/d4300000-0000-0000-0000-000000000005.json.gz', 'v1');

create function pg_temp.seen_by(p_user text, p_run uuid) returns boolean language plpgsql as $$
declare v boolean;
begin
  set local role authenticated;
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  v := public.run_timing_pass_pending(p_run);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
create function pg_temp.pending() returns boolean language sql as $$
  select pg_temp.seen_by('d4000000-0000-0000-0000-0000000000a1', 'd4300000-0000-0000-0000-000000000005');
$$;

-- ── the pass over the run's track ─────────────────────────────────────────

select is(pg_temp.pending(), true, 'a stored track''s own queued pass is on its way');

update jobs set status = 'running', locked_at = now(), attempts = 1
 where kind = 'segment_match' and payload ->> 'run_id' = 'd4300000-0000-0000-0000-000000000005';
select is(pg_temp.pending(), true, 'and still is while the worker runs it');

update jobs set status = 'done', finished_at = now()
 where kind = 'segment_match' and payload ->> 'run_id' = 'd4300000-0000-0000-0000-000000000005';
select is(pg_temp.pending(), false, 'once it is done nothing is coming');

update jobs set status = 'failed'
 where kind = 'segment_match' and payload ->> 'run_id' = 'd4300000-0000-0000-0000-000000000005';
select is(pg_temp.pending(), false, 'nor after it failed for good');

delete from jobs;
select is(pg_temp.pending(), false, 'nor when the job is gone');

-- ── the pass a link queues ────────────────────────────────────────────────

update runs set route_id = 'd4100000-0000-0000-0000-000000000001'
 where id = 'd4300000-0000-0000-0000-000000000005';
select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'coverage_run_id' = 'd4300000-0000-0000-0000-000000000005'),
  1, 'linking the run queues its route''s pass');
select is(pg_temp.pending(), true, 'which is on its way as soon as the link is saved');

update jobs set attempts = max_attempts where payload ? 'coverage_run_id';
select is(pg_temp.pending(), false, 'a queued job with no attempt left will never be claimed');

update jobs set status = 'running', attempts = 1, locked_at = now() - interval '14 minutes'
 where payload ? 'coverage_run_id';
select is(pg_temp.pending(), true, 'a job whose worker died is still to be put back by the sweep');

update jobs set locked_at = now() - interval '21 minutes' where payload ? 'coverage_run_id';
select is(pg_temp.pending(), false, 'one the sweep never took back is lost, and the wait ends');

update jobs set locked_at = null where payload ? 'coverage_run_id';
select is(pg_temp.pending(), false, 'a running job with no lock time is not waited for');

delete from jobs;
insert into jobs (kind, payload) values
  ('segment_match', '{"coverage_run_id":"d4300000-0000-0000-0000-000000000007"}'),
  ('map_match', '{"run_id":"d4300000-0000-0000-0000-000000000005"}');
select is(pg_temp.pending(), false, 'another run''s pass and another kind of job for this run do not count');

-- ── a re-score of the whole route ─────────────────────────────────────────

delete from jobs;
insert into jobs (kind, payload) values
  ('segment_match', '{"coverage_route_id":"d4100000-0000-0000-0000-000000000001"}');
select is(pg_temp.pending(), true, 'a re-score of the runner''s own route will reach the run');
update jobs set payload = payload || '{"after_run_id":"d4300000-0000-0000-0000-000000000004"}';
select is(pg_temp.pending(), true, 'so will a later batch that starts before it');
update jobs set status = 'running', locked_at = now(), attempts = 1;
select is(pg_temp.pending(), true, 'and the batch being scored now');
update jobs set locked_at = now() - interval '21 minutes';
select is(pg_temp.pending(), false, 'unless its worker is lost');
update jobs set status = 'queued', attempts = 0, locked_at = null,
       payload = payload || '{"after_run_id":"d4300000-0000-0000-0000-000000000005"}';
select is(pg_temp.pending(), false, 'a batch past the run will not reach it');

update runs set route_id = 'd4100000-0000-0000-0000-000000000002'
 where id = 'd4300000-0000-0000-0000-000000000005';
delete from jobs;
insert into jobs (kind, payload) values
  ('segment_match', '{"coverage_route_id":"d4100000-0000-0000-0000-000000000002"}');
select is(pg_temp.pending(), false, 'a re-score of someone else''s route is not told to a runner on it');

-- ── nothing known ─────────────────────────────────────────────────────────

delete from jobs;
select is(
  pg_temp.seen_by('d4000000-0000-0000-0000-0000000000a1', 'd4300000-0000-0000-0000-000000000006'),
  null::boolean, 'a run with no track is not said to be done with');
select is(
  pg_temp.seen_by('d4000000-0000-0000-0000-0000000000a1', 'd4300000-0000-0000-0000-000000000007'),
  null::boolean, 'nor is one whose track has still to be uploaded');
select is(
  pg_temp.seen_by('d4000000-0000-0000-0000-0000000000a1', 'd4300000-0000-0000-0000-0000000000ff'),
  null::boolean, 'a run that does not exist is unknown');

-- ── nobody but the owner ──────────────────────────────────────────────────

select is(
  pg_temp.seen_by('d4000000-0000-0000-0000-0000000000b2', 'd4300000-0000-0000-0000-000000000005'),
  null::boolean, 'someone else reads the same unknown while nothing is coming, though the run is public');
insert into jobs (kind, payload) values
  ('segment_match', '{"coverage_run_id":"d4300000-0000-0000-0000-000000000005"}');
select is(pg_temp.pending(), true, 'the owner is told of the queued pass');
select is(
  pg_temp.seen_by('d4000000-0000-0000-0000-0000000000b2', 'd4300000-0000-0000-0000-000000000005'),
  null::boolean, 'and someone else still reads unknown');

set local role anon;
select throws_ok(
  $$ select public.run_timing_pass_pending('d4300000-0000-0000-0000-000000000005') $$,
  '42501', null, 'a signed-out caller cannot ask');
reset role;
set local role authenticated;
select is(
  (select count(*)::int from public.jobs), 0, 'and no client reads the queue itself');
reset role;

select * from finish();
rollback;
