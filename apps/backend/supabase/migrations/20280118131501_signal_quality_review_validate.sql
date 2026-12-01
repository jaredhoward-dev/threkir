-- Validates the reports constraints 20280118131500 added NOT VALID (decisions
-- § 2694), in its own transaction: SHARE UPDATE EXCLUSIVE for the scan, so
-- reads and writes on reports carry on (docs/backend/migration_locks.md).

alter table reports validate constraint reports_reason_check;
alter table reports validate constraint reports_segment_effort_check;
alter table reports validate constraint reports_signal_quality_check;
