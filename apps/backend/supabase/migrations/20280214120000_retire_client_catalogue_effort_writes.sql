-- segment-match is the only writer of catalogue efforts (issue #1455, issue
-- #1313, decisions § 2987).
--
-- Run detail used to score the owner's run on view and write its catalogue
-- efforts itself (computeGlobalSegmentEffortsForRun): it inserted a new
-- match, and deleted then re-inserted one whose time changed, under two
-- owner policies. That fallback waited on the server job running in
-- production. It has: a phone run's effort shows Verified on the live board,
-- and only record_segment_match sets server_matched_at. The web writer is
-- gone, so the client surface it used goes too:
--
--   * "run owner inserts catalogue efforts on their runs" and "catalogue
--     effort owner deletes" are dropped. With RLS on and no INSERT or DELETE
--     policy, a client write is refused whatever the grants say.
--   * INSERT and DELETE are revoked from anon and authenticated, so the verb
--     is refused before RLS is consulted (UPDATE was revoked by
--     20270512_001). The grants were issued for the fallback alone.
--   * global_segment_efforts_client_bounds and its function are dropped. The
--     trigger checked only a write by a client role (anon, authenticated),
--     which can no longer reach the table.
--
-- The writers that remain are SECURITY DEFINER (record_segment_match,
-- set_segment_effort_state, hold_rewritten_effort, review_run_signal_quality,
-- the decision-tombstone trigger) or the service role, none of which reads a
-- dropped policy or grant. A run or account delete removes its efforts by
-- the foreign key cascade, which RLS does not apply to.
--
-- Locks (docs/backend/migration_locks.md): DROP POLICY and DROP TRIGGER take
-- ACCESS EXCLUSIVE on global_segment_efforts, catalogue-only, held to commit;
-- REVOKE takes no lock on the table. Nothing is scanned or rewritten.

drop policy "run owner inserts catalogue efforts on their runs" on public.global_segment_efforts;
drop policy "catalogue effort owner deletes" on public.global_segment_efforts;

revoke insert, delete on public.global_segment_efforts from anon, authenticated;

drop trigger global_segment_efforts_client_bounds on public.global_segment_efforts;
drop function private.global_segment_effort_client_bounds();
