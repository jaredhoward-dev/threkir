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
-- The revoke names the three columns and never the table. A table-level
-- revoke takes every column grant with it, including the ones 20280219100000
-- gave the role for the columns other tables' policies read through
-- (training_plans.club_id and is_public_template under plan_weeks' policies),
-- and a read of plan_weeks then fails with 42501. The role holds no
-- table-level SELECT on either table, so the column revoke is not a no-op.
-- The policies go first: they read the columns as the role.
--
-- private.mcp_mentions_heart_rate(text) stays executable by the role.
-- public.mcp_list_food_log (20280613100000) is SECURITY INVOKER and calls it
-- as mcp_connector on every food-log read; revoking it would fail that read
-- with 42501.
--
-- Lock (migration_locks.md): DROP POLICY takes a brief ACCESS EXCLUSIVE on
-- training_plans and plan_workouts and scans nothing; REVOKE locks
-- neither table.

set local lock_timeout = '5s';

drop policy if exists "mcp connector reads no plan named for heart rate" on public.training_plans;
drop policy if exists "mcp connector reads no workout text naming heart rate" on public.plan_workouts;

revoke select (name) on public.training_plans from mcp_connector;
revoke select (pace_zone, race_name) on public.plan_workouts from mcp_connector;
