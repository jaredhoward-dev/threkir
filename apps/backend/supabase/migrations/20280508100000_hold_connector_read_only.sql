-- "Read only" is kept before an app is approved (issue #1684 P3.2,
-- decisions § 3236).
--
-- Auth has to hold an approval before public.set_connector_level() takes a
-- level for it, and no row reads as 'add'. A page that died in between left the
-- app at 'add' for a runner who had chosen 'read'. The consent page now calls
-- public.hold_connector_read_only() first, for the request it is about to
-- approve. A 'read' row holds whatever approval follows it (§ 3216), so nothing
-- that happens after can give the app more. The other two choices need no hold:
-- an unsaved one is 'add' or less.
--
-- Lock: a new function only.

set local lock_timeout = '5s';

create function public.hold_connector_read_only(p_authorization_id text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_client uuid;
begin
  perform private.connector_levels_caller('hold_connector_read_only');

  select a.client_id into v_client
    from auth.oauth_authorizations a
   where a.authorization_id = p_authorization_id
     and a.user_id = v_uid
     and a.status::text = 'pending';
  if not found then
    raise exception 'hold_connector_read_only: no request of yours with that id is waiting' using errcode = '42501';
  end if;

  insert into private.connector_app_levels as l (user_id, client_id, level, granted_at, set_at)
  values (v_uid, v_client, 'read', now(), now())
  on conflict (user_id, client_id) do update
    set level = excluded.level,
        granted_at = excluded.granted_at,
        set_at = excluded.set_at;
end;
$$;

comment on function public.hold_connector_read_only(text) is
  'Makes the app behind one of the signed-in runner''s waiting authorization requests read-only before the request '
  'is approved. A connected app''s own token is refused (decisions § 3236).';

revoke execute on function public.hold_connector_read_only(text) from public, anon;
grant execute on function public.hold_connector_read_only(text) to authenticated;
