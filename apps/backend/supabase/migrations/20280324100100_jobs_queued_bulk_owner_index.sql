-- The claim of 20280324100200 lists the runners with queued bulk work and
-- reads one runner's oldest row; this index answers both in order. It holds
-- lane 2 only, so a safety message's insert never writes to it; the claim
-- names the lane as a literal so the planner can prove the predicate.
--
-- Locks (docs/backend/migration_locks.md): a plain build under SHARE, alone in
-- its file. The partial index covers queued bulk rows only.
create index if not exists jobs_queued_bulk_owner
  on public.jobs (owner, scheduled_at, id)
  where status = 'queued' and lane = 2;
