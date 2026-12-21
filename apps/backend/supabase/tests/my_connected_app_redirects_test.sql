-- Pins public.my_connected_app_redirects() (migration
-- 20280319120000_my_connected_app_redirects.sql, issue #1672): the Connected
-- apps card's redirect hosts. Signed-in runners only, their own consents only,
-- and never the connector role.

begin;

select plan(6);

select ok(
  has_function_privilege('authenticated', 'public.my_connected_app_redirects()', 'execute'),
  'a signed-in runner can ask for their own connected apps'' redirects'
);
select ok(
  not has_function_privilege('anon', 'public.my_connected_app_redirects()', 'execute'),
  'a signed-out caller cannot'
);
select ok(
  not has_function_privilege('mcp_connector', 'public.my_connected_app_redirects()', 'execute'),
  'a connected app''s own token cannot list the runner''s other apps'
);

insert into auth.users (id, email, encrypted_password, email_confirmed_at, instance_id, aud, role, is_anonymous)
values
  ('a99c0000-0000-4000-8000-0000000000e1', 'redirects-a@example.com', '', now(),
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', false),
  ('a99c0000-0000-4000-8000-0000000000e2', 'redirects-b@example.com', '', now(),
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', false);

insert into auth.oauth_clients (id, registration_type, client_type, token_endpoint_auth_method, redirect_uris, grant_types, client_name)
values
  ('7d1e2c3b-0000-4000-8000-0000000000e1', 'dynamic', 'public', 'none', 'https://claude.ai/api/mcp/auth_callback',
   'authorization_code,refresh_token', 'Claude'),
  ('7d1e2c3b-0000-4000-8000-0000000000e2', 'dynamic', 'public', 'none', 'https://evil.example/cb',
   'authorization_code,refresh_token', 'Claude'),
  ('7d1e2c3b-0000-4000-8000-0000000000e3', 'dynamic', 'public', 'none', 'https://other.example/cb',
   'authorization_code,refresh_token', 'Other');

insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at, revoked_at)
values
  ('7d1e2c3b-0000-4000-8000-0000000000f1', 'a99c0000-0000-4000-8000-0000000000e1',
   '7d1e2c3b-0000-4000-8000-0000000000e1', 'openid', now(), null),
  ('7d1e2c3b-0000-4000-8000-0000000000f2', 'a99c0000-0000-4000-8000-0000000000e1',
   '7d1e2c3b-0000-4000-8000-0000000000e2', 'openid', now(), now()),
  ('7d1e2c3b-0000-4000-8000-0000000000f3', 'a99c0000-0000-4000-8000-0000000000e2',
   '7d1e2c3b-0000-4000-8000-0000000000e3', 'openid', now(), null);

set local request.jwt.claims to '{"sub":"a99c0000-0000-4000-8000-0000000000e1","role":"authenticated"}';
set local role authenticated;
select is(
  (select array_agg(client_id::text order by client_id) from public.my_connected_app_redirects()),
  array['7d1e2c3b-0000-4000-8000-0000000000e1'],
  'a runner sees only their own still-connected apps'
);
select ok(
  (select redirect_uris from public.my_connected_app_redirects()) like '%claude.ai/api/mcp/auth_callback%',
  'with the redirect URIs Auth holds'
);
reset role;

set local request.jwt.claims to '{"sub":"a99c0000-0000-4000-8000-0000000000ff","role":"authenticated"}';
set local role authenticated;
select is(
  (select count(*)::int from public.my_connected_app_redirects()),
  0,
  'a runner with no connected apps gets no rows'
);
reset role;
select set_config('request.jwt.claims', '', true);

select * from finish();
rollback;
