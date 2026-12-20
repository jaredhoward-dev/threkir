-- The connector role's row policies apply the source rule its tools apply
-- (issue #1672, decisions § 3106): an activity from a source the connector
-- leaves out is not a row the role can select, and neither is a personal
-- record set in one. The counts and records the tools report about those
-- activities come from SECURITY DEFINER functions, which row policies do not
-- reach.
--
-- The record policy asks whether the role can read the run, so the source rule
-- lives in one place. A record whose run was deleted has no run to ask about
-- and is not readable, as the connector's own inner join already had it.
--
-- Locks: ALTER POLICY takes a brief ACCESS EXCLUSIVE on each table and scans
-- nothing.

set local lock_timeout = '5s';

grant execute on function private.mcp_source_hidden(text) to mcp_connector;

alter policy "mcp connector reads only own runs" on public.runs
  using (
    user_id = (select auth.uid())
    and (select private.mcp_session_live())
    and not private.mcp_source_hidden(source)
  );

alter policy "mcp connector reads only own personal records" on public.personal_records
  using (
    user_id = (select auth.uid())
    and (select private.mcp_session_live())
    and exists (select 1 from public.runs r where r.id = personal_records.run_id)
  );
