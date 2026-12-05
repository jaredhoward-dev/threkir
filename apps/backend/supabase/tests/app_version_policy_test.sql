-- The app version policy (migration 20280124100000, issue #1556, decisions
-- § 2874):
--   * private.apply_app_version_policy creates, updates, or leaves a platform's
--     row alone, and an unchanged row writes nothing;
--   * it refuses an unknown platform, a malformed version and a recommended
--     version below the minimum (compared as numbers, so 1.10.0 > 1.9.0);
--   * public.app_version_policy reads one platform's two versions, signed out
--     and signed in, and a null stays null;
--   * the table and the writer reach no client role.

begin;

select plan(19);

delete from private.app_version_policy;

select is(private.apply_app_version_policy('android', '1.30.0', '1.37.0'), 'created', 'an absent platform is created');
select is(
  (select minimum_version || ' ' || recommended_version from private.app_version_policy where platform = 'android'),
  '1.30.0 1.37.0', 'created with the committed versions');

update private.app_version_policy set updated_at = '2026-01-01T00:00:00Z' where platform = 'android';
select is(private.apply_app_version_policy('android', '1.30.0', '1.37.0'), 'unchanged', 'the same versions again are unchanged');
select is((select updated_at from private.app_version_policy where platform = 'android'),
          '2026-01-01T00:00:00Z'::timestamptz, 'an unchanged row writes nothing');

select is(private.apply_app_version_policy('android', '1.9.0', '1.10.0'), 'updated', 'different versions update');
select is((select recommended_version from private.app_version_policy where platform = 'android'), '1.10.0',
  'the recommended version is now 1.10.0, which is above 1.9.0 as a number');
select isnt((select updated_at from private.app_version_policy where platform = 'android'),
            '2026-01-01T00:00:00Z'::timestamptz, 'an update stamps updated_at');

select is(private.apply_app_version_policy('ios', null, '1.0.36'), 'created', 'a platform with a recommended version and no minimum');

select throws_ok($$select private.apply_app_version_policy('windows', null, null)$$, '22023', null,
  'an unknown platform is refused');
select throws_ok($$select private.apply_app_version_policy('android', '1.37', 'latest')$$, '22023', null,
  'a malformed recommended version is refused');
select throws_ok($$select private.apply_app_version_policy('android', '1.37.0.1', null)$$, '22023', null,
  'a four-part minimum is refused');
select throws_ok($$select private.apply_app_version_policy('android', '1.10.0', '1.9.0')$$, '22023', null,
  'a recommended version below the minimum is refused');

set local role anon;
select is(
  (select minimum_version || ' ' || recommended_version from public.app_version_policy('android')),
  '1.9.0 1.10.0', 'a signed-out caller reads the android policy');
reset role;

set local role authenticated;
select is((select count(*)::int from public.app_version_policy('ios')), 1, 'a signed-in caller reads the ios policy');
select is((select minimum_version from public.app_version_policy('ios')), null, 'a null minimum reads null');
reset role;

select ok(
  has_function_privilege('anon', 'public.app_version_policy(text)', 'execute')
  and has_function_privilege('authenticated', 'public.app_version_policy(text)', 'execute'),
  'both client roles may read the policy');

select ok(
  not has_function_privilege('anon', 'private.apply_app_version_policy(text, text, text)', 'execute')
  and not has_function_privilege('authenticated', 'private.apply_app_version_policy(text, text, text)', 'execute'),
  'no client role may write the policy');

select ok(
  has_function_privilege('service_role', 'private.apply_app_version_policy(text, text, text)', 'execute'),
  'the release sync (service_role) may write the policy');

select ok(
  not has_table_privilege('anon', 'private.app_version_policy', 'select')
  and not has_table_privilege('authenticated', 'private.app_version_policy', 'select')
  and not has_table_privilege('authenticated', 'private.app_version_policy', 'update'),
  'the table itself reaches no client role');

select * from finish();
rollback;
