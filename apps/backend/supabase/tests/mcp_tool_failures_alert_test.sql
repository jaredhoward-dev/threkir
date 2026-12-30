-- Pins 20280310130000 (issue #1672 N2, decisions § 3114): the alert over the
-- Claude connector's tool-call audit.
--
--   1. Failures are `error` and `limit_unavailable`; refusals are calls, and
--      so is a call that asked the runner (`asked`, decisions § 3565).
--   2. Alerting needs 5 failures and a tenth of the window's calls.
--   3. A failure outside the window is in the earlier rate, not the count.
--   4. Counts and tool names only; service_role only; the schedule landed.

begin;
select plan(12);

-- The summary reads every row, so the table starts empty here.
delete from mcp_tool_calls;
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('3a000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpalert.local', '', now(), now());

select is(mcp_tool_failures_summary() ->> 'alerting', 'false', 'no calls, no alert');
select is(mcp_tool_failures_summary() ->> 'failure_rate', '0', 'and a rate of zero, not a division by it');

insert into mcp_tool_calls (user_id, client_id, tool, outcome)
select '3a000000-0000-4000-8000-0000000000a1', 'secret-client', 'list_recent_runs', o
  from unnest(array['error', 'error', 'error', 'limit_unavailable']) o;
insert into mcp_tool_calls (user_id, client_id, tool, outcome)
select '3a000000-0000-4000-8000-0000000000a1', 'secret-client', 'log_food', o
  from unnest(array['refused', 'refused', 'rate_limited', 'ok']) o;
select is((mcp_tool_failures_summary() ->> 'failed_count')::int, 4, 'errors and an unavailable limiter are failures, refusals are not');
select is((mcp_tool_failures_summary() ->> 'call_count')::int, 8, 'every outcome is a call');
select is(mcp_tool_failures_summary() ->> 'alerting', 'false', 'four failures do not alert, whatever their share');

insert into mcp_tool_calls (user_id, client_id, tool, outcome)
values ('3a000000-0000-4000-8000-0000000000a1', 'secret-client', 'get_weekly_totals', 'error');
select is(mcp_tool_failures_summary() ->> 'alerting', 'true', 'the fifth, over a tenth of the calls, does');
select is(mcp_tool_failures_summary() -> 'by_tool', '{"get_weekly_totals": 1, "list_recent_runs": 4}'::jsonb,
  'the failures are counted by tool');

insert into mcp_tool_calls (user_id, client_id, tool, outcome)
select '3a000000-0000-4000-8000-0000000000a1', 'secret-client', 'list_recent_runs', 'ok'
  from generate_series(1, 42);
select is(mcp_tool_failures_summary() ->> 'alerting', 'false', 'five in fifty-one calls is under a tenth');

insert into mcp_tool_calls (user_id, client_id, tool, outcome, created_at)
values ('3a000000-0000-4000-8000-0000000000a1', 'secret-client', 'list_recent_runs', 'error', now() - interval '2 hours');
select ok(
  (mcp_tool_failures_summary() ->> 'failed_count')::int = 5
  and (mcp_tool_failures_summary() ->> 'previous_failure_rate')::numeric = 1,
  'a failure before the window is in the earlier rate only');

insert into mcp_tool_calls (user_id, client_id, tool, outcome)
values ('3a000000-0000-4000-8000-0000000000a1', 'secret-client', 'request_food_entry_edit', 'asked');
select ok(
  (mcp_tool_failures_summary() ->> 'failed_count')::int = 5
  and (mcp_tool_failures_summary() ->> 'call_count')::int = 52
  and not (mcp_tool_failures_summary() -> 'by_tool') ? 'request_food_entry_edit',
  'a call that asked the runner is a call and not a failure');

select ok(
  mcp_tool_failures_summary()::text not like '%3a000000%'
  and mcp_tool_failures_summary()::text not like '%secret-client%'
  and has_function_privilege('service_role', 'public.mcp_tool_failures_summary(interval)', 'execute')
  and not has_function_privilege('authenticated', 'public.mcp_tool_failures_summary(interval)', 'execute')
  and not has_function_privilege('anon', 'public.mcp_tool_failures_summary(interval)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.mcp_tool_failures_summary(interval)', 'execute'),
  'it names no runner or client, and only service_role may read it');

select is(cron_schedule_status('mcp-tool-failures-alert') ->> 'active', 'true',
  'the mcp-tool-failures-alert schedule is registered and active');

select * from finish();
rollback;
