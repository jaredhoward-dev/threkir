-- Where a connected app's request was answered (issue #1684 P3.3, decisions
-- § 3566).
--
-- A request can be answered on Threkir's own screen (public.answer_change_request)
-- or, with `mcp_chat_question` on, in the chat (public.mcp_answer_change_request).
-- Both run private.answer_change_request_as, which now writes which one it was,
-- so "Changed by <app>" under Waiting for you can say the runner approved it in
-- the chat.
--
--   * change_requests.answered_in: 'app' or 'chat'; null until answered, and
--     for a request answered before this migration or closed by anything but
--     the runner's answer (the app's level lowered, the purge).
--   * The chat is told apart by the caller's token: a connector's token names
--     its client (private.request_client_id()), and the runner's own session
--     names none. private.change_request_caller refuses a token with a client,
--     and private.mcp_food_request_gate refuses one without, so neither public
--     function can record the other's value. Neither is replaced here.
--   * public.list_change_requests returns it. A new column changes the
--     function's row type, which `create or replace` refuses, so it is dropped
--     and made again with the grants it had (20280430100000).
--
-- Replaced, each from its latest definition: private.answer_change_request_as
-- (20280728200000) and public.list_change_requests (20280602100000).
--
-- Lock: a nullable column with no default and its CHECK on a table no switch
-- lets anything into yet (not one of the guarded tables), and functions
-- (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

alter table public.change_requests
  add column answered_in text
    constraint change_requests_answered_in_check check (answered_in in ('app', 'chat'));

comment on column public.change_requests.answered_in is
  'Where the runner answered: ''app'' on Threkir''s own screen, ''chat'' through the connector''s question. Null until answered (decisions § 3566).';

-- From 20280728200000, plus where the answer was given.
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
  v_answered_in constant text := case when private.request_client_id() is null then 'app' else 'chat' end;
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
  -- Every way out below is the runner's answer, so one write covers them all.
  update public.change_requests c set answered_in = v_answered_in where c.id = p_id;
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

-- From 20280602100000, plus answered_in.
drop function public.list_change_requests();

create function public.list_change_requests()
returns table (
  id uuid,
  app_name text,
  item_kind text,
  item_id uuid,
  item_name text,
  item_date timestamptz,
  action text,
  before jsonb,
  after jsonb,
  status text,
  created_at timestamptz,
  expires_at timestamptz,
  answered_in text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := private.change_request_caller('list_change_requests');
  v_trash boolean := private.recently_deleted_enabled();
  v_run_trash boolean := private.recently_deleted_runs_enabled();
begin
  return query
  select c.id, private.connected_app_name(v_uid, c.client_id), c.item_kind, c.item_id, c.item_name, c.item_date,
         c.action, c.before, c.after, c.status, c.created_at, private.change_request_expires_at(c), c.answered_in
    from public.change_requests c
   where c.user_id = v_uid
     and c.status in ('waiting', 'applied')
     and private.change_request_expires_at(c) > now()
     and (c.status = 'applied' or private.change_request_app_may(c.client_id))
     and case when c.action = 'delete' then v_trash and (c.item_kind <> 'run' or v_run_trash)
              when c.status = 'applied' then c.applied_fingerprint = private.change_item_fingerprint(c)
              else true end
   order by c.created_at desc, c.id
   limit 100;
end;
$$;

revoke execute on function public.list_change_requests() from public, anon;
grant execute on function public.list_change_requests() to authenticated;
