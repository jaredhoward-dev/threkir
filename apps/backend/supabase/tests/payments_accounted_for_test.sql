-- No payment is ever unknown to us (migration 20280629150000, decisions § 3422).
--
-- Pins the list of payments that need a person and each reason on it, that its
-- alert fails its own run, that settling an entry removes only that problem;
-- that the buyer is told once and can read why; and what an erasure leaves: a
-- host goes and the buyers keep order and seat, a club owner goes and every
-- buyer still owed money is on the list, a buyer goes and nothing is refunded.

begin;

select plan(37);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab47a000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab47e000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ord(n int) returns uuid language sql immutable as $$
  select ('ab47d000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.problem(p_id uuid) returns text language sql stable as $$
  select string_agg(reason, ',') from payment_problems() where problem_id = p_id;
$$;
create function pg_temp.notices(p_who int) returns int language sql stable as $$
  select count(*)::int from notifications where user_id = pg_temp.person(p_who) and kind = 'payment_returned';
$$;

-- 1 owns the club, 2 hosts event 1 for a fee, 3 to 6 buy, 7 owns club 2.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'm' || n || '@moneytell.local', '', now(), now()
  from generate_series(1, 7) n;
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled, payouts_enabled, details_submitted)
select pg_temp.person(n), 'acct_moneytell_' || n, true, true, true from unnest(array[2, 7]) n;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab47c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Moneytell', 'moneytell-club', true),
  ('ab47c000-0000-0000-0000-000000000002', pg_temp.person(7), 'Moneytell 2', 'moneytell-club-2', true);
insert into events (id, club_id, author_id, host_user_id, title, starts_at, timezone, recurrence_freq) values
  (pg_temp.ev(1), 'ab47c000-0000-0000-0000-000000000001', pg_temp.person(1), pg_temp.person(2), 'One', '2031-03-01 10:00+00', 'UTC', 'weekly'),
  (pg_temp.ev(2), 'ab47c000-0000-0000-0000-000000000002', pg_temp.person(7), pg_temp.person(7), 'Two', '2020-03-01 10:00+00', 'UTC', 'weekly');
insert into event_pricing (event_id, price_cents, currency, modality)
values (pg_temp.ev(1), 2000, 'usd', 'in_person');

insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, currency,
                          status, stripe_payment_intent_id, stripe_checkout_session_id, paid_at, created_at)
select pg_temp.ord(v.n), pg_temp.ev(1), v.at::timestamptz, pg_temp.person(v.who), pg_temp.person(2), 2000, 'usd',
       v.status, case when v.status <> 'pending' then 'pi_mt_' || v.n end, 'cs_mt_' || v.n,
       case when v.status <> 'pending' then now() - v.age::interval end, now() - v.age::interval
  from (values
    (1, 3, '2031-03-01 10:00+00', 'paid', '4 days'),
    (2, 4, '2031-03-01 10:00+00', 'paid', '4 days'),
    (3, 5, '2031-03-01 10:00+00', 'paid', '1 hour'),
    (4, 6, '2031-03-01 10:00+00', 'pending', '15 days'),
    (5, 5, '2031-03-08 10:00+00', 'refund_failed', '4 days'),
    (6, 6, '2031-03-15 10:00+00', 'paid', '4 days')) as v(n, who, at, status, age);

-- ── The list ────────────────────────────────────────────────────────────────

select is(pg_temp.problem(pg_temp.ord(1)), 'paid_without_seat', 'a paid order with no seat after three days');
insert into event_attendees (event_id, user_id, status, instance_start, order_id)
values (pg_temp.ev(1), pg_temp.person(3), 'going', '2031-03-01 10:00+00', pg_temp.ord(1));
select is(pg_temp.problem(pg_temp.ord(1)), null, 'its seat settles it');
update event_orders set seated_at = now() where id = pg_temp.ord(6);
select is(pg_temp.problem(pg_temp.ord(6)), null, 'a buyer who had the seat and left is not a problem');
select is(pg_temp.problem(pg_temp.ord(3)), null, 'nor is an order Stripe may still be retrying');
select is(pg_temp.problem(pg_temp.ord(4)), 'no_outcome', 'a checkout with no answer after 14 days');
select is(pg_temp.problem(pg_temp.ord(5)), 'refund_returned', 'a refund the bank sent back');

