-- A buyer who paid ends with a seat on the order's date or a refund
-- (migration 20280628100000, decisions § 3406).
--
-- Pins, one session at a time: which order may back a seat (its date, its
-- buyer, its money still with the host); a seat another live order paid for is
-- not taken over; one open checkout or one live paid order per buyer and date;
-- an order marked refund_owed_at is on the sweep's worklist and off every
-- seat, through a reinstated date and a cancel that died half way; the webhook lease column; and a
-- series with no timezone moving by occurrence. The two-connection races the
-- locks close cannot be written in one transaction: decisions § 3406 lists the
-- probes that ran them.

begin;

select plan(43);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab46a000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab46e000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ord(n int) returns uuid language sql immutable as $$
  select ('ab46d000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.seat(p_ev int, p_who int, p_at text, p_ord int) returns text language sql immutable as $$
  select format(
    'insert into event_attendees (event_id, user_id, status, instance_start, order_id) values (%L, %L, ''going'', %L, %L)
     on conflict (event_id, user_id, instance_start) do update set status = excluded.status, order_id = excluded.order_id',
    pg_temp.ev(p_ev), pg_temp.person(p_who), p_at, pg_temp.ord(p_ord));
$$;
create function pg_temp.buy(p_ord int, p_ev int, p_who int, p_at text, p_status text, p_until text) returns text language sql immutable as $$
  select format(
    'insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, currency, status, reserved_until)
     values (%L, %L, %L, %L, %L, 2000, ''usd'', %L, %s)',
    pg_temp.ord(p_ord), pg_temp.ev(p_ev), p_at, pg_temp.person(p_who), pg_temp.person(1), p_status, p_until);
$$;
create function pg_temp.keys(p_ev int) returns text language sql stable as $$
  select string_agg(to_char(instance_start at time zone 'UTC', 'YYYY-MM-DD HH24:MI'), ', ' order by id)
    from event_orders where event_id = pg_temp.ev(p_ev);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'p' || n || '@payseat.local', '', now(), now()
  from generate_series(1, 6) n;
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled, payouts_enabled, details_submitted)
values (pg_temp.person(1), 'acct_payseat', true, true, true);
insert into clubs (id, owner_id, name, slug, is_public)
values ('ab46c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Payseat', 'payseat-club', true);
insert into events (id, club_id, author_id, host_user_id, title, starts_at, timezone, recurrence_freq, recurrence_byday, recurrence_count)
select pg_temp.ev(v.n), 'ab46c000-0000-0000-0000-000000000001', pg_temp.person(1), pg_temp.person(1),
       'Event ' || v.n, v.at::timestamptz, v.tz, v.freq, v.byday::text[], v.n_times
  from (values
    (1, '2031-03-01 10:00+00', 'UTC', 'weekly', null, null::int),
    (2, '2031-01-15 10:00+00', null,  'monthly', null, null),
    (3, '2031-01-31 02:00+00', null,  'monthly', null, null),
    (4, '2031-01-30 10:00+00', null,  'monthly', null, null),
    (5, '2031-01-15 10:00+00', null,  'monthly', null, null),
    (6, '2031-03-01 10:00+00', null,  'weekly',   '{SA}', null),
    (7, '2031-03-02 01:00+00', null,  'weekly',   '{SA}', null),
    (8, '2031-03-01 10:00+00', null,  'biweekly', null, null),
    (9, '2031-03-01 10:00+00', null,  'weekly',   null, 3),
    (10, '2031-03-01 10:00+00', null, 'weekly',   null, null)) as v(n, at, tz, freq, byday, n_times);
insert into event_pricing (event_id, price_cents, currency, modality)
values (pg_temp.ev(1), 2000, 'usd', 'in_person');

-- ── Which order backs a seat ────────────────────────────────────────────────

