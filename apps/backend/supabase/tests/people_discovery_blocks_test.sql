-- Pins migration 20280807100000 (decisions § 3643): a block hides the pair
-- from each other in People search, suggestions and a pasted profile id, in
-- both directions, and tells a third runner nothing. visible_people leaves
-- out a blocked, a shadow-hidden and a missing id alike.
--
-- Ann blocks Bea. Cal blocks Dee. Eve is shadow-hidden and in no block. Every expectation below names at least one
-- row that IS returned, so none of them is satisfied by a read that returned
-- nothing.

begin;
select plan(17);

do $$
declare
  v_ann uuid := '36430000-0000-4000-8000-0000000000a1';
  v_bea uuid := '36430000-0000-4000-8000-0000000000b2';
  v_cal uuid := '36430000-0000-4000-8000-0000000000c3';
  v_dee uuid := '36430000-0000-4000-8000-0000000000d4';
  v_eve uuid := '36430000-0000-4000-8000-0000000000e5';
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
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
      (v_eve, 'eve@blockpair.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated')
    on conflict (id) do nothing;
  insert into user_profiles (id, display_name, preferred_unit, subscription_tier)
    values
      (v_ann, 'Ann Blockpair', 'km', 'free'),
      (v_bea, 'Bea Blockpair', 'km', 'free'),
      (v_cal, 'Cal Blockpair', 'km', 'free'),
      (v_dee, 'Dee Blockpair', 'km', 'free'),
      (v_eve, 'Eve Blockpair', 'km', 'free')
    on conflict (id) do update set display_name = excluded.display_name;
  update user_profiles set shadow_hidden = true where id = v_eve;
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
  $$ select user_id from visible_people(array[
       '36430000-0000-4000-8000-0000000000a1',
       '36430000-0000-4000-8000-0000000000c3',
       '36430000-0000-4000-8000-0000000000d4']::uuid[]) order by user_id $$,
  $$ values ('36430000-0000-4000-8000-0000000000c3'::uuid),
            ('36430000-0000-4000-8000-0000000000d4'::uuid) $$,
  'the blocked runner is not given the one who blocked her, and Cal blocking Dee changes nothing for her'
);

select results_eq(
  $$ select user_id from visible_people(array[
       '36430000-0000-4000-8000-0000000000a1',
       '36430000-0000-4000-8000-0000000000e5',
       '36430000-0000-4000-8000-0000000000ff',
       '36430000-0000-4000-8000-0000000000c3']::uuid[]) $$,
  $$ values ('36430000-0000-4000-8000-0000000000c3'::uuid) $$,
  'a blocked, a shadow-hidden and a missing id are all just absent'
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
  $$ select user_id from visible_people(array[
       '36430000-0000-4000-8000-0000000000b2',
       '36430000-0000-4000-8000-0000000000c3',
       '36430000-0000-4000-8000-0000000000c3']::uuid[]) $$,
  $$ values ('36430000-0000-4000-8000-0000000000c3'::uuid) $$,
  'the blocker is not given the runner she blocked, and an id supplied twice comes back once'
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
  $$ select user_id from visible_people(array[
       '36430000-0000-4000-8000-0000000000a1',
       '36430000-0000-4000-8000-0000000000b2',
       '36430000-0000-4000-8000-0000000000d4']::uuid[]) order by user_id $$,
  $$ values ('36430000-0000-4000-8000-0000000000a1'::uuid),
            ('36430000-0000-4000-8000-0000000000b2'::uuid) $$,
  'a third runner is given both of a pair he is outside of, and not the runner he blocked'
);

select lives_ok(
  $$ select * from visible_people(
       array(select gen_random_uuid() from generate_series(1, 500))) $$,
  '500 ids are taken in one call'
);

select throws_ok(
  $$ select * from visible_people(
       array(select gen_random_uuid() from generate_series(1, 501))) $$,
  '22023', 'at most 500 ids a call',
  'more than 500 ids in one call is refused'
);

-- ── Eve, shadow-hidden ──────────────────────────────────────────────────────
set local "request.jwt.claims" =
  '{"sub":"36430000-0000-4000-8000-0000000000e5","role":"authenticated"}';

select results_eq(
  $$ select user_id from visible_people(array[
       '36430000-0000-4000-8000-0000000000e5',
       '36430000-0000-4000-8000-0000000000a1']::uuid[]) order by user_id $$,
  $$ values ('36430000-0000-4000-8000-0000000000a1'::uuid),
            ('36430000-0000-4000-8000-0000000000e5'::uuid) $$,
  'a shadow-hidden runner is still given their own id, so the answer does not tell them'
);

-- ── No caller ───────────────────────────────────────────────────────────────
set local "request.jwt.claims" = '{"role":"authenticated"}';

select throws_ok(
  $$ select * from visible_people(
       array['36430000-0000-4000-8000-0000000000a1']::uuid[]) $$,
  '42501', 'not authenticated',
  'a call with no user is refused'
);

reset role;

select ok(
  has_function_privilege('authenticated', 'public.visible_people(uuid[])', 'EXECUTE'),
  'authenticated has EXECUTE on visible_people'
);
select ok(
  not has_function_privilege('anon', 'public.visible_people(uuid[])', 'EXECUTE'),
  'anon does not have EXECUTE on visible_people'
);
select ok(
  not has_function_privilege('mcp_connector', 'public.visible_people(uuid[])', 'EXECUTE'),
  'the connector role does not have EXECUTE on visible_people'
);
select ok(
  not has_function_privilege('anon', 'public.search_user_profiles(text, int)', 'EXECUTE'),
  'anon still does not have EXECUTE on search_user_profiles'
);
select is(
  (select prosecdef from pg_proc where oid = 'public.visible_people(uuid[])'::regprocedure),
  true,
  'visible_people is SECURITY DEFINER: it reads the side of a block RLS hides'
);

select * from finish();
