-- Pins export_job_counts (20280629130000, decisions § 3423): the data export
-- counts every job about the subject, whatever its status and whichever key
-- names them, and nobody else's; and a job left behind by an erased run is
-- about nobody.

begin;
select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('6d000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'subject@counts.local', '', now(), now()),
  ('6d000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'other@counts.local', '', now(), now());
select tests.confirm_consent();

insert into runs (id, user_id, started_at, distance_m, duration_s, source)
values
  ('6d000000-0000-4000-8000-000000000001', '6d000000-0000-4000-8000-0000000000a1', now() - interval '2 days', 5000, 1800, 'app'),
  ('6d000000-0000-4000-8000-000000000002', '6d000000-0000-4000-8000-0000000000b2', now() - interval '2 days', 5000, 1800, 'app');
insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values ('6d000000-0000-4000-8000-000000000003', '6d000000-0000-4000-8000-0000000000a1', 'Loop',
        '[{"lat":47.37,"lng":8.54},{"lat":47.38,"lng":8.55}]', 5000, false);

delete from jobs;
insert into jobs (kind, payload, status) values
  ('segment_match', '{"run_id":"6d000000-0000-4000-8000-000000000001"}', 'done'),
  ('segment_match', '{"coverage_run_id":"6d000000-0000-4000-8000-000000000001"}', 'running'),
  ('segment_match', '{"coverage_route_id":"6d000000-0000-4000-8000-000000000003"}', 'failed'),
  ('photo_process', '{"owner_id":"6d000000-0000-4000-8000-0000000000a1"}', 'done'),
  ('map_match', '{"run_id":"6d000000-0000-4000-8000-000000000001","user_id":"6d000000-0000-4000-8000-0000000000a1"}', 'done'),
  ('segment_match', '{"run_id":"6d000000-0000-4000-8000-000000000002"}', 'done'),
  ('photo_process', '{"owner_id":"6d000000-0000-4000-8000-0000000000b2"}', 'done'),
  ('segment_match', '{"run_id":"not-a-uuid"}', 'failed'),
  ('token_refresh', '{}', 'done');

select results_eq(
  $$ select kind, count from export_job_counts('6d000000-0000-4000-8000-0000000000a1') order by kind $$,
  $$ values ('map_match', 1::bigint), ('photo_process', 1::bigint), ('segment_match', 3::bigint) $$,
  'a job counts in any status by the user, the photo''s owner, the run or the route it names, once each');
select results_eq(
  $$ select kind, count from export_job_counts('6d000000-0000-4000-8000-0000000000b2') order by kind $$,
  $$ values ('photo_process', 1::bigint), ('segment_match', 1::bigint) $$,
  'and another runner sees only theirs');

update jobs set owner = '6d000000-0000-4000-8000-0000000000b2' where kind = 'token_refresh';
select is(
  (select count from export_job_counts('6d000000-0000-4000-8000-0000000000b2') where kind = 'token_refresh'),
  1::bigint, 'a queued bulk job counts by its owner column');

delete from runs where id = '6d000000-0000-4000-8000-000000000002';
select is(
  (select count(*)::int from export_job_counts('6d000000-0000-4000-8000-0000000000b2') where kind = 'segment_match'),
  0, 'a job whose run is gone is about nobody');

select ok(
  not has_function_privilege('anon', 'public.export_job_counts(uuid)', 'EXECUTE'),
  'a visitor may not call it');
select ok(
  not has_function_privilege('authenticated', 'public.export_job_counts(uuid)', 'EXECUTE'),
  'nor may a signed-in account');
set local role service_role;
select is(
  (select count(*)::int from export_job_counts('6d000000-0000-4000-8000-0000000000a1')), 3,
  'the export reads it as the service role');
reset role;

select * from finish();
rollback;