select lives_ok(pg_temp.buy(1, 1, 2, '2031-03-08 10:00+00', 'paid', 'null'), 'fixture: a paid order');
select throws_ok(pg_temp.seat(1, 2, '2031-03-15 10:00+00', 1), '23514', null,
  'an order buys its own date, not another real date of the series');
select throws_ok(pg_temp.seat(1, 3, '2031-03-08 10:00+00', 1), '23514', null,
  'nor a seat for anyone else');

update event_orders set refund_initiated_at = now() where id = pg_temp.ord(1);
select throws_ok(pg_temp.seat(1, 2, '2031-03-08 10:00+00', 1), '23514', 'event_order_backs_no_seat_here',
  'an order being refunded buys no seat');
update event_orders set refund_initiated_at = null, refund_owed_at = now() where id = pg_temp.ord(1);
select throws_ok(pg_temp.seat(1, 2, '2031-03-08 10:00+00', 1), '23514', 'event_order_backs_no_seat_here',
  'nor does one whose money is owed back');
update event_orders set refund_owed_at = null where id = pg_temp.ord(1);
select lives_ok(pg_temp.seat(1, 2, '2031-03-08 10:00+00', 1), 'a live order for this date does');
select lives_ok(pg_temp.seat(1, 2, '2031-03-08 10:00+00', 1), 'and seating it twice is harmless');

-- ── A second order for a seat already paid for ─────────────────────────────

select lives_ok(pg_temp.buy(2, 1, 2, '2031-03-08 10:00+00', 'paid', 'null'), 'fixture: a second paid order, as a double charge leaves');
select throws_ok(pg_temp.seat(1, 2, '2031-03-08 10:00+00', 2), '23514', 'event_seat_already_paid',
  'the second order does not take the seat from the first');
update event_orders set refund_initiated_at = now() where id = pg_temp.ord(1);
select lives_ok(pg_temp.seat(1, 2, '2031-03-08 10:00+00', 2),
  'it does once the first is being refunded');
select is((select count(*)::int from event_attendees where event_id = pg_temp.ev(1) and user_id = pg_temp.person(2)),
  1, 'and there is one seat');

-- A waitlister who has not paid takes the seat with their order.
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(1), pg_temp.person(4), 'waitlisted', '2031-03-08 10:00+00');
select lives_ok(pg_temp.buy(3, 1, 4, '2031-03-08 10:00+00', 'paid', 'null'), 'fixture: a waitlister pays');
select lives_ok(pg_temp.seat(1, 4, '2031-03-08 10:00+00', 3), 'an unpaid waitlist row is claimed with the order');

-- ── One open checkout per buyer and date ───────────────────────────────────

select lives_ok(pg_temp.buy(10, 1, 3, '2031-03-08 10:00+00', 'pending', $$now() + interval '15 minutes'$$),
  'a first click opens a hold');
select throws_ok(pg_temp.buy(11, 1, 3, '2031-03-08 10:00+00', 'pending', $$now() + interval '15 minutes'$$),
  '23505', null, 'a second click at the same moment does not open another');
select lives_ok(pg_temp.buy(12, 1, 3, '2031-03-15 10:00+00', 'pending', $$now() + interval '15 minutes'$$),
  'another date is another purchase');
update event_orders set reserved_until = now() - interval '1 minute' where id = pg_temp.ord(10);
select lives_ok(pg_temp.buy(13, 1, 3, '2031-03-08 10:00+00', 'pending', $$now() + interval '15 minutes'$$),
  'a lapsed hold is replaced');
select throws_ok(pg_temp.buy(14, 1, 4, '2031-03-08 10:00+00', 'pending', $$now() + interval '15 minutes'$$),
  '23505', null, 'a buyer who has paid for the date cannot start paying again');

-- ── The refund worklist ─────────────────────────────────────────────────────

select is((select count(*)::int from event_orders_owed_refund(100) where id = pg_temp.ord(3)), 0,
  'a seated order on a date that is on is not owed');
