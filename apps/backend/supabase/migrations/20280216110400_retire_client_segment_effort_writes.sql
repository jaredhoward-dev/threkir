-- segment-match is the only writer of a route segment's efforts (issue #1636
-- § 11, decisions § 3011).
--
-- Both run details timed the owner's run over its route's segments on view
-- and inserted the efforts themselves, reading each segment at the distance
-- run. The server now times them by position (record_route_coverage,
-- 20280216110000), and a client insert would put back a time the server left
-- out on purpose, so the client surface goes:
--
--   * "run owner inserts efforts on their runs" is dropped, and INSERT and
--     UPDATE are revoked from anon and authenticated. No UPDATE policy ever
--     existed. An app build that still tries the insert is refused and
--     already ignores the failure.
--   * The two DELETE policies stay: an owner removing their own effort and a
--     segment's author moderating their board.
--
-- Locks (docs/backend/migration_locks.md): DROP POLICY takes ACCESS EXCLUSIVE
-- on segment_efforts, catalogue-only, held to commit; REVOKE takes no lock on
-- the table. Nothing is scanned or rewritten.

drop policy "run owner inserts efforts on their runs" on public.segment_efforts;

revoke insert, update on public.segment_efforts from anon, authenticated;
