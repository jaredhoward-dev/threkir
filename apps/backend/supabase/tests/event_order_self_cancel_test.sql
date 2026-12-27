-- The order ledger is closed to clients (migration 20280628100000, decisions
-- § 3406). 20270303_001 let a buyer stamp refund_initiated_at on their own paid
-- order; events-cancel writes the stamp as the service role, no released app
-- ever wrote it, and a buyer who did was left paid with no seat. Pins:
--   * a buyer reads their own order and changes nothing on it, the stamp
--     included, paid or pending,
--   * a stranger changes nothing either,
--   * the service role still stamps, marks and moves status.

begin;
select plan(5);

-- ── Fixtures: host (club owner), buyer, stranger ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('aaaa3303-0000-0000-0000-000000000001', 'authenticated', 'authenticated',
   'sc-host@evt.local', '', now(), now()),
  ('aaaa3303-0000-0000-0000-000000000002', 'authenticated', 'authenticated',
   'sc-buyer@evt.local', '', now(), now()),
  ('aaaa3303-0000-0000-0000-000000000003', 'authenticated', 'authenticated',
   'sc-stranger@evt.local', '', now(), now());

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';

insert into clubs (id, owner_id, name, slug, is_public)
values ('bbbb3303-0000-0000-0000-000000000001',
        'aaaa3303-0000-0000-0000-000000000001', 'Studio P2', 'sc-studio', true);

insert into events (id, club_id, title, starts_at, author_id, host_user_id, category)
values ('cccc3303-0000-0000-0000-000000000001',
        'bbbb3303-0000-0000-0000-000000000001', 'Reformer Pilates',
        '2026-07-01 18:00+00', 'aaaa3303-0000-0000-0000-000000000001',
        'aaaa3303-0000-0000-0000-000000000001', 'class');

-- The buyer's PAID order, and a PENDING order (to prove the policy is
-- scoped to 'paid').
insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id,
                          amount_cents, platform_fee_cents, status, paid_at)
values
  ('dddd3303-0000-0000-0000-000000000001',
   'cccc3303-0000-0000-0000-000000000001', '2026-07-01 18:00+00',
   'aaaa3303-0000-0000-0000-000000000002', 'aaaa3303-0000-0000-0000-000000000001',
   2200, 110, 'paid', now()),
  ('dddd3303-0000-0000-0000-000000000002',
   'cccc3303-0000-0000-0000-000000000001', '2026-07-01 18:00+00',
   'aaaa3303-0000-0000-0000-000000000002', 'aaaa3303-0000-0000-0000-000000000001',
   2200, 110, 'pending', null);

-- ── as the BUYER ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"aaaa3303-0000-0000-0000-000000000002","role":"authenticated"}';

select is(
  (select count(*)::int from event_orders where id = 'dddd3303-0000-0000-0000-000000000001'),
  1,
  'the buyer reads their own order'
);

-- No policy admits an UPDATE, so each of these matches no row.
update event_orders set refund_initiated_at = now()
  where id in ('dddd3303-0000-0000-0000-000000000001', 'dddd3303-0000-0000-0000-000000000002');
update event_orders set status = 'refunded', amount_cents = 1
  where id = 'dddd3303-0000-0000-0000-000000000001';

-- ── as the STRANGER ──
set local "request.jwt.claims" = '{"sub":"aaaa3303-0000-0000-0000-000000000003","role":"authenticated"}';
update event_orders set refund_initiated_at = '1999-01-01'
  where id = 'dddd3303-0000-0000-0000-000000000001';

-- ── re-read as service role ──
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';

select is(
  (select count(*)::int from event_orders
    where buyer_user_id = 'aaaa3303-0000-0000-0000-000000000002' and refund_initiated_at is not null),
  0,
  'neither the buyer nor a stranger can stamp a refund, on a paid order or a pending one'
);

select results_eq(
  $$ select status, amount_cents from event_orders where id = 'dddd3303-0000-0000-0000-000000000001' $$,
  $$ values ('paid', 2200) $$,
  'and the status and amount never moved'
);

select lives_ok(
  $$ update event_orders set refund_owed_at = now(), refund_initiated_at = now(), refund_attempt = 1
     where id = 'dddd3303-0000-0000-0000-000000000001' $$,
  'the service role marks, stamps and counts a refund'
);

-- Positive control: the service role (the webhook) still moves status freely.
select lives_ok(
  $$ update event_orders set status = 'refunded', refunded_at = now()
     where id = 'dddd3303-0000-0000-0000-000000000001' $$,
  'the service role (webhook) can move an order''s status to refunded'
);

select * from finish();
rollback;