update event_orders set refund_owed_at = now() where id = pg_temp.ord(3);
select is((select count(*)::int from event_orders_owed_refund(100) where id = pg_temp.ord(3)), 1,
  'one marked owed is, with no called-off date behind it');
update event_orders set refund_initiated_at = now() where id = pg_temp.ord(3);
select is((select count(*)::int from event_orders_owed_refund(100) where id = pg_temp.ord(3)), 0,
  'and not while its refund is in flight');

-- The date is called off, the refund fails, and the host puts the date back on.
insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(1), '2031-03-22 10:00+00', pg_temp.person(1));
select lives_ok(pg_temp.buy(15, 1, 5, '2031-03-22 10:00+00', 'paid', 'null'), 'fixture: a late payer on a called-off date');
update event_orders set refund_owed_at = now() where id = pg_temp.ord(15);
select set_config('request.jwt.claims',
  json_build_object('sub', pg_temp.person(1), 'role', 'authenticated')::text, true);
set local role authenticated;
delete from event_exceptions where event_id = pg_temp.ev(1);
reset role;
select set_config('request.jwt.claims', '', true);
select is((select count(*)::int from event_exceptions where event_id = pg_temp.ev(1)), 0, 'the host reinstated it');
select is((select count(*)::int from event_orders_owed_refund(100) where id = pg_temp.ord(15)), 1,
  'the late payer is still owed their refund');

-- A cancel that died after its stamp, and the buyer pays for the date again.
select lives_ok(pg_temp.buy(16, 1, 6, '2031-03-22 10:00+00', 'paid', 'null'), 'fixture: a paid order for another date');
select lives_ok(pg_temp.seat(1, 6, '2031-03-22 10:00+00', 16), 'with its seat');
update event_orders set refund_owed_at = now() - interval '25 hours', refund_initiated_at = now() - interval '25 hours'
 where id = pg_temp.ord(16);
select lives_ok(pg_temp.buy(17, 1, 6, '2031-03-22 10:00+00', 'pending', $$now() + interval '15 minutes'$$), 'they pay again');
update event_orders set status = 'paid' where id = pg_temp.ord(17);
select lives_ok(pg_temp.seat(1, 6, '2031-03-22 10:00+00', 17), 'and the second order takes the seat');
select is((select string_agg(right(id::text, 2), ',') from event_orders_owed_refund(100) where id in (pg_temp.ord(16), pg_temp.ord(17))), '16',
  'the first is still listed for its refund, and only the first');

-- ── The webhook lease ───────────────────────────────────────────────────────

insert into webhook_events (provider, event_id) values ('revenuecat', 'evt_payseat');
select is((select processing_until from webhook_events where event_id = 'evt_payseat'), null,
  'a writer that knows nothing of the lease records its event as handled');

-- ── A monthly series with no timezone moves ─────────────────────────────────

select lives_ok(pg_temp.buy(21, 2, 2, '2031-02-15 10:00+00', 'paid', 'null'), 'fixture: a February order');
update events set starts_at = '2031-02-15 10:00+00' where id = pg_temp.ev(2);
select is(pg_temp.keys(2), '2031-03-15 10:00', 'a month later moves it a month, where adding 31 days hit no date');

insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, status) values
  (pg_temp.ord(31), pg_temp.ev(3), '2031-03-01 02:00+00', pg_temp.person(2), pg_temp.person(1), 2000, 'paid'),
  (pg_temp.ord(32), pg_temp.ev(3), '2031-03-31 01:00+00', pg_temp.person(3), pg_temp.person(1), 2000, 'paid');
update events set starts_at = '2031-01-31 03:00+00' where id = pg_temp.ev(3);
select is(pg_temp.keys(3), '2031-03-01 03:00, 2031-03-31 02:00',
  'a date bought west of UTC, or after a clock change, keeps its offset');

insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, status) values
  (pg_temp.ord(41), pg_temp.ev(4), '2031-02-28 10:00+00', pg_temp.person(2), pg_temp.person(1), 2000, 'paid'),
  (pg_temp.ord(42), pg_temp.ev(4), '2031-04-30 10:00+00', pg_temp.person(2), pg_temp.person(1), 2000, 'paid');
update events set starts_at = '2031-01-31 10:00+00' where id = pg_temp.ev(4);
select is(pg_temp.keys(4), '2031-02-28 10:00, 2031-04-30 10:00', 'a month-end clamp stays on the month''s end');

insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, status) values
  (pg_temp.ord(51), pg_temp.ev(5), '2031-02-15 10:00+00', pg_temp.person(2), pg_temp.person(1), 2000, 'paid'),
  (pg_temp.ord(52), pg_temp.ev(5), '2031-04-15 10:00+00', pg_temp.person(2), pg_temp.person(1), 2000, 'paid');
update events set starts_at = '2031-01-16 11:00+00' where id = pg_temp.ev(5);
select is(pg_temp.keys(5), '2031-02-16 11:00, 2031-04-16 11:00', 'a day and an hour later moves every order with it');
update events set recurrence_count = 6 where id = pg_temp.ev(5);
select is(pg_temp.keys(5), '2031-02-16 11:00, 2031-04-16 11:00', 'an edit that moves no date moves no order');

-- ── A weekly one ───────────────────────────────────────────────────────────

select lives_ok(format($$
  insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, status)
  select ('ab46d000-0000-0000-0000-' || lpad(v.n::text, 12, '0'))::uuid, ('ab46e000-0000-0000-0000-' || lpad(v.ev::text, 12, '0'))::uuid,
         v.at::timestamptz, %L, %L, 2000, 'paid'
    from (values (61, 6, '2031-03-01 10:00+00'), (62, 6, '2031-03-15 10:00+00'),
                 (71, 7, '2031-03-02 01:00+00'), (72, 7, '2031-03-09 01:00+00'),
                 (81, 8, '2031-03-01 10:00+00'), (82, 8, '2031-03-29 10:00+00'),
                 (91, 9, '2031-03-08 10:00+00'), (92, 9, '2031-03-15 10:00+00'),
                 (101, 10, '2031-03-08 10:00+00'), (102, 10, '2031-04-05 09:00+00')) v(n, ev, at) $$,
  pg_temp.person(2), pg_temp.person(1)), 'fixture: orders on five weekly series');

update events set starts_at = '2031-03-02 10:00+00' where id = pg_temp.ev(6);
select is(pg_temp.keys(6), '2031-03-08 10:00, 2031-03-22 10:00',
  'a Saturday series whose start moves to a Sunday puts its orders on its Saturdays, in order');
update events set starts_at = '2031-03-02 02:00+00' where id = pg_temp.ev(7);
select is(pg_temp.keys(7), '2031-03-02 02:00, 2031-03-09 02:00',
  'a Saturday evening west of UTC is Sunday there, and moves an hour with it');
update events set starts_at = '2031-03-08 10:00+00' where id = pg_temp.ev(8);
select is(pg_temp.keys(8), '2031-03-08 10:00, 2031-04-05 10:00', 'a biweekly series keeps its fortnights');
update events set recurrence_count = 2 where id = pg_temp.ev(9);
select is(pg_temp.keys(9), '2031-03-08 10:00, 2031-03-15 10:00',
  'an order past the new count has nowhere to go: it is kept, on its date');
update events set starts_at = '2031-03-02 12:00+00' where id = pg_temp.ev(10);
select is(pg_temp.keys(10), '2031-03-09 12:00, 2031-04-06 11:00',
  'with no weekdays named the day follows the start, and a clock change keeps its hour');
select is((select count(*)::int from event_orders where event_id in (select pg_temp.ev(n) from generate_series(6, 10) n)),
  10, 'and no order is lost');

select * from finish();
rollback;
