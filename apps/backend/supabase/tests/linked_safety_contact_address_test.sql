-- Pins 20280726400000 (decisions § 3538): a safety alert goes to the address
-- its contact uses now.
--   1. Finish, overdue and off-route alerts to a linked contact go to their
--      account's email once the change is confirmed, and not before.
--   2. The runner's own list still shows the address they typed.
--   3. With no confirmed address, one that is not an address, or no such
--      account, the alert keeps the address it was raised with.
--   4. An unlinked contact, a contact request and an SMS are untouched.
--   5. A linked contact withdraws from their account after the change; whoever
--      takes the old address cannot do it for them.

begin;
select plan(19);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('35380000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;
create function pg_temp.sent_to(p_run text, p_template text) returns text language sql as
$$ select string_agg(payload ->> 'contact_email', ',' order by payload ->> 'contact_email')
     from public.jobs
    where kind = 'safety_email' and payload ->> 'template' = p_template
      and payload ->> 'run_id' = pg_temp.u(p_run)::text $$;
create function pg_temp.queued(p_payload jsonb) returns text language sql as
$$ insert into public.jobs (kind, payload) values ('safety_email', p_payload)
   returning payload ->> 'contact_email' $$;

insert into auth.users (id, aud, role, email, email_confirmed_at, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@moved.local',
       now(), '', now(), now()
  from unnest(array['a1', 'c1', 'c2', 'd1']) k;
insert into user_profiles (id, display_name, age_confirmed_at, terms_accepted_at, preferred_unit, subscription_tier)
values (pg_temp.u('a1'), 'Rosa Runner', now(), now(), 'km', 'free')
on conflict (id) do nothing;
select tests.confirm_consent();
insert into user_settings (user_id, prefs)
values (pg_temp.u('a1'), '{"safety_overdue_minutes": 30, "safety_off_route_alerts": true}')
on conflict (user_id) do update set prefs = excluded.prefs;

insert into safety_contacts (id, owner_id, contact_email, contact_phone) values
  (pg_temp.u('e1'), pg_temp.u('a1'), 'C1@Moved.local', '+447700900111'),
  (pg_temp.u('e2'), pg_temp.u('a1'), 'c2@moved.local', null);
update safety_contacts set confirmed_at = now(), contact_user_id = pg_temp.u('c1'), sms_opt_in_at = now()
 where id = pg_temp.u('e1');
update safety_contacts set confirmed_at = now() where id = pg_temp.u('e2');
delete from jobs;

create function pg_temp.finish(p_run text) returns void language sql as
$$ insert into public.runs (id, user_id, started_at, duration_s, distance_m, source, is_public)
   values (pg_temp.u(p_run), pg_temp.u('a1'), now() - right(p_run, 1)::int * interval '2 hours', 1800, 5000, 'app', false) $$;

-- ── 1. Only once confirmed ──
select pg_temp.finish('b1');
select is(pg_temp.sent_to('b1', 'finish'), 'C1@Moved.local,c2@moved.local',
  'before any change the alert goes to the address the runner typed');

update auth.users set email_change = 'typed@moved.local', email_change_sent_at = now() where id = pg_temp.u('c1');
select pg_temp.finish('b2');
select is(pg_temp.sent_to('b2', 'finish'), 'C1@Moved.local,c2@moved.local',
  'a new address that is only typed gets nothing, and the alert is not lost');

update auth.users set email = 'new@moved.local', email_change = '' where id = pg_temp.u('c1');
update auth.users set email = 'c2new@moved.local' where id = pg_temp.u('c2');
select pg_temp.finish('b3');
select is(pg_temp.sent_to('b3', 'finish'), 'c2@moved.local,new@moved.local',
  'once confirmed the finish alert goes there, and an unlinked contact stays where they were');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, activity_type, is_public, metadata)
values (pg_temp.u('b4'), pg_temp.u('a1'), now() - interval '45 minutes', 0, 0, 'app', 'run', true,
        '{"activity_type": "run", "in_progress": true}');
select public.enqueue_safety_overdue_emails();
select is(pg_temp.sent_to('b4', 'overdue'), 'c2@moved.local,new@moved.local', 'so does an overdue alert');
select is(
  (select payload ->> 'contact_phone' from jobs
    where kind = 'safety_sms' and payload ->> 'run_id' = pg_temp.u('b4')::text),
  '+447700900111', 'the text goes to the stored number');
select is(
  (select payload ? 'contact_email' from jobs
    where kind = 'safety_sms' and payload ->> 'run_id' = pg_temp.u('b4')::text),
  false, 'and is given no address');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, activity_type, is_public, metadata)
