-- The Claude connector's role loses its direct read of the three free-text
-- plan columns, and the two row policies that stood in for that go (issue
-- #1672, decisions § 3105, § 3629).
--
-- 20280301100000 left mcp_connector its column SELECT on training_plans.name
-- and plan_workouts.pace_zone / race_name, because the `mcp` function deployed
-- before it read them directly, and hid every row whose text in them mentions
-- heart rate behind two restrictive policies. The function live now reads
-- plans only through mcp_training_plans() / mcp_plan_workouts(), which screen
-- that text themselves, so the grants have no reader and the policies only
-- cost rows: a workout whose pace zone names heart rate was missing from a
-- direct read whole, key columns included.
--
-- The SELECT is revoked for the table and granted again per column. A column
-- revoke alone is right only while the role holds no table-level SELECT, and
-- revokes nothing if it ever does; this form ends in the same state either
-- way. The lists are 20280219100000's, the role's only grant on these tables,
-- less the three columns. Both statements commit together, so no read sees
-- the table without its remaining columns.
--
-- private.mcp_mentions_heart_rate(text) stays executable by the role.
-- public.mcp_list_food_log (20280613100000) is SECURITY INVOKER and calls it
-- as mcp_connector on every food-log read; revoking it would fail that read
-- with 42501.
--
-- Lock (migration_locks.md): DROP POLICY takes a brief ACCESS EXCLUSIVE on
-- training_plans and plan_workouts and scans nothing; REVOKE and GRANT lock
-- neither table.

set local lock_timeout = '5s';

revoke select on public.training_plans from mcp_connector;
grant select (id, user_id, status, is_template, goal_event, goal_distance_m, goal_time_seconds,
              start_date, end_date, days_per_week, trimmed_at)
  on public.training_plans to mcp_connector;

revoke select on public.plan_workouts from mcp_connector;
grant select (id, week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
              target_pace_sec_per_km, race_priority, completed_at, skipped_at)
  on public.plan_workouts to mcp_connector;

drop policy if exists "mcp connector reads no plan named for heart rate" on public.training_plans;
drop policy if exists "mcp connector reads no workout text naming heart rate" on public.plan_workouts;
