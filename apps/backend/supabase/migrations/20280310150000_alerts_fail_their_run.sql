-- The queue and export alerts fail their pg_cron run when they alert (issue
-- #1672 review, decisions § 3114).
--
-- jobs-stuck-alert, jobs-failed-alert, jobs-backlog-alert and
-- export-retention-overrun-alert each ran a bare `select <summary>()` on the
-- reading that the jsonb would land in cron.job_run_details.return_message for
-- a scraper to route on. pg_cron does not keep a result: for a statement that
-- succeeds it records the row count ("1 row") or the command tag, and only an
-- error's text reaches return_message (pg_cron.c, ProcessBgwTaskFeedback and
-- the PGRES_TUPLES_OK branch). So all four have reported a healthy queue,
-- every ten minutes, whatever the queue held.
--
-- Each now runs through private.raise_when_alerting (20280310130000): on its
-- own condition the run raises, its status is `failed` and return_message
-- carries the summary's counts; otherwise it succeeds as before. What goes in
-- the message, from each summary (the helper keeps numbers, booleans and
-- numeric `by_*` tallies, and drops the rest):
--   jobs-stuck-alert:   stuck_count, oldest_age_s (sample: id, kind,
--                       locked_by, attempts, age_s dropped)
--   jobs-failed-alert:  failed_count, by_kind (sample with last_error dropped)
--   jobs-backlog-alert: backlogged_count, oldest_age_s, by_kind (sample
--                       dropped)
--   export-retention-overrun-alert: overrun_count, oldest_age_s, by_bucket,
--                       retention_days, grace_s
-- checked_at is dropped from all of them; the run has its own time. The summaries are
-- unchanged, so a direct call answers as it did. The export check now fails
-- every day an overrun lasts, which § 1234 had avoided; that standing failure
-- is the alert, and without it there was none.
--
-- Locks: cron.job rows only.

select cron.schedule(
  'jobs-stuck-alert',
  '*/10 * * * *',
  $$select private.raise_when_alerting('jobs-stuck-alert', s, (s ->> 'stuck_count')::int > 0) from public.jobs_stuck_summary() s$$
);

select cron.schedule(
  'jobs-failed-alert',
  '*/10 * * * *',
  $$select private.raise_when_alerting('jobs-failed-alert', s, (s ->> 'failed_count')::int > 0) from public.jobs_failed_summary() s$$
);

select cron.schedule(
  'jobs-backlog-alert',
  '*/10 * * * *',
  $$select private.raise_when_alerting('jobs-backlog-alert', s, (s ->> 'backlogged_count')::int > 0) from public.jobs_backlog_summary() s$$
);

select cron.schedule(
  'export-retention-overrun-alert',
  '43 4 * * *',
  $$select private.raise_when_alerting('export-retention-overrun-alert', s, (s ->> 'overrun_count')::int > 0) from public.export_retention_overrun() s$$
);
