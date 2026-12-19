-- A per-user ceiling on the Claude connector's tool calls (issue #1650,
-- decisions § 3043).
--
-- The `mcp` function holds no secret key and runs as the read-only
-- `mcp_connector` role (§ 3031, § 3036), so it cannot call check_rate_limit
-- on a service-role client the way the other Edge Functions do. This is the
-- one function the role may execute for it: it bumps and checks the token
-- user's own buckets on the shared `rate_limits` counter, in one call.
--
--   mcp_tool_call_burst    30 / 60 s      how FAST calls arrive
--   mcp_tool_call_day    1000 / 86400 s   how MANY arrive in a UTC day
--
-- Two buckets for the reason 20270608_001 gives for direct messages:
-- check_rate_limit is a fixed window, so one cap either admits its whole
-- allowance in an instant or trips a real conversation. One Claude turn can
-- fire several tools (a training question reads the plan, the weekly totals
-- and the races), and an agentic research turn a dozen or two in a few
-- seconds, so 30 a minute stays above any conversation while bounding a
-- looping client. 1000 a day is roughly a hundred such turns, far beyond a
-- runner talking to Claude about their training, and caps a leaked or
-- runaway client at a few thousand small reads a day. Keyed on the user,
-- not on the OAuth client: the ceiling is on what one runner's data can be
-- made to cost, and a second connected client must not double it.
--
-- The day bucket is checked first, so a caller who has spent both is told
-- the binding wait. Both checks run inside one exception block that rolls
-- back on a refusal, so a refused call spends nothing in either window (the
-- direct-message rail's semantics, where the trigger's raise does the same):
-- without it a burst refusal would still have spent a slot of the day.
--
-- Refused with 42501 when the token's grant session is gone
-- (private.mcp_session_live()) or there is no user: the function never
-- counts for a caller the connector's policies would read nothing for.
--
-- Lock: CREATE FUNCTION and grants are catalogue-only; no table is touched.

create or replace function public.mcp_spend_tool_call()
returns table (allowed boolean, retry_after_seconds integer)
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_allowed boolean;
  v_retry integer := 0;
begin
  if v_user is null or not private.mcp_session_live() then
    raise exception 'mcp_spend_tool_call: no live connector session'
      using errcode = '42501';
  end if;

  begin
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from check_rate_limit(v_user, 'mcp_tool_call_day', 1000, 86400) c;
    if v_allowed then
      select c.allowed, c.retry_after_seconds into v_allowed, v_retry
        from check_rate_limit(v_user, 'mcp_tool_call_burst', 30, 60) c;
    end if;
    if not v_allowed then
      raise exception 'mcp tool call refused' using errcode = 'P0429';
    end if;
  exception when sqlstate 'P0429' then
    return query select false, v_retry;
    return;
  end;

  return query select true, 0;
end;
$$;

revoke execute on function public.mcp_spend_tool_call() from public, anon, authenticated;
grant execute on function public.mcp_spend_tool_call() to mcp_connector, service_role;
