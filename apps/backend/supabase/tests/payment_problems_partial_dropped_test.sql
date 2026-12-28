-- The payments no list showed (migrations 20280701100000 and 20280701100100,
-- decisions § 3431).
--
-- Pins that a paid order is listed when its date leaves the event's schedule, or
-- was gone before the money came, and stops being when the date is put back, the
-- refund is owed or a person settles it; that a class already held is not; that
-- a partial refund the bank sent back is listed with the part that came back; and
-- what an erasure leaves of each.

begin;

select plan(45);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab48a000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab48e000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ord(n int) returns uuid language sql immutable as $$
  select ('ab48d000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.problem(n int) returns text language sql stable as $$
  select string_agg(reason || ' ' || amount_cents, ',' order by reason) from payment_problems() where problem_id = pg_temp.ord(n);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'd' || n || '@dropped.local', '', now(), now()
  from generate_series(1, 13) n;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab48c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Dropped', 'dropped-club', true);
-- Saturdays, and Sundays since 2020.
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq) values
  (pg_temp.ev(1), 'ab48c000-0000-0000-0000-000000000001', pg_temp.person(1), 'One', '2031-03-01 10:00+00', 'UTC', 'weekly'),
  (pg_temp.ev(2), 'ab48c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Two', '2020-03-01 10:00+00', 'UTC', 'weekly');

insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status,
                          stripe_payment_intent_id, stripe_checkout_session_id, paid_at, seated_at)
select pg_temp.ord(v.n), pg_temp.ev(v.e), v.at::timestamptz, pg_temp.person(v.who), 2000, 'usd', v.status,
       case when v.status <> 'pending' then 'pi_dr_' || v.n end, 'cs_dr_' || v.n,
       case when v.status <> 'pending' then now() end, case when v.status <> 'pending' then now() end
  from (values
    (1, 1, 2, '2031-03-15 10:00+00', 'paid'),
    (2, 1, 3, '2031-03-01 10:00+00', 'paid'),
    (3, 1, 4, '2031-03-15 10:00+00', 'pending'),
    (4, 1, 5, '2031-03-22 10:00+00', 'paid'),
    (5, 1, 6, '2031-03-01 10:00+00', 'partially_refunded'),
    (6, 1, 7, '2031-03-01 10:00+00', 'partially_refunded'),
    (7, 1, 8, '2031-03-22 10:00+00', 'paid'),
    (9, 1, 4, '2031-03-08 10:00+00', 'partially_refunded'),
    (10, 1, 10, '2031-03-22 10:00+00', 'partially_refunded'),
    (11, 1, 11, '2031-03-22 10:00+00', 'partially_refunded'),
    (12, 1, 12, '2031-03-22 10:00+00', 'partially_refunded'),
    (13, 1, 13, '2031-03-01 10:00+00', 'refund_failed'),
    (8, 2, 2, '2020-03-08 10:00+00', 'paid')) as v(n, e, who, at, status);

-- ── A date the event dropped ────────────────────────────────────────────────

select is(pg_temp.problem(1), null, 'a seat on a date of the series is not a problem');
update events set recurrence_until = '2031-03-10 00:00+00' where id = pg_temp.ev(1);
select is(pg_temp.problem(1), 'date_dropped 2000', 'an edit that drops the date lists what was paid for it');
select is(pg_temp.problem(2), null, 'and not what was paid for a date that stays');
select is(
  (select date_dropped_at from event_orders where id = pg_temp.ord(3)), null, 'an open checkout is not a payment yet');
update event_orders set status = 'paid', stripe_payment_intent_id = 'pi_dr_3', paid_at = now(), seated_at = now()
 where id = pg_temp.ord(3);
select is(pg_temp.problem(3), 'date_dropped 2000', 'one paid for once the date was gone is listed too');
update event_orders set refund_owed_at = now() where id = pg_temp.ord(3);
select is(pg_temp.problem(3), null, 'not while its refund is on its way');

update events set recurrence_until = null where id = pg_temp.ev(1);
select is(pg_temp.problem(1), null, 'a date put back is a date again');
select is(
  (select count(*)::int from event_orders where event_id = pg_temp.ev(1) and date_dropped_at is not null), 0,
  'and no order says otherwise');
select is(current_setting('threkir.event_reschedule', true), '', 'the edit leaves its write permission behind closed');

update events set recurrence_until = '2031-03-10 00:00+00' where id = pg_temp.ev(1);
select lives_ok(
  format('select settle_payment_problem(%L, ''date_dropped'', ''moved to the next class'')', pg_temp.ord(1)),
  'a person can settle a dropped date');
select is(pg_temp.problem(1), null, 'a settled one is off the list');
update payment_problem_settlements set settled_at = now() - interval '1 day' where problem_id = pg_temp.ord(1);
select is(pg_temp.problem(1), 'date_dropped 2000', 'and listed again when the date is dropped after that');

