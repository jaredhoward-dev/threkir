-- Validates the notifications_export_format_check that 20280803100000 added
-- NOT VALID, in its own file so the scan of a high-volume table holds nothing
-- on any other (docs/backend/migration_locks.md § One table per migration).
-- VALIDATE runs under SHARE UPDATE EXCLUSIVE, so inserts proceed; the column
-- is new and null on every existing row, so every row passes.

alter table notifications validate constraint notifications_export_format_check;
