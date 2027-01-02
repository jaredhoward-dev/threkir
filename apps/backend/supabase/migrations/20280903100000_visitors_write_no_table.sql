-- A visitor (`anon`) may write no table (decisions § 3760).
--
-- `anon` held INSERT, UPDATE, DELETE and TRUNCATE on most base tables through
-- Supabase's default privileges, later written down by 20270408_001. No write
-- policy admits a visitor, so an UPDATE or DELETE sent after a sign-in had
-- ended matched no row and answered success. Without the grant it is refused
-- with 42501.
--
-- Nothing a signed-out caller does writes a table as `anon`: those writes go
-- through SECURITY DEFINER functions or an Edge Function's service role, and no
-- SECURITY INVOKER function `anon` may execute writes one.
--
-- A table-level revoke also clears the role's column grants for the same
-- privileges. `anon` has none, and SELECT, with its column grants, is not named
-- here. `authenticated`, `service_role` and `mcp_connector` are not touched.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- REVOKE blocks no read or write of a table. No rows written.

set local lock_timeout = '5s';

revoke insert, update, delete, truncate on all tables in schema public from anon;

-- Migrations run as `postgres`, whose default privileges gave each new table
-- and view the same four.
alter default privileges for role postgres in schema public
  revoke insert, update, delete, truncate on tables from anon;
