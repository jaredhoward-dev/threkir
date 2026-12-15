-- events.pace_target_sec became numeric(12,2) in 20280214130000 (decisions
-- § 2991). Its CHECK, `pace_target_sec > 0`, was written for an integer, and
-- Postgres orders NaN above every real value, so `'NaN' > 0` is true and the
-- bound admits NaN on a numeric column (numeric_bounds_reject_nan_test.sql).
-- A numeric with a typmod refuses Infinity but not NaN, so NaN is the one
-- value to name. No upper bound is added: one could fail VALIDATE on a row
-- production already holds.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- DROP CONSTRAINT and ADD ... NOT VALID take ACCESS EXCLUSIVE on events for a
-- catalog change only, with no scan. VALIDATE takes SHARE UPDATE EXCLUSIVE and
-- scans the table without blocking reads or writes. events is not in the
-- guarded high-volume set.

alter table events
  drop constraint events_pace_target_sec_check,
  add constraint events_pace_target_sec_check
    check (pace_target_sec is null or (pace_target_sec > 0 and pace_target_sec <> 'NaN')) not valid;
alter table events validate constraint events_pace_target_sec_check;
