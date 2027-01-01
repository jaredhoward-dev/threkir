-- The queued catalogue segment walks, for run_timing_pass_pending
-- (20280817100000), which an open run detail asks every 30 seconds. There are
-- a handful of them in a queue an import fills with thousands of rows.
--
-- Locks (docs/backend/migration_locks.md): one plain build under SHARE, alone
-- in its file. Writes to jobs wait for the heap read; reads do not.
create index if not exists jobs_queued_segment_walk
  on public.jobs ((payload ->> 'segment_id'))
  where kind = 'segment_match' and status = 'queued' and payload ->> 'segment_id' is not null;
