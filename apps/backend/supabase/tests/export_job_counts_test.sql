-- Pins export_job_counts (20280629130000 and 20280703100000, decisions § 3423, § 3433): the data export
-- counts every job about the subject, whatever its status and whichever key
-- names them, and nobody else's; and a job left behind by an erased run is
-- about nobody.

begin;
select plan(11);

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

insert into notifications (id, user_id, actor_id, kind) values
  ('6d000000-0000-4000-8000-000000000011', '6d000000-0000-4000-8000-0000000000a1', '6d000000-0000-4000-8000-0000000000b2', 'follow'),
  ('6d000000-0000-4000-8000-000000000012', '6d000000-0000-4000-8000-0000000000b2', '6d000000-0000-4000-8000-0000000000a1', 'follow');
insert into direct_message_images (id, owner_id, upload_path, storage_path) values
  ('6d000000-0000-4000-8000-000000000021', '6d000000-0000-4000-8000-0000000000a1', 'counts/a/upload', 'counts/a/stored'),
  ('6d000000-0000-4000-8000-000000000022', '6d000000-0000-4000-8000-0000000000b2', 'counts/b/upload', 'counts/b/stored');

-- The first cases are about the other keys; the fan-out's own jobs go too.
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

insert into jobs (kind, payload, status) values
  ('notification_email', '{"notification_id":"6d000000-0000-4000-8000-000000000011"}', 'done'),
  ('web_push', '{"notification_id":"6d000000-0000-4000-8000-000000000011"}', 'failed'),
  ('native_push', '{"notification_id":"6d000000-0000-4000-8000-000000000011"}', 'queued'),
  ('dm_image_process', '{"image_id":"6d000000-0000-4000-8000-000000000021"}', 'done'),
  ('web_push', '{"notification_id":"6d000000-0000-4000-8000-000000000012"}', 'done'),
  ('web_push', '{"notification_id":"6d000000-0000-4000-8000-000000000012"}', 'failed'),
  ('dm_image_process', '{"image_id":"6d000000-0000-4000-8000-0000000000ff"}', 'done');
select results_eq(
  $$ select kind, count from export_job_counts('6d000000-0000-4000-8000-0000000000a1')
      where kind in ('notification_email', 'web_push', 'native_push', 'dm_image_process') order by kind $$,
  $$ values ('dm_image_process', 1::bigint), ('native_push', 1::bigint), ('notification_email', 1::bigint), ('web_push', 1::bigint) $$,
  'a job counts by the notification in the subject''s inbox and by the picture they sent');
select results_eq(
  $$ select kind, count from export_job_counts('6d000000-0000-4000-8000-0000000000b2')
      where kind in ('notification_email', 'web_push', 'native_push', 'dm_image_process') order by kind $$,
  $$ values ('web_push', 2::bigint) $$,
  'and never for the account whose action caused the notification, nor for a picture somebody else sent');

delete from notifications where id = '6d000000-0000-4000-8000-000000000012';
select is(
  (select count(*)::int from export_job_counts('6d000000-0000-4000-8000-0000000000b2') where kind = 'web_push'),
  0, 'a job whose notification is gone is about nobody');
update direct_message_images set owner_id = null where id = '6d000000-0000-4000-8000-000000000021';
select is(
  (select count(*)::int from export_job_counts('6d000000-0000-4000-8000-0000000000a1') where kind = 'dm_image_process'),
  0, 'a job whose picture has lost its sender is about nobody');

select ok(
  not has_function_privilege('anon', 'public.export_job_counts(uuid)', 'EXECUTE'),
  'a visitor may not call it');
select ok(
  not has_function_privilege('authenticated', 'public.export_job_counts(uuid)', 'EXECUTE'),
  'nor may a signed-in account');
set local role service_role;
select is(
  (select count(*)::int from export_job_counts('6d000000-0000-4000-8000-0000000000a1')), 6,
  'the export reads it as the service role');
reset role;

select * from finish();
rollback;
