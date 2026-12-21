-- One QUEUED run_motion job per run, and one queued backfill page (decisions
-- § 3123). Queued only, not running: the backfill queues its next page from
-- inside the running one, and a track uploaded again while a job runs queues
-- the one that reads the new bytes.
--
-- Locks (docs/backend/migration_locks.md): each build reads the jobs heap once
-- under SHARE, so every write to jobs waits for that read: enqueues, and the
-- worker's claims and completions, which update the row. Reads do not wait.
-- Their predicates match no existing row.

create unique index if not exists jobs_dedupe_run_motion
  on public.jobs (kind, ((payload->>'run_id')::uuid))
  where kind = 'run_motion' and status = 'queued' and payload ? 'run_id';

create unique index if not exists jobs_dedupe_run_motion_backfill
  on public.jobs (kind)
  where kind = 'run_motion' and status = 'queued' and payload ? 'backfill';
