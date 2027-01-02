-- Pins decisions § 3761: a name beside something a runner can still read does
-- not vanish because its owner blocked them, a runner in a mutual block can
-- still name the person they would unblock, and the reads that do hide a block
-- answer a blocking id exactly as they answer an id nobody has.
--
-- Ann blocks Bea; Dee and Bea block each other. Cal is in no block. Ann's
-- comment sits on Cal's public run.

begin;
select plan(9);

do $$
declare
  v_ann uuid := '37610000-0000-4000-8000-0000000000a1';
  v_bea uuid := '37610000-0000-4000-8000-0000000000b2';
  v_cal uuid := '37610000-0000-4000-8000-0000000000c3';
  v_dee uuid := '37610000-0000-4000-8000-0000000000d4';
  v_run uuid := '37610000-0000-4000-8000-0000000000f1';
begin
  insert into auth.users (id, email, encrypted_password,
                          email_confirmed_at, instance_id, aud, role)
    values
      (v_ann, 'ann@readblock.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
      (v_bea, 'bea@readblock.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
      (v_cal, 'cal@readblock.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
      (v_dee, 'dee@readblock.local', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated')
    on conflict (id) do nothing;
  insert into user_profiles (id, display_name, preferred_unit, subscription_tier)
    values
      (v_ann, 'Ann', 'km', 'free'),
      (v_bea, 'Bea', 'km', 'free'),
      (v_cal, 'Cal', 'km', 'free'),
      (v_dee, 'Dee', 'km', 'free')
    on conflict (id) do update set display_name = excluded.display_name;
  insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public)
    values (v_run, v_cal, now(), 1800, 5000, 'app', true);
  insert into run_comments (run_id, author_id, body)
    values (v_run, v_ann, 'Nice run');
  insert into user_blocks (blocker_id, blocked_id)
    values (v_ann, v_bea), (v_bea, v_dee), (v_dee, v_bea);
end $$;

set local role authenticated;

-- ── Bea, blocked by Ann, and in a mutual block with Dee ─────────────────────
set local "request.jwt.claims" =
  '{"sub":"37610000-0000-4000-8000-0000000000b2","role":"authenticated"}';

select results_eq(
  $$ select c.body, p.display_name
       from run_comments c left join user_profiles p on p.id = c.author_id
      where c.run_id = '37610000-0000-4000-8000-0000000000f1' $$,
  $$ values ('Nice run'::text, 'Ann'::text) $$,
  'an old comment by someone who blocked the reader keeps its writer''s name'
);

select results_eq(
  $$ select p.display_name
       from user_blocks b left join user_profiles p on p.id = b.blocked_id $$,
  $$ values ('Dee'::text) $$,
  'a runner can name the person they blocked even when that person blocked them back'
);

select results_eq(
  $$ select user_id from visible_people(array[
       '37610000-0000-4000-8000-0000000000a1',
       '37610000-0000-4000-8000-0000000000ff',
       '37610000-0000-4000-8000-0000000000b2',
       '37610000-0000-4000-8000-0000000000c3']::uuid[]) order by user_id $$,
  $$ values ('37610000-0000-4000-8000-0000000000b2'::uuid),
            ('37610000-0000-4000-8000-0000000000c3'::uuid) $$,
  'visible_people leaves out the one who blocked the caller and an id nobody has alike, and keeps the caller'
);

select results_eq(
  $$ select q.label, p.display_name
       from (values ('blocked me', '37610000-0000-4000-8000-0000000000a1'::uuid),
                    ('nobody', '37610000-0000-4000-8000-0000000000ff'::uuid),
                    ('third', '37610000-0000-4000-8000-0000000000c3'::uuid)) q(label, id)
       left join lateral public_profile_by_id(q.id) p on true
      order by q.label $$,
  $$ values ('blocked me'::text, null::text), ('nobody', null), ('third', 'Cal') $$,
  'public_profile_by_id answers the one who blocked the caller and an id nobody has alike'
);

-- ── Ann, the blocker ────────────────────────────────────────────────────────
set local "request.jwt.claims" =
  '{"sub":"37610000-0000-4000-8000-0000000000a1","role":"authenticated"}';

select results_eq(
  $$ select p.display_name
       from user_blocks b left join user_profiles p on p.id = b.blocked_id $$,
  $$ values ('Bea'::text) $$,
  'the blocker can name the person they blocked, and sees no one else''s block'
);

-- ── Cal, in no block ────────────────────────────────────────────────────────
set local "request.jwt.claims" =
  '{"sub":"37610000-0000-4000-8000-0000000000c3","role":"authenticated"}';

select results_eq(
  $$ select p.display_name
       from (values ('37610000-0000-4000-8000-0000000000a1'::uuid),
                    ('37610000-0000-4000-8000-0000000000b2'::uuid)) q(id)
       cross join lateral public_profile_by_id(q.id) p
      order by 1 $$,
  $$ values ('Ann'::text), ('Bea'::text) $$,
  'a third runner is shown both sides of a block'
);

select is(
  (select count(*) from user_blocks),
  0::bigint,
  'a third runner reads no block'
);

-- ── A visitor ───────────────────────────────────────────────────────────────
set local "request.jwt.claims" = '{"role":"anon"}';
set local role anon;

select results_eq(
  $$ select p.display_name
       from (values ('37610000-0000-4000-8000-0000000000a1'::uuid),
                    ('37610000-0000-4000-8000-0000000000ff'::uuid)) q(id)
       cross join lateral public_profile_by_id(q.id) p $$,
  $$ values ('Ann'::text) $$,
  'a visitor is shown the blocker, which is why signing out answers the same question'
);

select is(
  (select count(*) from user_profiles
    where id = '37610000-0000-4000-8000-0000000000a1'),
  0::bigint,
  'a visitor reads no row of the profiles table'
);

reset role;
select * from finish();
rollback;
