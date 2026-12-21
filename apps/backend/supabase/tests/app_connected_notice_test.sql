-- Pins the "an app was connected" notice's database half (migration
-- 20280319100000_app_connected_notice.sql, docs/features/email.md § Security
-- emails, issue #1672 K1):
--
--   * connecting an app enqueues one `security_email` job, template
--     `app_connected`, carrying the app's name as Auth holds it (empty when
--     unknown) and the UTC time;
--   * anonymous users and a missing user or client enqueue nothing;
--   * no client role can call the enqueue helper or the trigger function;
--   * the trigger sits on auth.oauth_consents, and through real consent rows:
--     a first connect queues one email, approving again while connected
--     queues none, reconnecting after removal queues one, removing queues
--     none, and a failing enqueue never blocks the consent.

begin;

select plan(15);

insert into auth.users (id, email, encrypted_password, email_confirmed_at, instance_id, aud, role, is_anonymous)
values
  ('a99c0000-0000-4000-8000-00000000000a', 'connect-a@example.com', '', now(),
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', false),
  ('a99c0000-0000-4000-8000-00000000000c', null, '', null,
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', true);

create temporary view connect_jobs as
  select payload from public.jobs
   where kind = 'security_email'
     and payload->>'template' = 'app_connected'
     and payload->>'user_id' like 'a99c0000-%';

select ok(
  private.enqueue_app_connected_notice(
    'a99c0000-0000-4000-8000-00000000000a',
    '7d1e2c3b-0000-4000-8000-000000000001',
    '2028-03-19 08:30:00+00'
  ),
  'connecting an app reports a queued notice'
);

select is(
  (select count(*)::int from connect_jobs),
  1,
  'one security_email job is queued'
);

select is(
  (select payload from connect_jobs),
  jsonb_build_object(
    'user_id', 'a99c0000-0000-4000-8000-00000000000a',
    'template', 'app_connected',
    'app_name', '',
    'connected_at', '2028-03-19T08:30:00Z'
  ),
  'the job names the user, the template, the app (empty when Auth has no name) and the UTC time'
);

select ok(
  not private.enqueue_app_connected_notice(
    'a99c0000-0000-4000-8000-00000000000c',
    '7d1e2c3b-0000-4000-8000-000000000001',
    now()
  ),
  'an anonymous user is not emailed'
);

select ok(
  not private.enqueue_app_connected_notice(null, '7d1e2c3b-0000-4000-8000-000000000001', now())
    and not private.enqueue_app_connected_notice('a99c0000-0000-4000-8000-00000000000a', null, now()),
  'a missing user or client enqueues nothing'
);

select is(
  (select count(*)::int from connect_jobs),
  1,
  'still only the one job'
);

select ok(
  not has_function_privilege('authenticated', 'private.enqueue_app_connected_notice(uuid, text, timestamptz)', 'execute')
    and not has_function_privilege('anon', 'private.enqueue_app_connected_notice(uuid, text, timestamptz)', 'execute'),
  'no client role can queue the notice'
);

select ok(
  not has_function_privilege('authenticated', 'private.oauth_consent_app_connected()', 'execute')
    and not has_function_privilege('anon', 'private.oauth_consent_app_connected()', 'execute'),
  'no client role can call the trigger function'
);

select has_trigger('auth', 'oauth_consents', 'oauth_consents_app_connected',
                   'the notice trigger sits on auth.oauth_consents');

-- ── through real consent rows ──

insert into auth.oauth_clients (id, registration_type, client_type, token_endpoint_auth_method, redirect_uris, grant_types, client_name)
values ('7d1e2c3b-0000-4000-8000-0000000000c1', 'dynamic', 'public', 'none', 'https://claude.ai/api/mcp/auth_callback',
        'authorization_code,refresh_token', 'Claude');

create temporary view connect_jobs_c1 as
  select payload from public.jobs
   where kind = 'security_email'
     and payload->>'template' = 'app_connected'
     and payload->>'user_id' = 'a99c0000-0000-4000-8000-00000000000a'
     and payload->>'app_name' = 'Claude';

insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at, revoked_at)
values ('7d1e2c3b-0000-4000-8000-0000000000d1', 'a99c0000-0000-4000-8000-00000000000a',
        '7d1e2c3b-0000-4000-8000-0000000000c1', 'openid', '2028-03-19 09:00+00', null);

select is(
  (select count(*)::int from connect_jobs_c1),
  1,
  'a first connect queues one email naming the app'
);

update auth.oauth_consents
   set scopes = 'openid email', granted_at = '2028-03-19 09:05+00', revoked_at = null
 where id = '7d1e2c3b-0000-4000-8000-0000000000d1';

select is(
  (select count(*)::int from connect_jobs_c1),
  1,
  'approving again while still connected queues nothing'
);

update auth.oauth_consents set revoked_at = '2028-03-19 10:00+00'
 where id = '7d1e2c3b-0000-4000-8000-0000000000d1';

select is(
  (select count(*)::int from connect_jobs_c1),
  1,
  'removing the app queues nothing'
);

update auth.oauth_consents set revoked_at = null, granted_at = '2028-03-19 11:00+00'
 where id = '7d1e2c3b-0000-4000-8000-0000000000d1';

select is(
  (select count(*)::int from connect_jobs_c1),
  2,
  'reconnecting after removal queues one more'
);

select is(
  (select payload->>'connected_at' from connect_jobs_c1 order by payload->>'connected_at' desc limit 1),
  '2028-03-19T11:00:00Z',
  'the reconnect email carries the new grant time'
);

-- A failing enqueue: replace the helper for the rest of this transaction.
create or replace function private.enqueue_app_connected_notice(uuid, text, timestamptz)
returns boolean language plpgsql set search_path = '' as $$
begin
  raise exception 'synthetic enqueue failure';
end;
$$;

update auth.oauth_consents set revoked_at = '2028-03-19 12:00+00'
 where id = '7d1e2c3b-0000-4000-8000-0000000000d1';

select lives_ok(
  $$ update auth.oauth_consents set revoked_at = null, granted_at = '2028-03-19 13:00+00'
      where id = '7d1e2c3b-0000-4000-8000-0000000000d1' $$,
  'a failing enqueue never blocks the consent'
);

select ok(
  (select revoked_at is null from auth.oauth_consents where id = '7d1e2c3b-0000-4000-8000-0000000000d1'),
  'and the consent is saved'
);

select * from finish();
rollback;
