-- The chat question says times on the runner's own clock (issue #1684,
-- decisions § 3567).
--
-- public.mcp_change_question now also returns `time_zone`, the runner's own
-- zone from their settings (null when they have none), so the connector can
-- say a food log entry's day and a changed time in that zone and not as the
-- stored UTC instant. Amounts need nothing from here: the food log stores each
-- in one fixed unit (kcal, grams, milligrams) and the connector names it.
--
-- Replaced from its latest definition: public.mcp_change_question
-- (20280728200000), changed only by the `time_zone` key. Its list of kinds is
-- as it was.
--
-- SQLSTATE: MCPF1 switched off, revoked or not allowed.
--
-- Lock: functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create or replace function public.mcp_change_question(p_id uuid)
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
  if not private.mcp_chat_question_enabled() or not private.health_data_consented(v_uid) then
    return null;
  end if;
  return (
    select jsonb_build_object(
             'item_kind', c.item_kind,
             'action', c.action,
             'item_name', c.item_name,
             'item_date', c.item_date,
             'before', coalesce(c.before, '{}'::jsonb),
             'after', coalesce(c.after, '{}'::jsonb),
             'time_zone', (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = v_uid))
      from public.change_requests c
     where c.id = p_id and c.user_id = v_uid and c.client_id = private.request_client_id()
       and c.status = 'waiting' and private.change_request_expires_at(c) > now()
       and c.item_kind in ('food'));
end;
$$;

revoke execute on function public.mcp_change_question(uuid) from public, anon, authenticated;
grant execute on function public.mcp_change_question(uuid) to mcp_connector, service_role;
