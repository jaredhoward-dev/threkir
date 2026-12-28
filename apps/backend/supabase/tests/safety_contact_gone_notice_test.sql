-- Pins 20280722100300 to 20280722100500 (decisions § 3508): a runner is told
-- when a safety contact's account goes.
--   1. Every runner who counted on them gets one notice, and it is emailed.
--   2. The notice says nothing about who or why.
--   3. A withdrawal, a removal, a pending request and the runner's own erasure
--      write none.
--   4. A notice that cannot be written never stops the deletion.

begin;
select plan(13);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('35080000-0000-4000-9000-' || lpad(p, 12, '0'))::uuid $$;
create function pg_temp.told(p text) returns integer language sql as
$$ select count(*)::int from public.notifications where user_id = pg_temp.u(p) and kind = 'safety_contact_gone' $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@contactleft.local', '', now(), now()
  from unnest(array['a1', 'a2', 'a3', 'a4', 'a5', 'c1', 'c2', 'c3', 'c4']) k;

insert into safety_contacts (owner_id, contact_email)
select pg_temp.u(o), c || '@contactleft.local'
  from (values ('a1', 'c1'), ('a1', 'c2'), ('a1', 'c3'),
               ('a2', 'c1'), ('a3', 'c1'), ('a4', 'c2'), ('a5', 'c4')) v(o, c);
update safety_contacts sc
   set confirmed_at = now(), contact_user_id = u.id
  from auth.users u
 where u.email = sc.contact_email
   and sc.owner_id in (pg_temp.u('a1'), pg_temp.u('a2'), pg_temp.u('a4'), pg_temp.u('a5'));
delete from jobs;

-- ── 1. Told ──
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('c1')), 'a safety contact erases their account');
select is(pg_temp.told('a1'), 1, 'a runner who counted on them is told once');
select is(pg_temp.told('a2'), 1, 'so is every other runner who did');
select is(
  (select count(*)::int from jobs j join notifications n on n.id::text = j.payload ->> 'notification_id'
    where j.kind = 'notification_email' and n.user_id = pg_temp.u('a1') and n.kind = 'safety_contact_gone'),
  1, 'and the notice goes on to email');

-- ── 2. Nothing about who or why ──
select is(
  (select jsonb_strip_nulls(to_jsonb(n) - array['id', 'created_at', 'user_id', 'kind', 'refunded'])
     from notifications n where n.user_id = pg_temp.u('a1') and n.kind = 'safety_contact_gone'),
  '{}'::jsonb, 'the notice holds nothing but whose it is and its kind');

-- ── 3. Not told ──
select is(pg_temp.told('a3'), 0, 'a request nobody had confirmed is nobody to lose');
delete from safety_contacts where owner_id = pg_temp.u('a1') and contact_user_id = pg_temp.u('c2');
select is(pg_temp.told('a1'), 1, 'a contact who withdrew, or was removed, still has an account: no notice');
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('a4')), 'a runner erases their own account');
select lives_ok(
  format('delete from auth.users where id in (%L, %L)', pg_temp.u('a5'), pg_temp.u('c4')),
  'a runner and their contact go together');
select is(pg_temp.told('a4') + pg_temp.told('a5') + pg_temp.told('c2'), 0, 'none of which tells anybody');

-- ── 4. Never in the way ──
alter table public.notifications
  add constraint no_gone_notice check (kind <> 'safety_contact_gone') not valid;
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('c3')), 'a notice that cannot be written does not stop the deletion');
select is((select count(*)::int from safety_contacts where contact_user_id = pg_temp.u('c3')), 0, 'the contact is gone');
select is(pg_temp.told('a1'), 1, 'and only the notice is missing');

select * from finish();
rollback;
