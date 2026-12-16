-- Brings the routes stored before 20280215110000 to the same point shape
-- ({lat, lng} plus an optional ele).
--
-- Only rows whose stored line differs are written, so a route already in the
-- shape keeps its tuple. `updated_at` is left alone: the route itself did not
-- change. Setting `waypoints` re-derives geom, geom_public and start_point from
-- the same line; a linked race listing is not flagged as updated unless the line
-- moved (20280215110000).
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Row locks on the rewritten rows until commit, nothing on the table: reads and
-- writes to every other route proceed. `routes` is not a high-volume table. In
-- its own file so the trigger's SHARE ROW EXCLUSIVE is released before the scan.

update public.routes r
   set waypoints = private.route_line_points(r.waypoints)
 where r.waypoints is distinct from private.route_line_points(r.waypoints);
