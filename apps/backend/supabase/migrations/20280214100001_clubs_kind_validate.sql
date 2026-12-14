-- Validates the clubs_kind_check constraint 20280214100000 added NOT VALID,
-- in this file's own transaction (docs/backend/migration_locks.md): the scan
-- runs under SHARE UPDATE EXCLUSIVE, so reads and writes on clubs proceed.
-- Every existing row holds the column default 'club'.

alter table clubs validate constraint clubs_kind_check;
