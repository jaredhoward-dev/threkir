-- Validates the plan_workouts constraint 20280410180000 added NOT VALID, in this
-- file's own transaction (docs/backend/migration_locks.md): the scan runs
-- under SHARE UPDATE EXCLUSIVE, so reads and writes on plan_workouts proceed.
-- Every existing row holds a null advice.

alter table plan_workouts validate constraint plan_workouts_advice_check;