values (pg_temp.u('b5'), pg_temp.u('a1'), now() - interval '5 minutes', 0, 0, 'app', 'run', true,
        '{"activity_type": "run", "in_progress": true}');
set local role authenticated;
select set_config('request.jwt.claims',
  json_build_object('sub', '35380000-0000-4000-8000-0000000000a1', 'role', 'authenticated')::text, true);
select is(public.escalate_run_off_route('35380000-0000-4000-8000-0000000000b5'), true, 'the off-route alert is raised');

-- ── 2. What the runner sees ──
select results_eq(
  $$ select contact_email from safety_contacts order by lower(contact_email) $$,
  $$ values ('C1@Moved.local'), ('c2@moved.local') $$,
  'the runner''s list still shows the addresses they typed');
reset role;
select is(pg_temp.sent_to('b5', 'off_route'), 'c2@moved.local,new@moved.local', 'and it goes to the new address too');

-- ── 3. When unsure ──
update auth.users set email_confirmed_at = null where id = pg_temp.u('c1');
select is(
  pg_temp.queued(jsonb_build_object('template', 'overdue', 'contact_user_id', pg_temp.u('c1'), 'contact_email', 'old@moved.local')),
  'old@moved.local', 'an address the account never confirmed is not used');
update auth.users set email_confirmed_at = now(), email = null where id = pg_temp.u('c1');
select is(
  pg_temp.queued(jsonb_build_object('template', 'overdue', 'contact_user_id', pg_temp.u('c1'), 'contact_email', 'old@moved.local')),
  'old@moved.local', 'nor is a missing one');
select is(
  pg_temp.queued(jsonb_build_object('template', 'overdue', 'contact_user_id', pg_temp.u('ff'), 'contact_email', 'old@moved.local')),
  'old@moved.local', 'an account that is gone leaves the alert as it was raised');
select is(
  pg_temp.queued('{"template": "overdue", "contact_user_id": "not-a-uuid", "contact_email": "old@moved.local"}'),
  'old@moved.local', 'a lookup that fails does not stop the alert');
update auth.users set email = 'new@moved.local' where id = pg_temp.u('c1');

-- ── 4. A request ──
insert into safety_contacts (owner_id, contact_email) values (pg_temp.u('d1'), 'c1@moved.local');
select is(
  (select payload ->> 'contact_email' from jobs
    where payload ->> 'template' = 'confirm' and payload ->> 'owner_user_id' = pg_temp.u('d1')::text),
  'c1@moved.local', 'a contact request goes to the address the runner typed');

-- ── 5. Withdrawing ──
update auth.users set email = 'c1@moved.local' where id = pg_temp.u('d1');
set local role authenticated;
select set_config('request.jwt.claims',
  json_build_object('sub', '35380000-0000-4000-8000-0000000000d1', 'role', 'authenticated')::text, true);
select is(decline_safety_contact('35380000-0000-4000-8000-0000000000e1'), false,
  'whoever takes the old address cannot take the contact off the list');
reset role;
select is((select count(*)::int from safety_contacts where id = pg_temp.u('e1')), 1, 'the contact is still on it');
set local role authenticated;
select set_config('request.jwt.claims',
  json_build_object('sub', '35380000-0000-4000-8000-0000000000c1', 'role', 'authenticated')::text, true);
select is(decline_safety_contact('35380000-0000-4000-8000-0000000000e1'), true,
  'the contact withdraws after changing their address');
reset role;
select is((select count(*)::int from safety_contacts where id = pg_temp.u('e1')), 0, 'and is off the list');
select is((select count(*)::int from safety_contacts where id = pg_temp.u('e2')), 1, 'the other contact stays');

select * from finish();
rollback;
