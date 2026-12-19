-- Covers events.park_course_id: deleting a course sets the column to NULL on
-- every event that named it, which without this scans events
-- (fk_covering_index_test.sql); it also serves "the group runs on this
-- course". Partial, because most events name no course.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE INDEX holds SHARE on events (readers pass, writers wait) for one
-- heap pass. Alone in its file, and every value it reads is the new column's
-- NULL, so the partial index it writes is empty.

create index events_park_course_id on public.events (park_course_id)
  where park_course_id is not null;
