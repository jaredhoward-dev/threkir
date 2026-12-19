-- Validates the foreign key 20280223100000 added NOT VALID.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- VALIDATE CONSTRAINT takes SHARE UPDATE EXCLUSIVE on events (reads and
-- writes pass) and ROW SHARE on park_courses. Every existing value is NULL,
-- so the scan checks nothing.

alter table public.events validate constraint events_park_course_id_fkey;
