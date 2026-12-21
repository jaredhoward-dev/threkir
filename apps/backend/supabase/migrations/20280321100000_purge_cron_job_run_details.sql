-- cron.job_run_details is purged after 14 days (issue #1672 round 2,
-- decisions § 3124).
--
-- pg_cron writes one row per run and never deletes one; the live schedules
-- make about 5,000 a day, and since § 3114 every alert job fails its run with
-- the summary's counts as the message. Before that change a failed job's
-- return_message could carry any error's text, which can hold personal data.
--
-- 14 days: the alert scraper reads the last hour, and an operator tracing when
-- a standing alert began (the export check fails once a day for as long as an
-- overrun lasts) wants this week against last week, and a scraper that was
-- down over a holiday to be caught up from the table. Nothing older is read.
--
-- Bounded: at most p_limit rows a run, oldest run id first, hourly, so the
-- first runs work through the history pg_cron has kept since the project
-- began (about 50,000 rows an hour against ~5,000 a day of growth) without one
-- long delete. pg_cron inserts while this deletes; neither waits on the other.
-- A row with no start_time (a run pg_cron never started) is left alone.
--
-- Locks: ROW EXCLUSIVE on cron.job_run_details while a run deletes.

create or replace function private.purge_stale_cron_run_details(p_limit integer default 50000)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from cron.job_run_details d
   where d.runid in (
     select s.runid
       from cron.job_run_details s
      where s.start_time < now() - interval '14 days'
      order by s.runid
      limit greatest(coalesce(p_limit, 0), 0)
   );
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_stale_cron_run_details(integer) from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-stale-cron-run-details',
  '53 * * * *',
  $$select private.purge_stale_cron_run_details()$$
);
