-- Validates water_intake_app_ml_check from 20280502100000, in its own
-- transaction so the scan holds no blocking lock (migration_locks.md).
alter table public.water_intake validate constraint water_intake_app_ml_check;
