-- Threkir's own question in the chat (issue #1684 P3.3, decisions § 3563).
--
-- A request a connected app files still waits under "Waiting for you". With
-- the new `mcp_chat_question` switch on (off until the owner turns it on in
-- apps/backend/ops/prod_config.json), the connector may also show the runner
-- the request as a form in the chat, and record their yes or no.
--
--   * private.answer_change_request_as holds the approval: the body of
--     public.answer_change_request as 20280602100000 left it, with the runner
--     passed in. public.answer_change_request (the app's screen) and
--     public.mcp_answer_change_request (the chat) both call it, so expiry, the
--     fingerprint, the app's level, the trash and the caps are one code path.
--   * public.mcp_answer_change_request answers only the calling app's own
--     waiting request, for the token's own runner, while the switch is on.
--   * public.mcp_change_question reads what the question shows from the stored
--     request, for the same request only, and only for the kinds whose stored
--     values the app that asked may already read ('food': list_food_log). Any
--     other kind answers null, and the request waits in Threkir.
--     It answers null while the switch is off too, so the connector asks
--     nothing; the switch gates no tool, so it is not in mcp_tool_flags.
--
-- Replaced from its latest definition: public.answer_change_request
-- (20280602100000).
--
-- SQLSTATE: MCPF1 switched off, revoked or not allowed.
--
-- Lock: functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create or replace function private.mcp_chat_question_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_chat_question', auth.uid());
$$;

revoke execute on function private.mcp_chat_question_enabled() from public, anon, authenticated;
grant execute on function private.mcp_chat_question_enabled() to service_role;

-- The body of public.answer_change_request from 20280602100000, unchanged but
-- for the runner being passed in.
create or replace function private.answer_change_request_as(p_uid uuid, p_id uuid, p_approve boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_request public.change_requests;
  v_original jsonb;
begin
  if p_uid is null then
    raise exception 'answer_change_request: no runner' using errcode = '42501';
  end if;
  if p_approve is null then
    raise exception 'answer_change_request: say yes or no' using errcode = 'invalid_parameter_value';
  end if;
  -- mcp_log_gym_workout's own lock, taken first as it takes it, so an app cannot
  -- log a workout between the check for an overlap and the change.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || p_uid, 0));
  perform private.lock_change_requests(p_uid);
  select c.* into v_request from public.change_requests c where c.id = p_id and c.user_id = p_uid;
  perform private.lock_change_item(v_request);
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = p_uid and c.status = 'waiting'
     for update;
  if not found then
    return 'not_found';
  end if;
  if private.change_request_expires_at(v_request) <= now() then
    return 'expired';
  end if;
  if not p_approve then
    perform private.close_change_request(p_id, 'refused');
    return 'refused';
  end if;
  if not private.change_request_app_may(v_request.client_id) then
    perform private.close_change_request(p_id, 'refused');
    return 'not_found';
  end if;
  if v_request.fingerprint is distinct from private.change_item_fingerprint(v_request) then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;

  if v_request.action = 'delete' then
    perform private.require_recently_deleted();
    if v_request.item_kind = 'run' and not private.recently_deleted_runs_enabled() then
      raise exception 'recently deleted is not switched on for runs' using errcode = 'feature_not_supported';
    end if;
    -- First, because the item's deletion drops the requests still waiting on it.
    update public.change_requests c set status = 'applied', answered_at = now() where c.id = p_id;
    if private.put_in_trash(p_uid, v_request.item_kind, v_request.item_id) is null then
      raise exception 'answer_change_request: % was not put in the trash', v_request.item_id;
    end if;
    return 'applied';
  end if;

  v_original := private.apply_change_edit(v_request);
  if v_original is null then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;
  update public.change_requests c
     set status = 'applied', answered_at = now(), original = v_original,
         applied_fingerprint = private.change_item_fingerprint(v_request)
   where c.id = p_id;
  return 'applied';
end;
$$;

revoke execute on function private.answer_change_request_as(uuid, uuid, boolean) from public, anon, authenticated, service_role;

create or replace function public.answer_change_request(p_id uuid, p_approve boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.change_request_caller('answer_change_request');
begin
  return private.answer_change_request_as(v_uid, p_id, p_approve);
end;
$$;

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
             'after', coalesce(c.after, '{}'::jsonb))
      from public.change_requests c
     where c.id = p_id and c.user_id = v_uid and c.client_id = private.request_client_id()
       and c.status = 'waiting' and private.change_request_expires_at(c) > now()
       and c.item_kind in ('food'));
end;
$$;

create or replace function public.mcp_answer_change_request(p_id uuid, p_approve boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_food_request_gate();
begin
  -- The level first, as every write the connector can call checks it.
  perform private.mcp_require_level('edit');
  if not private.mcp_chat_question_enabled() then
    raise exception 'Answering a request in the chat is not switched on.' using errcode = 'MCPF1';
  end if;
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to let a connected app ask to change food.' using errcode = 'MCPF1';
  end if;
  if not exists (select 1 from public.change_requests c
                  where c.id = p_id and c.user_id = v_uid and c.client_id = private.request_client_id()
                    and c.status = 'waiting' and c.item_kind in ('food')) then
    return jsonb_build_object('result', 'not_found');
  end if;
  return jsonb_build_object('result', private.answer_change_request_as(v_uid, p_id, p_approve));
end;
$$;

revoke execute on function public.mcp_change_question(uuid) from public, anon, authenticated;
revoke execute on function public.mcp_answer_change_request(uuid, boolean) from public, anon, authenticated;
grant execute on function public.mcp_change_question(uuid) to mcp_connector, service_role;
grant execute on function public.mcp_answer_change_request(uuid, boolean) to mcp_connector, service_role;