update events set recurrence_until = '2020-03-05 00:00+00' where id = pg_temp.ev(2);
select is(
  (select date_dropped_at from event_orders where id = pg_temp.ord(8)), null,
  'a class already held is not dropped by a later edit');

update event_orders set refund_initiated_at = now() - interval '1 day' where id = pg_temp.ord(4);
select is(pg_temp.problem(4), null, 'a refund made yesterday has time to arrive');
update event_orders set refund_initiated_at = now() - interval '4 days' where id = pg_temp.ord(4);
select is(pg_temp.problem(4), 'date_dropped 2000', 'one that never does leaves the payment listed');

select set_config('request.jwt.claims', json_build_object('sub', pg_temp.person(5), 'role', 'authenticated')::text, true);
select throws_ok(
  format('update event_orders set date_dropped_at = null where id = %L', pg_temp.ord(4)), '42501', null,
  'no client clears the mark');
select set_config('request.jwt.claims', '', true);

-- ── Part of a payment, sent back ────────────────────────────────────────────

select is(pg_temp.problem(5), null, 'a partial refund that arrived is not a problem');
insert into payment_refunds (stripe_refund_id, event_order_id, amount_cents, status, failed_at) values
  ('re_dr_5a', pg_temp.ord(5), 500, 'failed', now() - interval '2 days'),
  ('re_dr_5b', pg_temp.ord(5), 300, 'succeeded', null);
select is(pg_temp.problem(5), 'part_refund_returned 500', 'one the bank sent back is listed, with what came back');
select settle_payment_problem(pg_temp.ord(5), 'part_refund_returned', 'bank transfer');
select is(pg_temp.problem(5), null, 'a part returned by hand is off the list');
update payment_problem_settlements set settled_at = now() - interval '1 day' where problem_id = pg_temp.ord(5);
update payment_refunds set status = 'failed', failed_at = now() where stripe_refund_id = 're_dr_5b';
select is(pg_temp.problem(5), 'part_refund_returned 300', 'a second part that fails later is listed alone');

update event_orders set refund_owed_at = now() - interval '5 days' where id = pg_temp.ord(9);
select settle_payment_problem(pg_temp.ord(9), 'refund_stuck', 'bank transfer');
insert into payment_refunds (stripe_refund_id, event_order_id, amount_cents, status, failed_at)
values ('re_dr_9', pg_temp.ord(9), 500, 'failed', now() + interval '1 minute');
select is(pg_temp.problem(9), 'part_refund_returned 500', 'a part that fails after the rest was returned by hand is a new debt');

-- Both at once, on orders 10 to 12.
insert into payment_refunds (stripe_refund_id, event_order_id, amount_cents, status, failed_at)
select 're_dr_' || n, pg_temp.ord(n), 500, 'failed', now() - interval '1 hour' from generate_series(10, 12) n;
select is(pg_temp.problem(10), 'date_dropped 2000,part_refund_returned 500', 'a dropped date and a part sent back are two entries');
select settle_payment_problem(pg_temp.ord(10), 'date_dropped', 'moved to the next class');
select is(pg_temp.problem(10), 'part_refund_returned 500', 'settling the date leaves the part owed');
select settle_payment_problem(pg_temp.ord(11), 'part_refund_returned', 'bank transfer');
select is(pg_temp.problem(11), 'date_dropped 2000', 'and returning the part leaves the date open');

update event_orders set refunded_at = now() - interval '1 day' where id = pg_temp.ord(13);
select is(pg_temp.problem(13), 'refund_returned 2000', 'a returned refund with no record of its own is the whole payment');
insert into payment_refunds (stripe_refund_id, event_order_id, amount_cents, status, failed_at) values
  ('re_dr_13a', pg_temp.ord(13), 900, 'failed', now() - interval '2 days'),
  ('re_dr_13b', pg_temp.ord(13), 500, 'failed', now());
select is(pg_temp.problem(13), 'part_refund_returned 500', 'one of two refunds that made it whole is only that much');

insert into runs (id, user_id, started_at, duration_s, distance_m, source)
values (pg_temp.ord(60), pg_temp.person(9), now(), 600, 2000, 'app');
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled, payouts_enabled, details_submitted)
values (pg_temp.person(9), 'acct_dropped_9', true, true, true);
insert into fundraisers (id, owner_user_id, run_id, charity_name, title, goal_cents)
values (pg_temp.ord(60), pg_temp.person(9), pg_temp.ord(60), 'C', 'T', 100000);
insert into donations (id, fundraiser_id, owner_user_id, amount_cents, status, stripe_payment_intent_id, paid_at, refunded_cents)
values (pg_temp.ord(61), pg_temp.ord(60), pg_temp.person(9), 5000, 'partially_refunded', 'pi_dr_61', now(), 1000);
insert into payment_refunds (stripe_refund_id, donation_id, amount_cents, status, failed_at)
values ('re_dr_61', pg_temp.ord(61), 1000, 'canceled', now());
select is(pg_temp.problem(61), 'part_refund_returned 1000', 'a donation is listed the same way');