update event_orders set refund_owed_at = now() - interval '1 day', unseated_reason = 'full' where id = pg_temp.ord(2);
select is(pg_temp.problem(pg_temp.ord(2)), null, 'a refund owed since yesterday is the sweep''s');
update event_orders set refund_owed_at = now() - interval '4 days' where id = pg_temp.ord(2);
select is(pg_temp.problem(pg_temp.ord(2)), 'refund_stuck', 'after three days of sweeps it is a person''s');

insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, subject_id, amount_cents, currency) values
  (pg_temp.ord(90), 'pi_mt_90', 'unknown_order', 'needs_person', pg_temp.ord(99), 2000, 'usd'),
  (pg_temp.ord(91), 'pi_mt_91', 'unknown_donation', 'refund_due', pg_temp.ord(98), 5000, 'usd');
select is(pg_temp.problem(pg_temp.ord(90)), 'origin_unknown', 'a payment nothing marks needs a person at once');
select is(pg_temp.problem(pg_temp.ord(91)), null, 'one of ours is being refunded');
select ok((select array_agg(stripe_payment_intent_id) from unmatched_refunds_due(100)) @> array['pi_mt_91']
          and not (select array_agg(stripe_payment_intent_id) from unmatched_refunds_due(100)) @> array['pi_mt_90'],
  'the sweep is given ours and never the unmarked one');
update unmatched_payments set created_at = now() - interval '4 days' where id = pg_temp.ord(91);
select is(pg_temp.problem(pg_temp.ord(91)), 'refund_stuck', 'and listed if that goes on for three days');

-- ── The alert, and settling ─────────────────────────────────────────────────

select throws_like(
  $$ select private.raise_when_alerting('payment-problems-alert', s, (s ->> 'alerting')::boolean) from payment_problems_summary() s $$,
  'payment-problems-alert alerting:%', 'the alert fails its run while anything is listed');
select throws_ok(
  format('select settle_payment_problem(%L, ''refund_stuck'', ''x'')', pg_temp.ord(90)), 'P0002', 'payment_problem_not_found',
  'only a problem that is listed can be settled');
select throws_ok(
  format('select settle_payment_problem(%L, ''origin_unknown'', ''  '')', pg_temp.ord(90)), '23514', null,
  'and only with a note');
select lives_ok(
  format('select settle_payment_problem(%L, ''origin_unknown'', ''refunded by hand'')', pg_temp.ord(90)), 'a person settles one');
select is(pg_temp.problem(pg_temp.ord(90)), null, 'it is off the list');
update unmatched_payments set state = 'refund_failed' where id = pg_temp.ord(90);
select is(pg_temp.problem(pg_temp.ord(90)), 'refund_returned', 'a later, different problem with it is listed again');

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r,
          unnest(array['payment_problems()', 'payment_problems_summary()', 'unmatched_refunds_due(integer)',
                       'settle_payment_problem(uuid, text, text)']) f
    where has_function_privilege(r, 'public.' || f, 'execute')),
  0, 'no client role reaches the list');

-- ── Telling the buyer ───────────────────────────────────────────────────────

select is(pg_temp.notices(4), 1, 'the buyer whose payment came back is told');
update event_orders set refund_owed_at = now(), unseated_reason = 'full' where id = pg_temp.ord(2);
select is(pg_temp.notices(4), 1, 'once, whatever a retry writes');
insert into unmatched_payments (stripe_payment_intent_id, reason, state, subject_id, amount_cents, currency)
values ('pi_mt_92', 'second_payment', 'refund_due', pg_temp.ord(1), 2000, 'usd');
select is(pg_temp.notices(3), 1, 'so is one who paid twice for one order');

