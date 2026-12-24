-- Validates the CHECK 20280501090000 widened, in this file's own transaction:
-- the scan runs under SHARE UPDATE EXCLUSIVE, so jobs are queued and claimed
-- meanwhile (docs/backend/migration_locks.md).

alter table public.jobs validate constraint jobs_kind_chk;
