-- Validates the two CHECKs 20280225100000 re-added NOT VALID on
-- global_segment_efforts (decisions § 3095), in its own transaction so the
-- scan runs under SHARE UPDATE EXCLUSIVE and inserts proceed
-- (docs/backend/migration_locks.md). Both only widened (`unclaimed` joins the
-- state list and may carry no reason), so every existing row passes.

alter table public.global_segment_efforts validate constraint global_segment_efforts_state_check;
alter table public.global_segment_efforts validate constraint global_segment_efforts_state_decision_check;
