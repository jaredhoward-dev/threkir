-- Validates 20280729100000's CHECK in its own transaction (decisions § 3565):
-- SHARE UPDATE EXCLUSIVE, so reads and writes of mcp_tool_calls carry on.

set local lock_timeout = '5s';

alter table public.mcp_tool_calls validate constraint mcp_tool_calls_outcome_check;
