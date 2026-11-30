-- Validates the widened outcome check 20280108190000 added to
-- park_course_attempts (decisions § 2629). Its own transaction, so the scan
-- runs under SHARE UPDATE EXCLUSIVE (docs/backend/migration_locks.md). Every
-- existing row holds one of the older values, all still allowed.

alter table public.park_course_attempts validate constraint park_course_attempts_outcome_check;
