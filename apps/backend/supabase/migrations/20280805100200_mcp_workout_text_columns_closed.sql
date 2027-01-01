-- The plan_workouts half of 20280805100100 (issue #1672, decisions § 3629):
-- the connector's role loses its direct read of pace_zone and race_name, and
-- the row policy that hid workouts whose text in them names heart rate goes.
-- The revoke names the columns and never the table, for the reason that file
-- gives.
--
-- Lock (migration_locks.md): DROP POLICY takes a brief ACCESS EXCLUSIVE on
-- plan_workouts and scans nothing; REVOKE locks nothing.

set local lock_timeout = '5s';

drop policy if exists "mcp connector reads no workout text naming heart rate" on public.plan_workouts;

revoke select (pace_zone, race_name) on public.plan_workouts from mcp_connector;
