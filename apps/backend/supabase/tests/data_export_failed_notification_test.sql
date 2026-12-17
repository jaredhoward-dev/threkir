-- A failed export is announced once, and a dead worker does not block the next
-- one (migrations 20280220100000 and 20280220100100, decisions § 3017).

begin;

select plan(10);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-00000000f101', 'authenticated', 'authenticated',
   'subject@exportfailed.local', '', now(), now());

insert into data_export_jobs (id, user_id, format, status, error_code, finished_at)
values
  ('00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-00000000f101', 'backup', 'failed', 'too_large', now()),
  ('00000000-0000-0000-0000-0000000000b2',
   '00000000-0000-0000-0000-00000000f101', 'backup', 'expired', null, now());

select is(
  notify_data_export_failed('00000000-0000-0000-0000-0000000000b1'), true,
  'a failed export announces'
);
select is(
  notify_data_export_failed('00000000-0000-0000-0000-0000000000b1'), false,
  'a second call announces nothing'
);
select is(
  notify_data_export_failed('00000000-0000-0000-0000-0000000000b2'), false,
  'an export that did not fail is not announced as failed'
);
select is(
  (select count(*)::int from notifications
   where user_id = '00000000-0000-0000-0000-00000000f101'
     and kind = 'data_export_failed'),
  1, 'one inbox row'
);
select ok(
  not has_function_privilege('anon', 'public.notify_data_export_failed(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'public.notify_data_export_failed(uuid)', 'EXECUTE'),
  'notify_data_export_failed is not executable by anon or authenticated'
);

-- updated_at is trigger-maintained, so an old row has to be written past it.
alter table data_export_jobs disable trigger data_export_jobs_updated_at;
insert into data_export_jobs (id, user_id, format, status, updated_at, created_at)
values (
  '00000000-0000-0000-0000-0000000000b3',
  '00000000-0000-0000-0000-00000000f101', 'backup', 'running',
  now() - interval '2 hours', now() - interval '2 hours'
);
alter table data_export_jobs enable trigger data_export_jobs_updated_at;

select is(
  (select reused from enqueue_data_export('00000000-0000-0000-0000-00000000f101', 'backup')),
  false, 'a request past a dead worker starts a new export'
);
select is(
  (select status || ':' || error_code from data_export_jobs
   where id = '00000000-0000-0000-0000-0000000000b3'),
  'failed:stalled', 'the dead row is closed'
);
select is(
  (select reused from enqueue_data_export('00000000-0000-0000-0000-00000000f101', 'backup')),
  true, 'a live queued export is still the answer'
);

alter table data_export_jobs disable trigger data_export_jobs_updated_at;
update data_export_jobs set updated_at = now() - interval '2 hours'
where user_id = '00000000-0000-0000-0000-00000000f101' and status = 'queued';
alter table data_export_jobs enable trigger data_export_jobs_updated_at;
select is(
  (select reused from enqueue_data_export('00000000-0000-0000-0000-00000000f101', 'backup')),
  true, 'two hours in the queue is waiting, not dead'
);
select ok(
  has_function_privilege('service_role', 'public.enqueue_data_export(uuid, text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'public.enqueue_data_export(uuid, text)', 'EXECUTE'),
  'enqueue_data_export keeps its grants'
);

select * from finish();
rollback;
