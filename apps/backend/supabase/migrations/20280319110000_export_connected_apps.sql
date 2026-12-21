-- Put the apps a runner has connected in the data export (issue #1672 N6).
--
-- A connection is a consent row Supabase Auth keeps in auth.oauth_consents:
-- which app, the scopes, when it was granted and, once removed, when it was
-- revoked. It is the subject's data (Art 15(1)(c): who receives it), but the
-- auth schema is not served over the API, so the export workers read it
-- through this function, one page at a time, as they read every table:
-- `order`, `limit` and `offset` on a GET. Removed connections stay in the
-- answer with their revoked_at, so the archive shows who had access and until
-- when.
--
-- Auth owns those tables and their shape. A database whose Auth has no OAuth
-- server tables answers no rows rather than failing the whole export.
--
-- Service role only. Locks: a new function.

create or replace function public.export_connected_apps(p_user_id uuid)
returns table (
  id uuid,
  client_id uuid,
  client_name text,
  scopes text,
  granted_at timestamptz,
  revoked_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return query
    select oc.id, oc.client_id, nullif(btrim(c.client_name), ''), oc.scopes::text, oc.granted_at, oc.revoked_at
      from auth.oauth_consents oc
      left join auth.oauth_clients c on c.id = oc.client_id
     where oc.user_id = p_user_id;
exception when undefined_table or undefined_column then
  return;
end;
$$;

revoke execute on function public.export_connected_apps(uuid) from public, anon, authenticated;
grant execute on function public.export_connected_apps(uuid) to service_role;

comment on function public.export_connected_apps(uuid) is
  'The data export''s connected apps: one row per consent the subject gave an OAuth app in Supabase Auth, removed ones included with revoked_at. Service role only (issue #1672 N6).';
