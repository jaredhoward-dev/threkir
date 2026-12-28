-- event_place_open (20280719100000, decisions § 3491): each person takes one
-- place at checkout, whether going, mid-checkout, holding a waitlist offer or two
-- of those at once; and two buyers racing for the last place never both get it.

begin;
select plan(28);

create function pg_temp.u(n integer) returns uuid language sql immutable as
  $$ select ('aaaa3491-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.e(n integer) returns uuid language sql immutable as
  $$ select ('cccc3491-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create temp table t_occ as select now() + interval '7 days' as i;

-- 1 hosts. 2 is the holder of a free place. 3, 4, 5 and 6 are other runners.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(n), 'authenticated', 'authenticated', 'place-' || n || '@evt.local', '', now(), now()
  from generate_series(1, 6) n;
insert into clubs (id, owner_id, name, slug, is_public)
values ('bbbb3491-0000-0000-0000-000000000001', pg_temp.u(1), 'Place Studio', 'place-studio-3491', true);
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values (pg_temp.u(1), 'acct_test_place_host', true);

-- E1: the holder who pays, then a race. E2: waitlist offers. E3: a holder who
-- lets go while paying. E4: no cap. E5: a cap lowered below the number going.
insert into events (id, club_id, title, starts_at, author_id, host_user_id, category, capacity)
select pg_temp.e(n), 'bbbb3491-0000-0000-0000-000000000001', 'Place ' || n, i,
       pg_temp.u(1), pg_temp.u(1), 'class', cap
  from t_occ, (values (1, 2), (2, 1), (3, 1), (4, null), (5, 2)) v(n, cap);

-- Free places, taken before the events had a price.
insert into event_attendees (event_id, user_id, status, instance_start)
select pg_temp.e(e), pg_temp.u(u), 'going', i
  from t_occ, (values (1, 2), (3, 2), (4, 2), (5, 2), (5, 3)) v(e, u);
insert into event_pricing (event_id, price_cents)
select pg_temp.e(n), 2200 from generate_series(1, 5) n;
update events set capacity = 1 where id = pg_temp.e(5);

create function pg_temp.open(p_event integer, p_buyer integer) returns boolean language sql as
  $$ select public.event_place_open(pg_temp.e(p_event), (select i from t_occ), pg_temp.u(p_buyer)) $$;

-- What checkout writes for a buyer it let through.
create function pg_temp.checkout(p_event integer, p_buyer integer, p_until timestamptz default now() + interval '15 minutes')
returns uuid language sql as $$
  insert into event_orders (event_id, instance_start, buyer_user_id, host_user_id,
                            amount_cents, platform_fee_cents, status, reserved_until)
  select pg_temp.e(p_event), i, pg_temp.u(p_buyer), pg_temp.u(1), 2200, 110, 'pending', p_until from t_occ
  returning id $$;

-- What the webhook writes when the payment lands; answers with the seat it got.
create function pg_temp.pay(p_event integer, p_buyer integer) returns text language plpgsql as $$
declare
  v_order uuid;
  v_status text;
begin
  update event_orders set status = 'paid', paid_at = now()
   where event_id = pg_temp.e(p_event) and buyer_user_id = pg_temp.u(p_buyer) and status = 'pending'
  returning id into v_order;
  insert into event_attendees (event_id, user_id, status, instance_start, order_id)
  select pg_temp.e(p_event), pg_temp.u(p_buyer), 'going', i, v_order from t_occ
  on conflict (event_id, user_id, instance_start)
    do update set status = excluded.status, order_id = excluded.order_id
  returning status into v_status;
  return v_status;
end $$;

create function pg_temp.going(p_event integer) returns integer language sql as
  $$ select count(*)::integer from event_attendees where event_id = pg_temp.e(p_event) and status = 'going' $$;

-- ── E1: a holder who is paying takes one place ──
select is(pg_temp.open(1, 3), true, 'one of two places is taken, so a buyer may pay');
select isnt(pg_temp.checkout(1, 2), null, 'the holder of the free place starts to pay for it');
select is(pg_temp.open(1, 3), true, 'and still takes one place, not two');
select is(pg_temp.open(1, 2), true, 'the holder may pay for their own place');

-- ── two buyers racing for the last place ──
-- Both ask before either has an order, so both are let through to Stripe.
select is(pg_temp.open(1, 4), true, 'the second buyer asks before the first has an order');
select isnt(pg_temp.checkout(1, 3), null, 'the first buyer opens a checkout');
select is(pg_temp.open(1, 4), false, 'from then on the date is full for anybody else');
select is(pg_temp.open(1, 2), true, 'but not for the holder');
select is(pg_temp.open(1, 3), true, 'and a buyer''s own checkout is not counted against them');
select isnt(pg_temp.checkout(1, 4), null, 'the second buyer, let through earlier, opens one too');
select is(pg_temp.pay(1, 4), 'going', 'whoever pays first is seated');
select is(pg_temp.pay(1, 3), 'waitlisted', 'the other is not, and the webhook refunds them');
select is(pg_temp.pay(1, 2), 'going', 'the holder''s payment keeps the place they had');
select is(pg_temp.going(1), 2, 'two places, two people');

-- ── E2: waitlist offers ──
insert into event_attendees (event_id, user_id, status, instance_start)
select pg_temp.e(2), pg_temp.u(3), 'waitlisted', i from t_occ;
update event_attendees set offer_expires_at = now() + interval '1 hour'
 where event_id = pg_temp.e(2) and user_id = pg_temp.u(3);
select is(pg_temp.open(2, 4), false, 'a live offer holds the place against a stranger');
select is(pg_temp.open(2, 3), true, 'and not against the runner it was made to');
update event_attendees set offer_expires_at = now() - interval '1 minute'
 where event_id = pg_temp.e(2) and user_id = pg_temp.u(3);
select is(pg_temp.open(2, 4), true, 'a lapsed offer holds nothing');
select isnt(pg_temp.checkout(2, 3), null, 'its runner is on Stripe''s page after all');
select is(pg_temp.open(2, 4), false, 'so the place is held');
update events set capacity = 2 where id = pg_temp.e(2);
select is(pg_temp.open(2, 4), true, 'once: an offer and a checkout are one person');

-- ── E3: a holder who lets go while paying still has a checkout open ──
select isnt(pg_temp.checkout(3, 2), null, 'the holder starts to pay');
update event_attendees set status = 'declined'
 where event_id = pg_temp.e(3) and user_id = pg_temp.u(2);
select is(pg_temp.open(3, 3), false, 'their checkout keeps the place');
update event_orders set reserved_until = now() - interval '1 second'
 where event_id = pg_temp.e(3) and buyer_user_id = pg_temp.u(2);
select is(pg_temp.open(3, 3), true, 'until the hold runs out');

-- ── E4, E5 and the edges ──
select is(pg_temp.open(4, 3), true, 'an event with no cap is always open');
select is(
  array[pg_temp.open(5, 2), pg_temp.open(5, 4)], array[true, false],
  'over a lowered cap a holder may pay and nobody else may');
select is(
  public.event_place_open('cccc3491-0000-0000-0000-00000000dead', now(), pg_temp.u(3)), null,
  'an event that is gone is no answer');
select is(
  array[has_function_privilege('anon', 'public.event_place_open(uuid, timestamptz, uuid)', 'execute'),
        has_function_privilege('authenticated', 'public.event_place_open(uuid, timestamptz, uuid)', 'execute')],
  array[false, false], 'no client may ask it about somebody else');
select is(
  has_function_privilege('service_role', 'public.event_place_open(uuid, timestamptz, uuid)', 'execute'),
  true, 'events-checkout may');

select * from finish();
rollback;
