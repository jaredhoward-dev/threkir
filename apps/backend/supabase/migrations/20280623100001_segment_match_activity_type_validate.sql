-- Validates the CHECK from 20280623100000 in its own transaction, so the scan
-- holds no blocking lock (docs/backend/migration_locks.md).
alter table public.run_track_extents validate constraint run_track_extents_scored_activity_type_len_chk;
