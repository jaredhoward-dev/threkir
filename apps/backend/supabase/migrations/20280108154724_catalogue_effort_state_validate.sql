-- Validates the two NOT VALID checks 20280108154723 added to
-- global_segment_efforts (decisions § 2626). Its own transaction, so the scan
-- runs under SHARE UPDATE EXCLUSIVE and never under the ACCESS EXCLUSIVE the
-- ADD COLUMN took (docs/backend/migration_locks.md). Every existing row is
-- `ok` with no reason through the column default, so both pass.

alter table public.global_segment_efforts validate constraint global_segment_efforts_state_check;
alter table public.global_segment_efforts validate constraint global_segment_efforts_state_decision_check;
