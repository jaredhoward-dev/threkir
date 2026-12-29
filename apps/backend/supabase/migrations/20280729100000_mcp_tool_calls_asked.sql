-- The connector's tool-call record names a call that asked (issue #1684,
-- decisions § 3565; the outcome § 3563 left as 'ok').
--
--   * A new outcome, 'asked': the call's reply was Threkir's question to the
--     runner in the chat (mcp/change_question.ts), so the request was filed
--     and nothing was changed. The call that carries the answer is its own
--     row, recorded by how it ends.
--   * public.mcp_record_tool_call is unchanged: it passes the outcome to this
--     CHECK. An asked call spent a call on the ceiling
--     (public.mcp_spend_tool_call), so it needs no once-a-minute rule of the
--     kind the two limiter refusals have.
--   * public.mcp_tool_failures_summary is unchanged: its failures are 'error'
--     and 'limit_unavailable', so an asked call is a call and not a failure.
--   * The 90 days, the export and the account's deletion read the table
--     whole.
--
-- Lock (docs/backend/migration_locks.md): the CHECK is dropped and added NOT
-- VALID here, a brief ACCESS EXCLUSIVE with no scan; 20280729100100 validates
-- it in its own transaction.

set local lock_timeout = '5s';

alter table public.mcp_tool_calls drop constraint mcp_tool_calls_outcome_check;
alter table public.mcp_tool_calls add constraint mcp_tool_calls_outcome_check
  check (outcome in ('ok', 'refused', 'error', 'rate_limited', 'limit_unavailable', 'asked'))
  not valid;
