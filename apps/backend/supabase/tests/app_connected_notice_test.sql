-- Pins the "an app was connected" notice's database half (migration
-- 20280319100000_app_connected_notice.sql, docs/features/email.md § Security
-- emails, issue #1672 K1):
--
--   * connecting an app enqueues one `security_email` job, template
--     `app_connected`, carrying the app's name as Auth holds it (empty when
--     unknown) and the UTC time;
--   * anonymous users and a missing user or client enqueue nothing;
--   * no client role can call the enqueue helper or the trigger function;
--   * the trigger sits on auth.oauth_consents wherever Auth has that table;
--   * a database that will not grant it gets a warning, not a failed release.

begin;

select plan(13);

insert into auth.users (id, email, encrypted_password, email_confirmed_at, instance_id, aud, role, is_anonymous)
values
  ('a99c0000-0000-4000-8000-00000000000a', 'connect-a@example.com', '', now(),
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', false),
  ('a99c0000-0000-4000-8000-00000000000c', null, '', null,
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', true);

select is(
  private.clean_client_name(E'  Claude\n\tCode\u202E\u200B  '), 'Claude Code',
  'an app''s name loses line breaks, direction and zero-width characters');
select is(
  private.clean_client_name('Claude' || chr(917569) || chr(917608) || chr(57344) || chr(65279) || 'Code'), 'Claude Code',
  'and invisible tag and private-use characters, as the apps'' own rule');
select is(
  row(length(private.clean_client_name(repeat('a', 90))), private.clean_client_name(E' \u200B '))::text,
  row(60, null::text)::text,
  'and is cut to 60 characters; a name with nothing left is no name');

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

select case
  when to_regclass('auth.oauth_consents') is null
    then pass('Auth has no oauth_consents table here, so there is no trigger to check')
  else has_trigger('auth', 'oauth_consents', 'oauth_consents_app_connected',
                   'the notice trigger sits on auth.oauth_consents')
end;

-- service_role holds no TRIGGER privilege on Auth's tables.
grant usage on schema private to service_role;
grant execute on function private.install_app_connected_trigger() to service_role;
set local role service_role;
set local client_min_messages = error;
create temporary table installed as select private.install_app_connected_trigger() as ok;
reset client_min_messages;
reset role;
select ok(not (select ok from installed), 'without the privilege the install answers false and raises nothing');

select * from finish();
rollback;
