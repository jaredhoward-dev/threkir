-- Where each of the signed-in runner's connected apps sends them back to
-- (issue #1672 review 14). Supabase Auth's grant list gives a client's id, name
-- and date but not its redirect URIs, and a name is whatever the registrant
-- typed, so two apps both called "Claude" could not be told apart on the
-- Connected apps card. The redirect host is the one fact about a client its
-- registration cannot fake (the consent screen shows the same thing).
--
-- Only the caller's own active consents, read from auth.uid(), never a
-- parameter. Auth owns the tables and an older Auth has none, so a missing
-- table or column answers no rows and the card shows no host.

create or replace function public.my_connected_app_redirects()
returns table (client_id uuid, redirect_uris text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    return;
  end if;
  return query
    select c.id, c.redirect_uris::text
      from auth.oauth_consents oc
      join auth.oauth_clients c on c.id = oc.client_id
     where oc.user_id = auth.uid()
       and oc.revoked_at is null;
exception when undefined_table or undefined_column then
  return;
end;
$$;

revoke execute on function public.my_connected_app_redirects() from public, anon;
grant execute on function public.my_connected_app_redirects() to authenticated, service_role;

comment on function public.my_connected_app_redirects() is
  'The signed-in runner''s connected apps and their registered redirect URIs as text, for the Connected apps card to show where each sends them back to. Own active consents only (issue #1672).';
