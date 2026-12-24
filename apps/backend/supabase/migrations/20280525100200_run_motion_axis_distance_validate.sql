-- Validates the CHECK from 20280525100000 in its own transaction, so the scan
-- holds no blocking lock (docs/backend/migration_locks.md).
alter table public.run_motion validate constraint run_motion_axis_distance_m_check;
