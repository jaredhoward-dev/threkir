-- Attach routes_line_changed_rescore (20280216110000): a route whose line
-- changes drops the coverage scored against the old line and is queued for a
-- re-score (issue #1636 § 11, decisions § 3011).
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on routes for an instant, catalogue-only. Its own file so no
-- other table's lock is held with it.

drop trigger if exists routes_line_changed_rescore on public.routes;
create trigger routes_line_changed_rescore
  after update of waypoints on public.routes
  for each row execute function public.routes_line_changed_rescore();
