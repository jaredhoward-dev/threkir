-- Validate jobs_lane_check (added NOT VALID by 20280217100000).
--
-- Locks (docs/backend/migration_locks.md): the scan runs under SHARE UPDATE
-- EXCLUSIVE, so the worker keeps claiming; its own file, so no stronger lock
-- is held.
alter table public.jobs validate constraint jobs_lane_check;
