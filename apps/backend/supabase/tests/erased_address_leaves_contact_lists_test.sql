-- Pins 20280725100000 (decisions § 3516): an erased account's confirmed address
-- leaves other runners' safety contact lists.
--   1. A contact who confirmed by the emailed link goes, whatever the case of
--      the address, and each runner who had them is told once.
--   2. A pending request goes without a notice, and one not yet mailed is
--      cancelled.
--   3. An alert already raised is still sent; no later run raises another.
--   4. Other contacts, and a row linked to another account, stay.
--   5. An address the account never confirmed takes nothing off anybody.
--   6. A notice that cannot be written never stops the deletion.
--   7. A runner and their contact erased together leave nothing.

begin;
select plan(23);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('35160000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;
create function pg_temp.told(p text) returns integer language sql as
$$ select count(*)::int from public.notifications where user_id = pg_temp.u(p) and kind = 'safety_contact_gone' $$;
create function pg_temp.listed(p_owner text, p_email text) returns integer language sql as
$$ select count(*)::int from public.safety_contacts
    where owner_id = pg_temp.u(p_owner) and lower(contact_email) = lower(p_email) $$;

insert into auth.users (id, aud, role, email, email_confirmed_at, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@listleft.local',
       case when k <> 'd1' then now() end, '', now(), now()
  from unnest(array['a1', 'a2', 'a3', 'a4', 'a5', 'c1', 'c2', 'c3', 'c5', 'd1']) k;
insert into user_profiles (id, display_name, age_confirmed_at, terms_accepted_at, preferred_unit, subscription_tier)
values (pg_temp.u('a1'), 'Rosa Runner', now(), now(), 'km', 'free')
on conflict (id) do nothing;
select tests.confirm_consent();
delete from jobs;

create temp table contacts as
select pg_temp.u(o) as owner_id, e, ok, pg_temp.u(linked) as linked
  from (values
    ('a1', 'C1@ListLeft.local',   true,  null),
    ('a1', 'out@elsewhere.local', true,  null),
    ('a1', 'd1@listleft.local',   true,  null),
    ('a2', 'c1@listleft.local',   true,  null),
    ('a3', 'c1@listleft.local',   false, null),
    ('a3', 'd1@listleft.local',   false, null),
    ('a4', 'c1@listleft.local',   true,  'c2'),
    ('a4', 'c3@listleft.local',   true,  null),
    ('a5', 'c5@listleft.local',   true,  null),
    ('c1', 'out@elsewhere.local', true,  null)
  ) v(o, e, ok, linked);
insert into safety_contacts (owner_id, contact_email) select owner_id, e from contacts;
update safety_contacts sc
   set confirmed_at = now(), contact_user_id = c.linked
  from contacts c
 where c.ok and c.owner_id = sc.owner_id and c.e = sc.contact_email;

select is(
  (select count(*)::int from jobs
    where status = 'queued' and payload ->> 'template' = 'confirm'
      and payload ->> 'owner_user_id' = pg_temp.u('a3')::text),
  2, 'two requests wait to be mailed for the third runner');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public)
values (pg_temp.u('b1'), pg_temp.u('a1'), now(), 1800, 5000, 'app', false);
select is(
  (select count(*)::int from jobs
    where payload ->> 'run_id' = pg_temp.u('b1')::text and lower(payload ->> 'contact_email') = 'c1@listleft.local'),
  1, 'an alert to the contact waits to be sent');

select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('c1')),
  'a contact who only ever used the emailed link erases their account');

-- ── 1. Confirmed by the link ──
select is(pg_temp.listed('a1', 'c1@listleft.local') + pg_temp.listed('a2', 'c1@listleft.local'), 0,
  'their address leaves every list it was on, whatever its case');
select is(pg_temp.told('a1'), 1, 'a runner who counted on them is told once');
select is(pg_temp.told('a2'), 1, 'so is every other runner who did');
select is(
  (select jsonb_strip_nulls(to_jsonb(n) - array['id', 'created_at', 'user_id', 'kind', 'refunded'])
     from notifications n where n.user_id = pg_temp.u('a1') and n.kind = 'safety_contact_gone'),
  '{}'::jsonb, 'by a notice that says nothing about who');

-- ── 2. A request ──
select is(pg_temp.listed('a3', 'c1@listleft.local'), 0, 'a request to them goes too');
select is(pg_temp.told('a3'), 0, 'without a notice: nobody had answered it');
select results_eq(
  format($$ select status, payload ->> 'contact_email' from jobs
             where payload ->> 'template' = 'confirm' and payload ->> 'owner_user_id' = %L order by status $$, pg_temp.u('a3')),
  $$ values ('cancelled', null::text), ('queued', 'd1@listleft.local') $$,
  'its mail is cancelled and cleared, and the other request''s still goes');

-- ── 3. In flight ──
select is(
  (select payload ->> 'contact_email' from jobs
    where payload ->> 'run_id' = pg_temp.u('b1')::text and payload ? 'contact_erased' and status = 'queued'),
  'C1@ListLeft.local', 'the alert already raised still goes out');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public)
values (pg_temp.u('b2'), pg_temp.u('a1'), now() - interval '2 hours', 1800, 5000, 'app', false);
select results_eq(
  format($$ select payload ->> 'contact_email' from jobs where payload ->> 'run_id' = %L order by 1 $$, pg_temp.u('b2')),
  $$ values ('d1@listleft.local'), ('out@elsewhere.local') $$,
  'the next run alerts only the contacts who are left');

-- ── 4. Everybody else ──
select is(pg_temp.listed('a1', 'out@elsewhere.local'), 1, 'an outside contact stays');
select is(
  (select contact_user_id from safety_contacts where owner_id = pg_temp.u('a4') and contact_email = 'c1@listleft.local'),
  pg_temp.u('c2'), 'a contact linked to another account stays');
select is(pg_temp.told('a4'), 0, 'and their runner is told nothing');

-- ── 5. Never confirmed ──
insert into jobs (kind, status, attempts, max_attempts, payload)
values ('safety_email', 'done', 1, 5, '{"tag": "typed", "template": "finish", "contact_email": "d1@listleft.local"}');
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('d1')),
  'an account that never confirmed its address is erased');
select is(pg_temp.listed('a1', 'd1@listleft.local') + pg_temp.listed('a3', 'd1@listleft.local'), 2,
  'the address stays on both lists: it may be somebody else''s');
select is(pg_temp.told('a1') + pg_temp.told('a3'), 1, 'and nobody is told');
select is(
  (select payload ->> 'contact_email' from jobs where payload ->> 'tag' = 'typed'),
  'd1@listleft.local', 'nor is a finished alert to it cleared');

-- ── 6. Never in the way ──
alter table public.notifications
  add constraint no_gone_notice check (kind <> 'safety_contact_gone') not valid;
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('c3')),
  'a notice that cannot be written does not stop the deletion');
select is(pg_temp.listed('a4', 'c3@listleft.local'), 0, 'the address is gone');
alter table public.notifications drop constraint no_gone_notice;

-- ── 7. Together ──
select lives_ok(
  format('delete from auth.users where id in (%L, %L)', pg_temp.u('a5'), pg_temp.u('c5')),
  'a runner and their contact go together');
select is(
  (select count(*)::int from safety_contacts where contact_email = 'c5@listleft.local') + pg_temp.told('a5'),
  0, 'leaving no row and no notice');

select * from finish();
rollback;
