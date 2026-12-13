-- Validates the reports constraint 20280204100000 added NOT VALID, in this
-- file's own transaction (docs/backend/migration_locks.md): the scan runs
-- under SHARE UPDATE EXCLUSIVE, so reads and writes on reports proceed. Every
-- existing row satisfies it: the kind list only widened.

alter table reports validate constraint reports_target_kind_check;
