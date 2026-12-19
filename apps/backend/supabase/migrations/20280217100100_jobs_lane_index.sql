-- The claim query of 20280217100000 reads the oldest claimable row of one
-- lane at a time; this index answers each in order. jobs_queued_v2 stays for
-- the backlog alert, which reads scheduled_at across lanes.
--
-- Locks (docs/backend/migration_locks.md): a plain build under SHARE, alone in
-- its file. The partial index covers queued rows only.
create index if not exists jobs_queued_lane
  on public.jobs (lane, scheduled_at, id)
  where status = 'queued';
