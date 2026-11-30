-- A "why no time" outcome for a mocked fix (issue #1455, decisions § 2629).
--
-- segment-match refuses a completed catalogue effort with a mocked fix inside
-- it (decisions § 2624) and, until now, told the runner nothing: the refusal
-- went to the log only. It now records a park_course_attempts row with
-- outcome `mocked_location`, so run detail can say why and that recording
-- again with mock location off is the fix. The diagnosis itself never
-- produces this outcome; only the scorer, which knows the refusal reason,
-- writes it. record_park_course_attempts inserts whatever outcome it is
-- handed and relies on this CHECK, so widening the CHECK is the whole change.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- The swap is drop + add NOT VALID in this file (a brief ACCESS EXCLUSIVE, no
-- scan), and the validating scan runs in 20280108190001 under SHARE UPDATE
-- EXCLUSIVE. Every existing row holds one of the five older values, all still
-- allowed, so the validation passes.

alter table public.park_course_attempts
  drop constraint park_course_attempts_outcome_check;

alter table public.park_course_attempts
  add constraint park_course_attempts_outcome_check
    check (outcome in ('stopped_short', 'skipped_checkpoint', 'off_course', 'gps_gap', 'wrong_direction', 'mocked_location')) not valid;