set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.person(4), 'role', 'authenticated')::text, true);
select results_eq(
  format('select reason, amount_cents, currency from my_returned_payment(%L, %L)', pg_temp.ev(1), '2031-03-01 10:00+00'),
  $$ values ('full'::text, 2000, 'usd'::text) $$, 'the buyer reads why, and how much');
select is_empty(
  format('select 1 from my_returned_payment(%L, %L)', pg_temp.ev(1), '2031-03-08 10:00+00'), 'for that date only');
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.person(6), 'role', 'authenticated')::text, true);
select is_empty(
  format('select 1 from my_returned_payment(%L, %L)', pg_temp.ev(1), '2031-03-01 10:00+00'), 'and nobody else''s');
reset role;
select set_config('request.jwt.claims', '', true);

-- ── Erasing an account ──────────────────────────────────────────────────────

-- A claim no trigger trusts stands in for GoTrue's own session.
select set_config('request.jwt.claim.role', 'gotrue', true);
select throws_ok(
  format('update event_orders set host_user_id = null where id = %L', pg_temp.ord(1)), '42501', null,
  'nothing but that erasure takes a host off an order');
select lives_ok(format('delete from auth.users where id = %L', pg_temp.person(2)), 'a host with paid registrations can be erased');
select set_config('request.jwt.claim.role', '', true);
select is(
  (select count(*)::int from event_orders where event_id = pg_temp.ev(1) and host_user_id is null), 6,
  'every buyer keeps the order, without the host''s id');
select is(
  (select order_id from event_attendees where event_id = pg_temp.ev(1) and user_id = pg_temp.person(3)), pg_temp.ord(1),
  'and the seat');

select lives_ok(format('delete from auth.users where id = %L', pg_temp.person(3)), 'a buyer can be erased');
select is(
  (select count(*)::int from unmatched_payments where stripe_payment_intent_id = 'pi_mt_1'), 0,
  'and is not refunded by that, as leaving the event is not');
select lives_ok(format('delete from auth.users where id = %L', pg_temp.person(4)), 'one whose money is owed can be erased too');
select is(
  (select reason || ' ' || state from unmatched_payments where stripe_payment_intent_id = 'pi_mt_2'), 'record_deleted refund_due',
  'and still gets it back');

insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, currency,
                          status, stripe_payment_intent_id, paid_at) values
  (pg_temp.ord(20), pg_temp.ev(2), '2020-03-01 10:00+00', pg_temp.person(5), pg_temp.person(7), 2000, 'usd', 'paid', 'pi_mt_20', now()),
  (pg_temp.ord(21), pg_temp.ev(2), '2031-03-02 10:00+00', pg_temp.person(5), pg_temp.person(7), 2000, 'usd', 'paid', 'pi_mt_21', now()),
  (pg_temp.ord(22), pg_temp.ev(2), '2031-03-02 10:00+00', pg_temp.person(6), pg_temp.person(7), 2000, 'usd', 'refund_failed', 'pi_mt_22', now());
select lives_ok(format('delete from auth.users where id = %L', pg_temp.person(7)), 'a club owner with paid events can be erased');
select results_eq(
  $$ select stripe_payment_intent_id, state from unmatched_payments
      where stripe_payment_intent_id in ('pi_mt_20', 'pi_mt_21', 'pi_mt_22') order by 1 $$,
  $$ values ('pi_mt_21'::text, 'refund_due'::text), ('pi_mt_22', 'refund_failed') $$,
  'a date to come is refunded, a refund the bank returned stays listed, a class already held is neither');
select is(pg_temp.notices(5), 1, 'the buyer whose date went with the club is told');
select is(pg_temp.notices(6), 0, 'one still waiting on a returned refund is not told it is back');

select * from finish();
rollback;
