-- iOS App Attest key store (issue #1455, decisions § 2671, migration
-- 20280116093000): register_app_attest_key keeps the first account's
-- registration, advance_app_attest_counter only moves a counter up and only
-- for the key's own account, and neither the functions nor the table reach a
-- client role.

begin;

select plan(18);

-- ── Fixture: two accounts, A registers the key ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('00000000-0000-0000-0000-0000000ae001', 'authenticated', 'authenticated', 'aa@ak.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ae002', 'authenticated', 'authenticated', 'ab@ak.local', '', now(), now());

-- ── 1-3. a second account cannot take the key over ──
select is(
  public.register_app_attest_key('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae001', 'pk-a', 'production'),
  'registered',
  'the first account registers the key'
);

select is(
  public.register_app_attest_key('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae002', 'pk-b', 'development'),
  'taken',
  'a second account registering the same key id gets taken'
);

select results_eq(
  $$ select user_id, public_key, environment, sign_count from private.app_attest_keys where key_id = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' $$,
  $$ values ('00000000-0000-0000-0000-0000000ae001'::uuid, 'pk-a', 'production', 0::bigint) $$,
  'the first registration is unchanged by the refused one'
);

-- ── 4-5. one public key cannot register under a second key id ──
select is(
  public.register_app_attest_key('BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=', '00000000-0000-0000-0000-0000000ae002', 'pk-a', 'production'),
  'taken',
  'the same public key under another key id gets taken'
);

select results_eq(
  $$ select key_id, user_id from private.app_attest_keys where public_key = 'pk-a' $$,
  $$ values ('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae001'::uuid) $$,
  'the public key stays with its first registration only'
);

-- ── 6-7. the key reads back only for its own account ──
select results_eq(
  $$ select public_key, sign_count, environment
       from public.app_attest_key('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae001') $$,
  $$ values ('pk-a', 0::bigint, 'production') $$,
  'app_attest_key returns the key, its counter and environment to its account'
);

select is_empty(
  $$ select * from public.app_attest_key('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae002') $$,
  'app_attest_key returns nothing for another account'
);

-- ── 8-12. the counter only moves up ──
select is(
  public.advance_app_attest_counter('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae001', 3),
  true,
  'a higher counter advances'
);

select is(
  (select sign_count from private.app_attest_keys where key_id = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='),
  3::bigint,
  'the stored counter is the advanced one'
);

select is(
  public.advance_app_attest_counter('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae001', 3),
  false,
  'an equal counter (a replayed assertion) returns false'
);

select is(
  public.advance_app_attest_counter('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae001', 2),
  false,
  'a lower counter returns false'
);

select is(
  (select sign_count from private.app_attest_keys where key_id = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='),
  3::bigint,
  'a refused counter leaves the row as it was'
);

-- ── 13-14. another account cannot advance the key ──
select is(
  public.advance_app_attest_counter('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', '00000000-0000-0000-0000-0000000ae002', 9),
  false,
  'another account cannot advance the key'
);

select is(
  (select sign_count from private.app_attest_keys where key_id = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='),
  3::bigint,
  'the key is unchanged after another account tried'
);

-- ── 15-18. grants ──
select ok(
  not has_function_privilege('authenticated', 'public.register_app_attest_key(text, uuid, text, text)', 'execute')
  and not has_function_privilege('anon', 'public.register_app_attest_key(text, uuid, text, text)', 'execute'),
  'register_app_attest_key is service role only'
);

select ok(
  not has_function_privilege('authenticated', 'public.advance_app_attest_counter(text, uuid, bigint)', 'execute')
  and not has_function_privilege('anon', 'public.advance_app_attest_counter(text, uuid, bigint)', 'execute'),
  'advance_app_attest_counter is service role only'
);

select ok(
  not has_function_privilege('authenticated', 'public.app_attest_key(text, uuid)', 'execute')
  and not has_function_privilege('anon', 'public.app_attest_key(text, uuid)', 'execute'),
  'app_attest_key is service role only'
);

select ok(
  not has_table_privilege('authenticated', 'private.app_attest_keys', 'select')
  and not has_table_privilege('anon', 'private.app_attest_keys', 'select'),
  'app_attest_keys is not readable by anon or authenticated'
);

select * from finish();
rollback;
