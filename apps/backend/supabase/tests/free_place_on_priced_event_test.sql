-- A place taken while an event was free, on an event priced since (decisions
-- § 3480): its holder can delete their own row with no order behind it, the seat
-- goes to the waitlist, and the same delete never touches a paid place.

begin;
select plan(5);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('aaaa3480-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'fp-host@evt.local', '', now(), now()),
  ('aaaa3480-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'fp-free@evt.local', '', now(), now()),
  ('aaaa3480-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'fp-paid@evt.local', '', now(), now()),
  ('aaaa3480-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'fp-wait@evt.local', '', now(), now());

insert into clubs (id, owner_id, name, slug, is_public)
values ('bbbb3480-0000-0000-0000-000000000001',
        'aaaa3480-0000-0000-0000-000000000001', 'Free Place Studio', 'fp-studio', true);

insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values ('aaaa3480-0000-0000-0000-000000000001', 'acct_test_fp_host', true);

insert into events (id, club_id, title, starts_at, author_id, host_user_id, category, capacity)
values ('cccc3480-0000-0000-0000-000000000001', 'bbbb3480-0000-0000-0000-000000000001',
        'Free Then Priced', now() + interval '7 days',
        'aaaa3480-0000-0000-0000-000000000001', 'aaaa3480-0000-0000-0000-000000000001', 'class', 2);

insert into event_attendees (event_id, user_id, status, instance_start)
values ('cccc3480-0000-0000-0000-000000000001', 'aaaa3480-0000-0000-0000-000000000002',
        'going', now() + interval '7 days');

insert into event_pricing (event_id, price_cents)
values ('cccc3480-0000-0000-0000-000000000001', 2200);

insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id,
                          amount_cents, platform_fee_cents, status, paid_at)
values ('dddd3480-0000-0000-0000-000000000001', 'cccc3480-0000-0000-0000-000000000001',
        now() + interval '7 days', 'aaaa3480-0000-0000-0000-000000000003',
        'aaaa3480-0000-0000-0000-000000000001', 2200, 110, 'paid', now());
insert into event_attendees (event_id, user_id, status, instance_start, order_id)
values ('cccc3480-0000-0000-0000-000000000001', 'aaaa3480-0000-0000-0000-000000000003',
        'going', now() + interval '7 days', 'dddd3480-0000-0000-0000-000000000001');
insert into event_attendees (event_id, user_id, status, instance_start)
values ('cccc3480-0000-0000-0000-000000000001', 'aaaa3480-0000-0000-0000-000000000004',
        'waitlisted', now() + interval '7 days');

select is(
  (select count(*)::int from event_attendees
   where event_id = 'cccc3480-0000-0000-0000-000000000001' and status = 'going'),
  2, 'the free place stands beside the paid one once the event has a price');

set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaa3480-0000-0000-0000-000000000003","role":"authenticated"}';
delete from event_attendees
where event_id = 'cccc3480-0000-0000-0000-000000000001'
  and user_id = 'aaaa3480-0000-0000-0000-000000000003'
  and order_id is null;
reset role;
select is(
  (select status from event_attendees
   where event_id = 'cccc3480-0000-0000-0000-000000000001'
     and user_id = 'aaaa3480-0000-0000-0000-000000000003'),
  'going', 'the orderless delete leaves a paid place alone');

set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaa3480-0000-0000-0000-000000000002","role":"authenticated"}';
select lives_ok(
  $$ delete from event_attendees
     where event_id = 'cccc3480-0000-0000-0000-000000000001'
       and user_id = 'aaaa3480-0000-0000-0000-000000000002'
       and order_id is null $$,
  'the holder of a free place may give it up');
reset role;
select is(
  (select count(*)::int from event_attendees
   where event_id = 'cccc3480-0000-0000-0000-000000000001'
     and user_id = 'aaaa3480-0000-0000-0000-000000000002'),
  0, 'and it is gone');
select isnt(
  (select offer_expires_at from event_attendees
   where event_id = 'cccc3480-0000-0000-0000-000000000001'
     and user_id = 'aaaa3480-0000-0000-0000-000000000004'),
  null, 'the freed seat is offered to the waitlist');

select * from finish();
rollback;
