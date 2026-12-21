-- The data export reads the apps the subject connected, removed ones
-- included, and nobody else's (migration 20280319110000, issue #1672 N6).

begin;

select plan(6);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-00000000f301', 'authenticated', 'authenticated',
   'subject@appexport.local', '', now(), now()),
  ('00000000-0000-0000-0000-00000000f302', 'authenticated', 'authenticated',
   'other@appexport.local', '', now(), now());

-- Newer Auth releases require token_endpoint_auth_method and older ones have no
-- such column; a key the table lacks is ignored here, so one fixture fits both.
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', c.id, 'registration_type', 'dynamic', 'redirect_uris', c.redirect_uri,
         'grant_types', 'authorization_code,refresh_token', 'client_name', c.client_name,
         'client_type', 'public', 'token_endpoint_auth_method', 'none',
         'created_at', now(), 'updated_at', now()))).*
  from (values
    ('00000000-0000-0000-0000-0000000000a1', 'https://claude.ai/api/mcp/auth_callback', 'Claude'),
    ('00000000-0000-0000-0000-0000000000a2', 'http://localhost:33418/callback', '  ')
  ) as c(id, redirect_uri, client_name);

insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at, revoked_at)
values
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-00000000f301',
   '00000000-0000-0000-0000-0000000000a1', 'openid email', '2028-03-01 10:00+00', null),
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-00000000f301',
   '00000000-0000-0000-0000-0000000000a2', 'openid', '2028-03-02 10:00+00', '2028-03-05 10:00+00'),
  ('00000000-0000-0000-0000-0000000000b3', '00000000-0000-0000-0000-00000000f302',
   '00000000-0000-0000-0000-0000000000a1', 'openid', '2028-03-03 10:00+00', null);

select is(
  (select array_agg(client_id::text order by id)
   from export_connected_apps('00000000-0000-0000-0000-00000000f301')),
  array['00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2'],
  'the subject gets every app they connected, the removed one included'
);
select is(
  (select row(client_name, scopes, granted_at, revoked_at)::text
   from export_connected_apps('00000000-0000-0000-0000-00000000f301')
   where id = '00000000-0000-0000-0000-0000000000b1'),
  row('Claude'::text, 'openid email'::text, '2028-03-01 10:00+00'::timestamptz, null::timestamptz)::text,
  'with the app''s name, the scopes and when it was granted'
);
select is(
  (select row(client_name, revoked_at)::text
   from export_connected_apps('00000000-0000-0000-0000-00000000f301')
   where id = '00000000-0000-0000-0000-0000000000b2'),
  row(null::text, '2028-03-05 10:00+00'::timestamptz)::text,
  'a removed app carries when it was removed, and a blank name reads as none'
);
select is(
  (select count(*)::int
   from export_connected_apps('00000000-0000-0000-0000-00000000f301')
   where id = '00000000-0000-0000-0000-0000000000b3'),
  0, 'and nobody else''s'
);
select ok(
  not has_function_privilege('anon', 'public.export_connected_apps(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'public.export_connected_apps(uuid)', 'EXECUTE'),
  'export_connected_apps is not executable by anon or authenticated'
);
select ok(
  has_function_privilege('service_role', 'public.export_connected_apps(uuid)', 'EXECUTE'),
  'the export workers may call it'
);

select * from finish();
rollback;
