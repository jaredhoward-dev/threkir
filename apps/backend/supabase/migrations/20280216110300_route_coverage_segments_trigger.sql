-- Attach segments_changed_rescore (20280216110000): a segment added to a
-- route, or moved along it, queues the route so the server times its runs
-- over the segment (issue #1636 § 11, decisions § 3011).
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on segments for an instant, catalogue-only. Its own file so no
-- other table's lock is held with it.

drop trigger if exists segments_changed_rescore on public.segments;
create trigger segments_changed_rescore
  after insert or update of route_id, start_distance_m, end_distance_m on public.segments
  for each row execute function public.segments_changed_rescore();
