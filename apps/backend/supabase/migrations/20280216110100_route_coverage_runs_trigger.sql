-- Attach runs_route_link_changed (20280216110000): a run whose route link
-- changes drops its old route coverage and is queued for the new one (issue
-- #1636 § 11, decisions § 3011).
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on runs for an instant, catalogue-only. Its own file so no other
-- table's lock is held with it.

drop trigger if exists runs_route_link_changed on public.runs;
create trigger runs_route_link_changed
  after update of route_id on public.runs
  for each row execute function public.runs_route_link_changed();
