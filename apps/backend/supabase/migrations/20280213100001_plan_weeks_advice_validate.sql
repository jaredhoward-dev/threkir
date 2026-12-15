-- Validates the plan_weeks constraint 20280213100000 added NOT VALID, in this
-- file's own transaction (docs/backend/migration_locks.md): the scan runs
-- under SHARE UPDATE EXCLUSIVE, so reads and writes on plan_weeks proceed.
-- Every existing row holds a null advice.

alter table plan_weeks validate constraint plan_weeks_advice_check;
