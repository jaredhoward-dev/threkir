-- Pins 20280627130000 (decisions § 3405): the consent page can name the app
-- behind a request Auth approved by itself.
--
--   1. The runner's own open approved request answers its own app's name,
--      cleaned, whichever other apps are connected.
--   2. A waiting, denied, expired, used or unknown request, and another
--      runner's, are refused alike.
--   3. A connected app's token, anon and the connector's role cannot ask.
begin;
select plan(17);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@reqname.local', '', now(), now()),
  ('5f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@reqname.local', '', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', c.id, 'registration_type', 'dynamic', 'redirect_uris', 'https://app.example/callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', c.name,
         'client_type', 'public', 'token_endpoint_auth_method', 'none',
         'created_at', now(), 'updated_at', now()))).*
  from (values
    ('5f000000-0000-4000-8000-0000000000c1', 'First tool'),
    ('5f000000-0000-4000-8000-0000000000c2', E'  Second\u200B \n tool '),
    ('5f000000-0000-4000-8000-0000000000c3', null)
  ) as c(id, name);
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at) values
  ('5f000000-0000-4000-8000-0000000000d1', '5f000000-0000-4000-8000-0000000000a1', '5f000000-0000-4000-8000-0000000000c1', 'openid', now()),
  ('5f000000-0000-4000-8000-0000000000d2', '5f000000-0000-4000-8000-0000000000a1', '5f000000-0000-4000-8000-0000000000c2', 'openid', now());
insert into auth.oauth_authorizations (id, authorization_id, client_id, user_id, redirect_uri, scope, status, created_at, expires_at)
select gen_random_uuid(), r.name, r.client::uuid, r.owner::uuid, 'https://app.example/callback', 'openid',
       r.status::auth.oauth_authorization_status, now() - interval '10 minutes', now() + r.left_over
  from (values
    ('req-first', '5f000000-0000-4000-8000-0000000000c1', '5f000000-0000-4000-8000-0000000000a1', 'approved', interval '2 minutes'),
    ('req-second', '5f000000-0000-4000-8000-0000000000c2', '5f000000-0000-4000-8000-0000000000a1', 'approved', interval '2 minutes'),
    ('req-nameless', '5f000000-0000-4000-8000-0000000000c3', '5f000000-0000-4000-8000-0000000000a1', 'approved', interval '2 minutes'),
    ('req-pending', '5f000000-0000-4000-8000-0000000000c1', '5f000000-0000-4000-8000-0000000000a1', 'pending', interval '2 minutes'),
    ('req-denied', '5f000000-0000-4000-8000-0000000000c1', '5f000000-0000-4000-8000-0000000000a1', 'denied', interval '2 minutes'),
    ('req-late', '5f000000-0000-4000-8000-0000000000c1', '5f000000-0000-4000-8000-0000000000a1', 'approved', interval '-1 minute'),
    ('req-used', '5f000000-0000-4000-8000-0000000000c1', '5f000000-0000-4000-8000-0000000000a1', 'approved', interval '2 minutes'),
    ('req-rival', '5f000000-0000-4000-8000-0000000000c1', '5f000000-0000-4000-8000-0000000000b2', 'approved', interval '2 minutes'),
    ('req-unread', '5f000000-0000-4000-8000-0000000000c1', null, 'pending', interval '2 minutes')
  ) as r(name, client, owner, status, left_over);

set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
set local role authenticated;

-- ── 1. The runner's own request ──
select is(connector_request_app_name('req-first'), 'First tool', 'a request names its own app');
select is(connector_request_app_name('req-second'), 'Second tool', 'and another request the other one, cleaned');
select is(connector_request_app_name('req-nameless'), null, 'an app that registered no name has none');

-- ── 2. Every other request ──
select is(connector_request_app_name('req-used'), 'First tool', 'a request answers until its code is used');
reset role;
delete from auth.oauth_authorizations where authorization_id = 'req-used';
set local role authenticated;
select throws_ok($$ select connector_request_app_name('req-used') $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'and is refused once Auth has deleted it');
select throws_ok($$ select connector_request_app_name('req-pending') $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'a waiting request is Auth''s to describe');
select throws_ok($$ select connector_request_app_name('req-denied') $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'a denied one is refused');
select throws_ok($$ select connector_request_app_name('req-late') $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'an expired one too');
select throws_ok($$ select connector_request_app_name('req-rival') $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'another runner''s reads as an unknown one');
select throws_ok($$ select connector_request_app_name('req-unread') $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'so does one no runner has opened');
select throws_ok($$ select connector_request_app_name('nothing') $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'an unknown id is refused');
select throws_ok($$ select connector_request_app_name(null) $$, '42501',
  'connector_request_app_name: no open request of yours has that id', 'and no id');

-- ── 3. Who may ask ──
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000a1","role":"authenticated","client_id":"5f000000-0000-4000-8000-0000000000c1"}';
select throws_ok($$ select connector_request_app_name('req-first') $$, '42501',
  'connector_request_app_name: only the runner''s own session may ask', 'a token that names a client cannot ask');
set local "request.jwt.claims" = '{"role":"authenticated"}';
select throws_ok($$ select connector_request_app_name('req-first') $$, '42501',
  'connector_request_app_name: only the runner''s own session may ask', 'nor can a session with no runner');
reset role;
select ok(has_function_privilege('authenticated', 'public.connector_request_app_name(text)', 'execute'), 'a signed-in runner may ask');
select ok(not has_function_privilege('anon', 'public.connector_request_app_name(text)', 'execute'), 'anon may not');
select ok(not has_function_privilege('mcp_connector', 'public.connector_request_app_name(text)', 'execute'), 'nor the connector''s role');

select * from finish();
rollback;
