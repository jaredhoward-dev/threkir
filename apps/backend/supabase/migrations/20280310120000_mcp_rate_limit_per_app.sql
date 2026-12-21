-- One connected app cannot use up a runner's whole day of connector calls
-- (issue #1672 N5, decisions § 3114).
--
-- mcp_spend_tool_call counted every call against the runner only, so a looping
-- client spent the 1000 a day and the runner's other apps were refused until
-- midnight UTC. Each OAuth client now also has its own day bucket inside the
-- runner's:
--
--   mcp_tool_call_app_day:<md5 of client_id>    600 / 86400 s
--   mcp_tool_call_day                          1000 / 86400 s, per runner
--   mcp_tool_call_burst                          30 / 60 s, per runner
--
-- 600 is still some sixty research turns a day for a runner with one app, and
-- leaves 400 for the others when one runs away. The ceiling on the runner
-- stays (decisions § 3043): a second app must not double what one runner's
-- data can be made to cost. The minute stays per runner too, since a spent
-- minute is back within the minute. The client is the token's own client_id
-- claim, hashed because a bucket name should not carry a client-chosen length.
--
-- The app's bucket is checked first, so a runaway app is refused before it
-- reaches the runner's. As before, a refusal rolls back, so a refused call
-- spends nothing in any bucket. A token with no client_id is refused: every
-- connector token carries one.
--
-- Lock: CREATE OR REPLACE FUNCTION is catalogue-only.

create or replace function public.mcp_spend_tool_call()
returns table (allowed boolean, retry_after_seconds integer)
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_client text := nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'client_id';
  v_allowed boolean;
  v_retry integer := 0;
begin
  if v_user is null or coalesce(v_client, '') = '' or not private.mcp_session_live() then
    raise exception 'mcp_spend_tool_call: no live connector session'
      using errcode = '42501';
  end if;

  begin
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from check_rate_limit(v_user, 'mcp_tool_call_app_day:' || md5(v_client), 600, 86400) c;
    if v_allowed then
      select c.allowed, c.retry_after_seconds into v_allowed, v_retry
        from check_rate_limit(v_user, 'mcp_tool_call_day', 1000, 86400) c;
    end if;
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
