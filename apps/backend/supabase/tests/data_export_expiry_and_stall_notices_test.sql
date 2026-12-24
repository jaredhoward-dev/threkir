-- An export that expires or stalls is announced once, and only when it is still
-- the one its owner is waiting for (migration 20280423100200, decisions § 3212).

begin;

select plan(22);

create function pg_temp.acct(n text) returns uuid language sql as
  $$ select ('e3120000-0000-4000-8000-0000000000' || n)::uuid $$;
create function pg_temp.told(n text, p_kind text) returns int language sql as
  $$ select count(*)::int from notifications where user_id = pg_temp.acct(n) and kind = p_kind $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.acct(n), 'authenticated', 'authenticated', n || '@exportnotice.local', '', now(), now()
from unnest(array['01', '02', '03', '04', '05', '06', '07', '08', '09', '10']) n;

-- ── The switch: a missing row and an off row both expire in silence ──
delete from private.feature_flags where name = 'data_export_expired_notice';
insert into data_export_jobs (user_id, format, status, object_path, finished_at, created_at)
values (pg_temp.acct('09'), 'backup', 'ready', 'i.zip', now() - interval '8 days', now() - interval '8 days');
select is(expire_stale_export_jobs(), 1, 'with no switch row an export still expires');
select is(pg_temp.told('09', 'data_export_expired'), 0, 'and with no switch row nothing is said');

insert into private.feature_flags (name, enabled) values ('data_export_expired_notice', false);
insert into data_export_jobs (user_id, format, status, object_path, finished_at, created_at)
values (pg_temp.acct('10'), 'backup', 'ready', 'j.zip', now() - interval '8 days', now() - interval '8 days');
select is(expire_stale_export_jobs(), 1, 'with the switch off an export still expires');
select is(pg_temp.told('10', 'data_export_expired'), 0, 'and with the switch off nothing is said');

update private.feature_flags set enabled = true where name = 'data_export_expired_notice';

-- ── Switched on ──
-- 01 old and alone; 02 old, then asked for another; 03 still inside the week.
insert into data_export_jobs (user_id, format, status, object_path, finished_at, created_at, notified_at)
values
  (pg_temp.acct('01'), 'backup', 'ready', 'a.zip', now() - interval '8 days', now() - interval '8 days', now() - interval '8 days'),
  (pg_temp.acct('02'), 'backup', 'ready', 'b.zip', now() - interval '8 days', now() - interval '8 days', now() - interval '8 days'),
  (pg_temp.acct('02'), 'csv', 'failed', null, now() - interval '1 day', now() - interval '1 day', now() - interval '1 day'),
  (pg_temp.acct('03'), 'backup', 'ready', 'c.zip', now() - interval '6 days', now() - interval '6 days', now() - interval '6 days');

select is(expire_stale_export_jobs(), 2, 'both archives past seven days expire');
select is(pg_temp.told('01', 'data_export_expired'), 1, 'the owner of an expired export is told');
select is(pg_temp.told('09', 'data_export_expired') + pg_temp.told('10', 'data_export_expired'), 0,
  'exports that expired while it was off are not announced when it comes on');
select is(pg_temp.told('02', 'data_export_expired'), 0, 'an export replaced by a newer one expires in silence');
select is(pg_temp.told('03', 'data_export_expired'), 0, 'an export inside its week is left alone');
select is(expire_stale_export_jobs(), 0, 'a second night finds nothing');
select is(pg_temp.told('01', 'data_export_expired'), 1, 'and the owner of an expired export is not told twice');
select ok(
  exists (select 1 from jobs j join notifications n on n.id::text = j.payload ->> 'notification_id'
           where j.kind = 'notification_email' and n.user_id = pg_temp.acct('01')),
  'the notice goes out through the ordinary fan-out'
);

update private.feature_flags set enabled = false where name = 'data_export_expired_notice';

-- updated_at is trigger-maintained, so an old row has to be written past it.
alter table data_export_jobs disable trigger data_export_jobs_updated_at;
insert into data_export_jobs (user_id, format, status, updated_at, created_at)
values
  (pg_temp.acct('04'), 'backup', 'running', now() - interval '46 minutes', now() - interval '2 hours'),
  (pg_temp.acct('05'), 'backup', 'running', now() - interval '44 minutes', now() - interval '2 hours'),
  (pg_temp.acct('06'), 'backup', 'queued', now() - interval '25 hours', now() - interval '25 hours'),
  (pg_temp.acct('07'), 'backup', 'queued', now() - interval '23 hours', now() - interval '23 hours'),
  (pg_temp.acct('08'), 'backup', 'running', now() - interval '30 days', now() - interval '30 days');
alter table data_export_jobs enable trigger data_export_jobs_updated_at;

select is(private.close_stalled_exports(), 3, 'the three stalled exports are closed');
select results_eq(
  $$ select status || coalesce(':' || error_code, '') from data_export_jobs
      where user_id in (pg_temp.acct('04'), pg_temp.acct('05'), pg_temp.acct('06'), pg_temp.acct('07'), pg_temp.acct('08'))
      order by user_id $$,
  $$ values ('failed:stalled'), ('running'), ('failed:stalled'), ('queued'), ('failed:stalled') $$,
  'a build or a wait inside its window is left alone'
);
select is(pg_temp.told('04', 'data_export_failed'), 1, 'the owner of a build that went quiet is told');
select is((select enabled from private.feature_flags where name = 'data_export_expired_notice'), false,
  'a stall is announced without the expiry switch');
select is(pg_temp.told('06', 'data_export_failed'), 1, 'the owner of an export nobody started is told');
select is(pg_temp.told('08', 'data_export_failed'), 0, 'one that stalled long ago is closed in silence');
select is(private.close_stalled_exports(), 0, 'a second tick finds nothing');
select is(pg_temp.told('04', 'data_export_failed'), 1, 'and the owner of a stalled export is not told twice');

select is(
  (select schedule || ' ' || command from cron.job where jobname = 'close-stalled-exports'),
  '*/10 * * * * select private.close_stalled_exports()', 'the close runs every ten minutes'
);
select ok(
  not has_function_privilege('anon', 'private.close_stalled_exports()', 'execute')
  and not has_function_privilege('authenticated', 'private.close_stalled_exports()', 'execute')
  and not has_function_privilege('authenticated', 'public.expire_stale_export_jobs()', 'execute')
  and has_function_privilege('service_role', 'public.expire_stale_export_jobs()', 'execute'),
  'no client can run either'
);

select * from finish();
rollback;
