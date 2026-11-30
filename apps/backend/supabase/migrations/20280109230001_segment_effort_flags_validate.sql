-- Validates the reports constraints 20280109230000 added NOT VALID, in this
-- file's own transaction (docs/backend/migration_locks.md): the scans run
-- under SHARE UPDATE EXCLUSIVE, so reads and writes on reports proceed. Every
-- existing row satisfies all three: the kind and reason lists only widened,
-- and no earlier row could carry the new kind or the new reason.

alter table reports validate constraint reports_target_kind_check;
alter table reports validate constraint reports_reason_check;
alter table reports validate constraint reports_segment_effort_check;
