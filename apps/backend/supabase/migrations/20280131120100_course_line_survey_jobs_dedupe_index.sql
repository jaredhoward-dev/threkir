-- jobs_dedupe_course_line_survey (issue #1588, decisions § 2925), built alone
-- so it never runs under the jobs_kind_chk swap of 20280131120000.
--
-- One QUEUED survey per course, not one queued-or-running: an effort that
-- lands while a survey reads its tracks must still get the next survey, and
-- two surveys of one course overlapping is harmless, because
-- record_course_line_survey serialises per course and replaces whole.
--
-- Locks (docs/backend/migration_locks.md): the build reads the jobs heap once
-- under SHARE, so enqueues wait for that read and the worker's claims do not.
-- Its predicate matches no existing row.

create unique index if not exists jobs_dedupe_course_line_survey
  on public.jobs (kind, ((payload->>'course_id')::uuid))
  where kind = 'course_line_survey' and status = 'queued' and payload ? 'course_id';
