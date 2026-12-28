-- Pins 20280726600000 (decisions § 3543): the consent page can say how much the
-- app behind a request Auth approved by itself may change now.
--
--   1. The runner's own open approved request answers the level in force for
--      its own app, whatever the other connected apps are at.
--   2. Every other request, and an app removed since, is refused and never
--      answered with a level.
--   3. A connected app's token, anon and the connector's role cannot ask, and
--      with the switch off nobody is told a level.
begin;
select plan(24);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5f100000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@reqlevel.local', '', now(), now()),
  ('5f100000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@reqlevel.local', '', now(), now());
insert into private.feature_flags (name, enabled) values ('connected_app_levels', true)
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '5f100000-0000-4000-8000-0000000000' || c.id, 'registration_type', 'dynamic',
         'redirect_uris', 'https://app.example/callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Same name',
         'client_type', 'public', 'token_endpoint_auth_method', 'none',
         'created_at', now(), 'updated_at', now()))).*
  from unnest(array['c1', 'c2', 'c3', 'c4', 'c5']) as c(id);
-- The runner has c1 to c4. The other runner has c1 too, at another level.
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
select gen_random_uuid(), ('5f100000-0000-4000-8000-0000000000' || g.owner)::uuid,
       ('5f100000-0000-4000-8000-0000000000' || g.client)::uuid, 'openid', now() - interval '1 day'
  from (values ('a1', 'c1'), ('a1', 'c2'), ('a1', 'c3'), ('a1', 'c4'), ('b2', 'c1')) as g(owner, client);
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select g.user_id, g.client_id, private.mcp_newest_consent_page(), g.granted_at
  from auth.oauth_consents g
 where g.user_id in ('5f100000-0000-4000-8000-0000000000a1', '5f100000-0000-4000-8000-0000000000b2');
-- c4 was given edit under an earlier grant, which no longer counts.
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select ('5f100000-0000-4000-8000-0000000000' || l.owner)::uuid,
       ('5f100000-0000-4000-8000-0000000000' || l.client)::uuid, l.level, now() - l.age
  from (values ('a1', 'c1', 'read', interval '1 day'), ('a1', 'c2', 'edit', interval '1 day'),
               ('a1', 'c4', 'edit', interval '9 days'), ('b2', 'c1', 'edit', interval '1 day')) as l(owner, client, level, age);
insert into auth.oauth_authorizations (id, authorization_id, client_id, user_id, redirect_uri, scope, status, created_at, expires_at)
select gen_random_uuid(), r.name, ('5f100000-0000-4000-8000-0000000000' || r.client)::uuid,
       ('5f100000-0000-4000-8000-0000000000' || r.owner)::uuid, 'https://app.example/callback', 'openid',
       r.status::auth.oauth_authorization_status, now() - interval '10 minutes', now() + r.left_over
  from (values
    ('lvlreq-read', 'c1', 'a1', 'approved', interval '2 minutes'),
    ('lvlreq-edit', 'c2', 'a1', 'approved', interval '2 minutes'),
    ('lvlreq-unset', 'c3', 'a1', 'approved', interval '2 minutes'),
    ('lvlreq-stale', 'c4', 'a1', 'approved', interval '2 minutes'),
    ('lvlreq-unconnected', 'c5', 'a1', 'approved', interval '2 minutes'),
    ('lvlreq-pending', 'c1', 'a1', 'pending', interval '2 minutes'),
    ('lvlreq-denied', 'c1', 'a1', 'denied', interval '2 minutes'),
    ('lvlreq-late', 'c1', 'a1', 'approved', interval '-1 minute'),
    ('lvlreq-rival', 'c1', 'b2', 'approved', interval '2 minutes'),
    ('lvlreq-unread', 'c1', null, 'pending', interval '2 minutes')
  ) as r(name, client, owner, status, left_over);

set local "request.jwt.claims" = '{"sub":"5f100000-0000-4000-8000-0000000000a1","role":"authenticated"}';
set local role authenticated;

