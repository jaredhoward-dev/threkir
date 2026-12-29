-- How a request filed from the chat stands, read by its id (issue #1684,
-- decisions § 3567).
--
-- After the runner answers or closes Threkir's question in the chat, the
-- connector replies with the request's status. It used to read that by sending
-- the request again with the same request_id, and when the first row was gone
-- (a newer request replaced it, or the entry was removed) that filed the
-- request once more. public.mcp_change_request_status reads the status and
-- writes nothing.
--
--   * It answers only for the calling app's own request, for the token's own
--     runner, of the kinds the chat question covers ('food', the list
--     public.mcp_change_question and public.mcp_answer_change_request hold).
--   * It answers one word, the ones the request tools already use: waiting,
--     expired, applied, refused, stale or undone, computed as
--     private.change_request_reply computes it. Nothing the question showed.
--   * Null when there is no such request. It refuses while the
--     `mcp_chat_question` switch is off, as public.mcp_answer_change_request
--     does; the switch gates no tool, so it is not in mcp_tool_flags.
--
-- SQLSTATE: MCPF1 switched off, revoked or not allowed.
--
-- Lock: functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create or replace function public.mcp_change_request_status(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_food_request_gate();
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_chat_question_enabled() then
    raise exception 'Answering a request in the chat is not switched on.' using errcode = 'MCPF1';
  end if;
  return (
    select jsonb_build_object(
             'status', case when c.status = 'waiting' and private.change_request_expires_at(c) <= now() then 'expired' else c.status end)
      from public.change_requests c
     where c.id = p_id and c.user_id = v_uid and c.client_id = private.request_client_id()
       and c.item_kind in ('food'));
end;
$$;

revoke execute on function public.mcp_change_request_status(uuid) from public, anon, authenticated;
grant execute on function public.mcp_change_request_status(uuid) to mcp_connector, service_role;
