-- Attach routes_line_changed_rescore (20280216110000): a route whose line
-- changes drops the coverage scored against the old line and is queued for a
-- re-score, as is one whose audience changes while others have runs on it (issue #1636 § 11, decisions § 3011).
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on routes for an instant, catalogue-only. Its own file so no
-- other table's lock is held with it.

drop trigger if exists routes_line_changed_rescore on public.routes;
create trigger routes_line_changed_rescore
  after update of waypoints, is_public, followers_only, shadow_hidden, club_id on public.routes
  for each row execute function public.routes_line_changed_rescore();
