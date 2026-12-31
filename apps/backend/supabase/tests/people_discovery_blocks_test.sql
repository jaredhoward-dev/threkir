-- Pins migration 20280807100000 (decisions § 3643): a block hides the pair
-- from each other in People search, suggestions and a pasted profile id, in
-- both directions, and tells a third runner nothing.
--
-- Ann blocks Bea. Cal blocks Dee. Every expectation below names at least one
-- row that IS returned, so none of them is satisfied by a read that returned
-- nothing.

begin;
select plan(15);

do $$
declare
  v_ann uuid := '36430000-0000-4000-8000-0000000000a1';
  v_bea uuid := '36430000-0000-4000-8000-0000000000b2';
  v_cal uuid := '36430000-0000-4000-8000-0000000000c3';
  v_dee uuid := '36430000-0000-4000-8000-0000000000d4';
begin
  insert into auth.users (id, email, encrypted_password,
                          email_confirmed_at, instance_id, aud, role)
    values
      (v_ann, 'ann@blockpair.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
      (v_bea, 'bea@blockpair.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
      (v_cal, 'cal@blockpair.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
      (v_dee, 'dee@blockpair.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated')
    on conflict (id) do nothing;
  insert into user_profiles (id, display_name, preferred_unit, subscription_tier)
    values
      (v_ann, 'Ann Blockpair', 'km', 'free'),
      (v_bea, 'Bea Blockpair', 'km', 'free'),
      (v_cal, 'Cal Blockpair', 'km', 'free'),
      (v_dee, 'Dee Blockpair', 'km', 'free')
    on conflict (id) do update set display_name = excluded.display_name;
  insert into user_blocks (blocker_id, blocked_id)
    values (v_ann, v_bea), (v_cal, v_dee);
end $$;

set local role authenticated;

-- ── Bea, whom Ann blocked ───────────────────────────────────────────────────
set local "request.jwt.claims" =
  '{"sub":"36430000-0000-4000-8000-0000000000b2","role":"authenticated"}';

select results_eq(
  $$ select display_name from search_user_profiles('Blockpair', 60)
      order by display_name $$,
  $$ values ('Bea Blockpair'::text), ('Cal Blockpair'::text), ('Dee Blockpair'::text) $$,
  'the blocked runner does not find the one who blocked her by name'
);

select results_eq(
  $$ select display_name from search_user_profiles('Blockpair', 1) $$,
  $$ values ('Bea Blockpair'::text) $$,
  'a hidden runner takes no place in the page: the limit counts after the block'
);

select results_eq(
  $$ select user_id from blocked_with_me(array[
       '36430000-0000-4000-8000-0000000000a1',
       '36430000-0000-4000-8000-0000000000c3',
       '36430000-0000-4000-8000-0000000000d4']::uuid[]) $$,
  $$ values ('36430000-0000-4000-8000-0000000000a1'::uuid) $$,
  'the blocked runner is told only her own pair, and not that Cal blocked Dee'
);

-- ── Ann, who blocked Bea ────────────────────────────────────────────────────
set local "request.jwt.claims" =
  '{"sub":"36430000-0000-4000-8000-0000000000a1","role":"authenticated"}';

select results_eq(
  $$ select display_name from search_user_profiles('Blockpair', 60)
      order by display_name $$,
  $$ values ('Ann Blockpair'::text), ('Cal Blockpair'::text), ('Dee Blockpair'::text) $$,
  'the blocker does not find the runner she blocked by name'
);

select results_eq(
  $$ select user_id from blocked_with_me(array[
       '36430000-0000-4000-8000-0000000000b2',
       '36430000-0000-4000-8000-0000000000b2',
       '36430000-0000-4000-8000-0000000000c3']::uuid[]) $$,
  $$ values ('36430000-0000-4000-8000-0000000000b2'::uuid) $$,
  'the blocker is told her pair once, however often the id is supplied'
);

-- ── Cal, outside Ann and Bea's block ────────────────────────────────────────
set local "request.jwt.claims" =
  '{"sub":"36430000-0000-4000-8000-0000000000c3","role":"authenticated"}';

select results_eq(
  $$ select display_name from search_user_profiles('Blockpair', 60)
      order by display_name $$,
  $$ values ('Ann Blockpair'::text), ('Bea Blockpair'::text), ('Cal Blockpair'::text) $$,
  'a third runner finds both of the pair, and not the runner he blocked himself'
);

select results_eq(
  $$ select user_id from blocked_with_me(array[
       '36430000-0000-4000-8000-0000000000a1',
       '36430000-0000-4000-8000-0000000000b2',
       '36430000-0000-4000-8000-0000000000d4']::uuid[]) $$,
  $$ values ('36430000-0000-4000-8000-0000000000d4'::uuid) $$,
  'a third runner is told his own block and nothing of the block between two others'
);

select lives_ok(
  $$ select * from blocked_with_me(
       array(select gen_random_uuid() from generate_series(1, 500))) $$,
  '500 ids are taken in one call'
);

select throws_ok(
  $$ select * from blocked_with_me(
       array(select gen_random_uuid() from generate_series(1, 501))) $$,
  '22023', 'at most 500 ids a call',
  'more than 500 ids in one call is refused'
);

-- ── No caller ───────────────────────────────────────────────────────────────
set local "request.jwt.claims" = '{"role":"authenticated"}';

select throws_ok(
  $$ select * from blocked_with_me(
       array['36430000-0000-4000-8000-0000000000a1']::uuid[]) $$,
  '42501', 'not authenticated',
  'a call with no user is refused, not answered as no blocks'
);

reset role;

select ok(
  has_function_privilege('authenticated', 'public.blocked_with_me(uuid[])', 'EXECUTE'),
  'authenticated has EXECUTE on blocked_with_me'
);
select ok(
  not has_function_privilege('anon', 'public.blocked_with_me(uuid[])', 'EXECUTE'),
  'anon does not have EXECUTE on blocked_with_me'
);
select ok(
  not has_function_privilege('mcp_connector', 'public.blocked_with_me(uuid[])', 'EXECUTE'),
  'the connector role does not have EXECUTE on blocked_with_me'
);
select ok(
  not has_function_privilege('anon', 'public.search_user_profiles(text, int)', 'EXECUTE'),
  'anon still does not have EXECUTE on search_user_profiles'
);
select is(
  (select prosecdef from pg_proc where oid = 'public.blocked_with_me(uuid[])'::regprocedure),
  true,
  'blocked_with_me is SECURITY DEFINER: it reads the side of a block RLS hides'
);

select * from finish();
