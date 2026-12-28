-- The consent page can say how much the app behind a repeat request may change
-- (decisions § 3543).
--
-- Auth answers a request from an app approved before with the redirect alone,
-- so the page knew the app's name (§ 3405) and not its id, and could show a
-- level only when every connected app was at the same one.
-- public.connector_request_app_level() reads the request's own row, as the name
-- function does, and answers the level in force for that app. It returns no id.
--
-- The rule for whose request may be read moves into one private function, so
-- the two cannot come to differ. connector_request_app_name() is from
-- 20280627130000_connector_names.sql, with that lookup taken out.
--
-- Lock: functions only.

set local lock_timeout = '5s';

create function private.approved_request_client(p_authorization_id text, p_function text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_client uuid;
begin
  if v_uid is null or private.request_client_id() is not null then
    raise exception '%: only the runner''s own session may ask', p_function using errcode = '42501';
  end if;

  select a.client_id into v_client
    from auth.oauth_authorizations a
   where a.authorization_id = p_authorization_id
     and a.user_id = v_uid
     and a.status::text = 'approved'
     and a.expires_at > now();
  if not found then
    raise exception '%: no open request of yours has that id', p_function using errcode = '42501';
  end if;
  return v_client;
end;
$$;

comment on function private.approved_request_client(text, text) is
  'The client behind one of the signed-in runner''s own open, already approved authorization requests. Every other id '
  'is refused alike, and so is a connected app''s token (decisions § 3405, § 3543).';

revoke execute on function private.approved_request_client(text, text) from public, anon, authenticated;

create or replace function public.connector_request_app_name(p_authorization_id text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return private.oauth_client_name(
    private.approved_request_client(p_authorization_id, 'connector_request_app_name')::text);
end;
$$;

create function public.connector_request_app_level(p_authorization_id text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_client uuid;
  v_level text;
begin
  -- First, so a page where levels are off learns that whatever became of the request.
  perform private.connector_levels_caller('connector_request_app_level');
  v_client := private.approved_request_client(p_authorization_id, 'connector_request_app_level');
  select g.level into v_level
    from private.connector_grants() g
   where g.client_id = v_client;
  -- Removed since Auth approved the request. 'add' would be a guess.
  if v_level is null then
    raise exception 'connector_request_app_level: the app behind that request is not connected' using errcode = '42501';
  end if;
  return v_level;
end;
$$;

comment on function public.connector_request_app_level(text) is
  'How much the app behind one of the signed-in runner''s own open, already approved authorization requests may change '
  'now: read, add or edit. Refuses the ids connector_request_app_name() refuses, and raises feature_not_supported '
  'while connected_app_levels is off (decisions § 3543).';

revoke execute on function public.connector_request_app_level(text) from public, anon;
grant execute on function public.connector_request_app_level(text) to authenticated;
