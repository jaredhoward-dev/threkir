-- Pins 20280321100000 (decisions § 3124): cron.job_run_details keeps 14 days,
-- purged hourly in bounded batches, oldest first.

begin;
select plan(7);

delete from cron.job_run_details;

insert into cron.job_run_details (jobid, runid, command, status, return_message, start_time, end_time)
values
  (1, 900000001, 'select 1', 'failed',    'probe alerting: {"n": 1}', now() - interval '30 days', now() - interval '30 days'),
  (1, 900000002, 'select 1', 'succeeded', '1 row',                    now() - interval '15 days', now() - interval '15 days'),
  (1, 900000003, 'select 1', 'succeeded', '1 row',                    now() - interval '14 days 1 minute', now() - interval '14 days'),
  (1, 900000004, 'select 1', 'failed',    'probe alerting: {"n": 2}', now() - interval '13 days', now() - interval '13 days'),
  (1, 900000005, 'select 1', 'succeeded', '1 row',                    now() - interval '1 hour', now() - interval '1 hour'),
  (1, 900000006, 'select 1', 'starting',  null,                       null, null);

select is(private.purge_stale_cron_run_details(1), 1, 'a run deletes no more than its limit');
select ok(not exists (select 1 from cron.job_run_details where runid = 900000001),
  'the oldest run goes first');
select is(private.purge_stale_cron_run_details(0), 0, 'a limit of 0 deletes nothing');
select is(private.purge_stale_cron_run_details(), 2, 'the default limit clears the rest past 14 days');
select results_eq(
  'select runid from cron.job_run_details order by runid',
  array[900000004::bigint, 900000005, 900000006],
  'runs within 14 days, and a run that never started, are kept');

select is(
  (select command from cron.job where jobname = 'purge-stale-cron-run-details'),
  'select private.purge_stale_cron_run_details()',
  'the purge is scheduled under its own name');
select ok(
  not has_function_privilege('authenticated', 'private.purge_stale_cron_run_details(integer)', 'execute')
  and not has_function_privilege('anon', 'private.purge_stale_cron_run_details(integer)', 'execute')
  and not has_function_privilege('service_role', 'private.purge_stale_cron_run_details(integer)', 'execute'),
  'no API role may call it');

select * from finish();
rollback;