-- ── 1. The runner's own request ──
select is(connector_request_app_level('lvlreq-read'), 'read', 'a request answers its own app''s level');
select is(connector_request_app_level('lvlreq-edit'), 'edit', 'and another request the other app''s');
select is(connector_request_app_level('lvlreq-unset'), 'add', 'an app nobody chose for is at add, what it can do');
select is(connector_request_app_level('lvlreq-stale'), 'add', 'edit given under an earlier grant is not claimed');
select is(connector_request_app_name('lvlreq-read'), 'Same name', 'the name is still answered through the shared lookup');

-- ── 2. Every other request ──
select throws_ok($$ select connector_request_app_level('lvlreq-pending') $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'a waiting request is refused');
select throws_ok($$ select connector_request_app_level('lvlreq-denied') $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'a denied one');
select throws_ok($$ select connector_request_app_level('lvlreq-late') $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'an expired one');
select throws_ok($$ select connector_request_app_level('lvlreq-rival') $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'another runner''s reads as an unknown one');
select throws_ok($$ select connector_request_app_level('lvlreq-unread') $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'so does one no runner has opened');
select throws_ok($$ select connector_request_app_level('nothing') $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'an unknown id');
select throws_ok($$ select connector_request_app_level(null) $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'and no id');
select throws_ok($$ select connector_request_app_level('lvlreq-unconnected') $$, '42501',
  'connector_request_app_level: the app behind that request is not connected', 'an app with no grant has no level');
reset role;
update auth.oauth_consents set revoked_at = now()
 where user_id = '5f100000-0000-4000-8000-0000000000a1' and client_id = '5f100000-0000-4000-8000-0000000000c2';
set local role authenticated;
select throws_ok($$ select connector_request_app_level('lvlreq-edit') $$, '42501',
  'connector_request_app_level: the app behind that request is not connected', 'nor has one removed since');

-- ── 3. Who may ask, and when ──
set local "request.jwt.claims" = '{"sub":"5f100000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is(connector_request_app_level('lvlreq-rival'), 'edit', 'the other runner is told their own level for the same app');
select throws_ok($$ select connector_request_app_level('lvlreq-read') $$, '42501',
  'connector_request_app_level: no open request of yours has that id', 'and not the first runner''s');
set local "request.jwt.claims" = '{"sub":"5f100000-0000-4000-8000-0000000000a1","role":"authenticated","client_id":"5f100000-0000-4000-8000-0000000000c1"}';
select throws_ok($$ select connector_request_app_level('lvlreq-read') $$, '42501',
  'connector_request_app_level: only the runner''s own session may do this', 'a token that names a client cannot ask');
set local "request.jwt.claims" = '{"role":"authenticated"}';
select throws_ok($$ select connector_request_app_level('lvlreq-read') $$, '42501',
  'connector_request_app_level: only the runner''s own session may do this', 'nor can a session with no runner');
reset role;
select ok(has_function_privilege('authenticated', 'public.connector_request_app_level(text)', 'execute'), 'a signed-in runner may ask');
select ok(not has_function_privilege('anon', 'public.connector_request_app_level(text)', 'execute'), 'anon may not');
select ok(not has_function_privilege('mcp_connector', 'public.connector_request_app_level(text)', 'execute'), 'nor the connector''s role');
select ok(not has_function_privilege('authenticated', 'private.approved_request_client(text, text)', 'execute'),
  'the client id behind a request is given to nobody');

update private.feature_flags set enabled = false where name = 'connected_app_levels';
set local "request.jwt.claims" = '{"sub":"5f100000-0000-4000-8000-0000000000a1","role":"authenticated"}';
set local role authenticated;
select throws_ok($$ select connector_request_app_level('lvlreq-read') $$, '0A000', null, 'switched off, no level is told');
select throws_ok($$ select connector_request_app_level('nothing') $$, '0A000', null, 'whatever the id');

select * from finish();
rollback;