-- ── What an erasure leaves ──────────────────────────────────────────────────

select lives_ok(
  $$ delete from auth.users where id in (select pg_temp.person(n) from unnest(array[2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13]) n) $$,
  'the buyers and the page''s owner can be erased');
select results_eq(
  $$ select stripe_payment_intent_id, state, amount_cents from unmatched_payments
      where stripe_payment_intent_id like 'pi_dr_%' order by id $$,
  $$ values ('pi_dr_1'::text, 'needs_person'::text, 2000), ('pi_dr_2', 'refunded', 2000), ('pi_dr_3', 'refund_due', 2000), ('pi_dr_5', 'refunded', 2000),
            ('pi_dr_6', 'refunded', 2000), ('pi_dr_7', 'needs_person', 2000), ('pi_dr_8', 'refunded', 2000),
            ('pi_dr_9', 'refund_due', 2000), ('pi_dr_10', 'needs_person', 2000), ('pi_dr_11', 'needs_person', 2000),
            ('pi_dr_12', 'needs_person', 2000), ('pi_dr_13', 'refunded', 2000),
            ('pi_dr_61', 'refunded', 5000) $$,
  'a dropped date, a part sent back and a part that still can be are kept, and so is a payment that stands (§ 3440)');
select is(pg_temp.problem(1), 'date_dropped 2000', 'the dropped date stays on the list by that name');
select is(pg_temp.problem(5), 'part_refund_returned 300', 'so does the part still owed, and not the one settled before');
select is(pg_temp.problem(61), 'part_refund_returned 1000', 'and a donation''s');
select is(pg_temp.problem(9), 'part_refund_returned 500', 'and one that failed after the rest was returned by hand');
select is(pg_temp.problem(10), 'part_refund_returned 500', 'and one whose dropped date was settled');
select is(pg_temp.problem(11), 'date_dropped 2000', 'a returned part does not come back with the erasure');
select is(pg_temp.problem(12), 'date_dropped 2000,part_refund_returned 500', 'with neither settled, both are kept');
select settle_payment_problem(pg_temp.ord(12), 'date_dropped', 'agreed');
select is(pg_temp.problem(12), 'part_refund_returned 500', 'and after the erasure too the date does not settle the part');
select is(pg_temp.problem(13), 'part_refund_returned 500', 'a half that came back is kept as that half');
select is(pg_temp.problem(6), null, 'a part that arrived is not listed');
select results_eq(
  format('select failed_refund_ids, failed_refund_at, failed_refund_cents from unmatched_payments where id = %L', pg_temp.ord(5)),
  $$ values ('{re_dr_5a,re_dr_5b}'::text[], array[now() - interval '2 days', now()], array[500, 300]) $$,
  'each failure is kept with its time and amount');
select settle_payment_problem(pg_temp.ord(7), 'date_dropped', 'refunded by hand');
select is(pg_temp.problem(7), null, 'a dropped date can be settled after the erasure');
update payment_problem_settlements set settled_at = now() - interval '181 days' where problem_id in (pg_temp.ord(7), pg_temp.ord(12));
update unmatched_payments set created_at = now() - interval '182 days', state_changed_at = now() - interval '182 days', instance_start = now() - interval '3 days'
 where id in (pg_temp.ord(7), pg_temp.ord(10), pg_temp.ord(12));
select is(purge_finished_unmatched_payments(), 1, 'and is purged once it has been settled long enough, but nothing with a part still owed is');

-- ── Who can reach any of it ─────────────────────────────────────────────────

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated', 'service_role']) r,
          unnest(array['returned_refund_cents(uuid)', 'returned_refunds_settled_at(uuid)', 'unmatched_returned_parts(uuid)',
                       'failed_refund_cents(uuid,integer,timestamptz)', 'only_parts_returned(uuid,integer,timestamptz)', 'stamp_order_date_dropped()', 'stamp_orders_of_dropped_dates()']) f
    where has_function_privilege(r, 'private.' || f, 'execute')),
  0, 'no role calls the new private functions directly');
select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_function_privilege(r, 'public.payment_problems()', 'execute')
       or has_function_privilege(r, 'public.purge_finished_unmatched_payments()', 'execute')),
  0, 'the rebuilt list and purge stay out of reach of a client');
select is(
  (select string_agg(tgname, ',' order by tgname) from pg_trigger
    where tgrelid = 'public.events'::regclass
      and tgname in ('events_move_rescheduled_rows', 'events_stamp_dropped_dates')),
  'events_move_rescheduled_rows,events_stamp_dropped_dates',
  'orders follow their date before any is called dropped');

select * from finish();
rollback;
