-- The queued coverage jobs by what they name, for run_timing_pass_pending
-- (20280726500000), which an open run detail asks every 30 seconds, and for
-- the "is one already queued" reads of enqueue_run_coverage and
-- enqueue_route_coverage. Without them each reads the whole queue, which an
-- import fills with thousands of rows. jobs_dedupe_segment_match already
-- answers the same question for a {run_id} job.
--
-- Not unique: the enqueuers check before they insert and do not catch 23505,
-- and a requeued lost job may stand beside a newer one.
--
-- Locks (docs/backend/migration_locks.md): two plain builds under SHARE, alone
-- in their file. Writes to jobs wait for each heap read; reads do not.
create index if not exists jobs_queued_coverage_run
  on public.jobs ((payload ->> 'coverage_run_id'))
  where kind = 'segment_match' and status = 'queued' and payload ->> 'coverage_run_id' is not null;

create index if not exists jobs_queued_coverage_route
  on public.jobs ((payload ->> 'coverage_route_id'))
  where kind = 'segment_match' and status = 'queued' and payload ->> 'coverage_route_id' is not null;
