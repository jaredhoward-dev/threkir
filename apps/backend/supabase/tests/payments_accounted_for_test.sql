-- No payment is ever unknown to us (migration 20280629150000, decisions § 3422).
--
-- Pins the list of payments that need a person and each reason on it, that its
-- alert fails its own run, that settling an entry removes only that problem;
-- that the buyer is told once and can read why; and what an erasure leaves: a
-- host goes and the buyers keep order and seat, a club owner goes and every
-- buyer still owed money is on the list, a buyer goes and a seat they had is not
-- refunded. A refund already made leaves something for its failure to reopen, and
-- what a person settled is neither refunded nor listed again.

begin;

select plan(58);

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
update event_orders set seated_at = now() where id = pg_temp.ord(1);
update event_orders set seated_at = now() where id = pg_temp.ord(6);
select is(pg_temp.problem(pg_temp.ord(6)), null, 'a buyer who had the seat and left is not a problem');
select is(pg_temp.problem(pg_temp.ord(3)), null, 'nor is an order Stripe may still be retrying');
select is(pg_temp.problem(pg_temp.ord(4)), 'no_outcome', 'a checkout with no answer after 14 days');
select is(pg_temp.problem(pg_temp.ord(5)), 'refund_returned', 'a refund the bank sent back');

update event_orders set refund_owed_at = now() - interval '1 day', unseated_reason = 'full' where id = pg_temp.ord(2);
select is(pg_temp.problem(pg_temp.ord(2)), null, 'a refund owed since yesterday is the sweep''s');
update event_orders set refund_owed_at = now() - interval '4 days' where id = pg_temp.ord(2);
select is(pg_temp.problem(pg_temp.ord(2)), 'refund_stuck', 'after three days of sweeps it is a person''s');

insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency) values
  (pg_temp.ord(90), 'pi_mt_90', 'unknown_order', 'needs_person', pg_temp.ord(99), 2000, 'usd'),
  (pg_temp.ord(91), 'pi_mt_91', 'unknown_donation', 'refund_due', pg_temp.ord(98), 5000, 'usd');
select is(pg_temp.problem(pg_temp.ord(90)), 'origin_unknown', 'a payment nothing marks needs a person at once');
select is(pg_temp.problem(pg_temp.ord(91)), null, 'one of ours is being refunded');
select ok((select array_agg(stripe_payment_intent_id) from unmatched_refunds_due(100)) @> array['pi_mt_91']
          and not (select array_agg(stripe_payment_intent_id) from unmatched_refunds_due(100)) @> array['pi_mt_90'],
  'the sweep is given ours and never the unmarked one');
update unmatched_payments set state_changed_at = now() - interval '4 days' where id = pg_temp.ord(91);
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
update unmatched_payments set state = 'refund_failed', state_changed_at = now() + interval '1 minute' where id = pg_temp.ord(90);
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
insert into unmatched_payments (stripe_payment_intent_id, reason, state, record_id, amount_cents, currency)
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
  (select state || coalesce(refunded_at::text, '') from unmatched_payments where stripe_payment_intent_id = 'pi_mt_1'), 'refunded',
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
update event_orders set seated_at = now() where id = pg_temp.ord(20);
select lives_ok(format('delete from auth.users where id = %L', pg_temp.person(7)), 'a club owner with paid events can be erased');
select results_eq(
  $$ select stripe_payment_intent_id, state from unmatched_payments
      where stripe_payment_intent_id in ('pi_mt_20', 'pi_mt_21', 'pi_mt_22') order by 1 $$,
  $$ values ('pi_mt_20'::text, 'refunded'::text), ('pi_mt_21', 'refund_due'), ('pi_mt_22', 'refund_failed') $$,
  'a date to come is refunded, a refund the bank returned stays listed, a class already held is only remembered (§ 3440)');
select is(pg_temp.notices(5), 1, 'the buyer whose date went with the club is told');
select is(pg_temp.notices(6), 0, 'one still waiting on a returned refund is not told it is back');

-- ── What a deleted order leaves, and what was settled ───────────────────────

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'm' || n || '@moneytell.local', '', now(), now()
  from generate_series(30, 39) n;
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency,
                          status, stripe_payment_intent_id, paid_at, created_at, refunded_at, refund_owed_at)
select pg_temp.ord(v.n), pg_temp.ev(1), '2031-04-05 10:00+00', pg_temp.person(v.n), 2000, 'usd', v.status, 'pi_mt_' || v.n,
       now() - interval '200 days', now() - interval '200 days', now() - v.refunded::interval, now() - v.owed::interval
  from (values
    (30, 'refunded', '5 days', '6 days'),
    (31, 'refunded', '190 days', '191 days'),
    (32, 'refund_failed', '5 days', '6 days'),
    (33, 'paid', null, '4 days'),
    (34, 'paid', null, null),
    (35, 'paid', null, null),
    (36, 'paid', null, null)) as v(n, status, refunded, owed);
insert into payment_refunds (stripe_refund_id, event_order_id, amount_cents, status)
values ('re_mt_35', pg_temp.ord(35), 2000, 'failed');

-- The bank's second word on a refund, weeks after the first.
insert into payment_refunds (stripe_refund_id, event_order_id, amount_cents, status, failed_at)
values ('re_mt_32', pg_temp.ord(32), 2000, 'failed', now() - interval '3 days'),
       ('re_mt_30_old', pg_temp.ord(30), 2000, 'failed', now() - interval '7 days'),
       ('re_mt_30_new', pg_temp.ord(30), 2000, 'failed', now() - interval '4 days');
update payment_refunds set failed_at = now() + interval '1 day' where stripe_refund_id = 're_mt_32';
update payment_refunds set failed_at = null where stripe_refund_id = 're_mt_32';
select is(
  (select failed_at from payment_refunds where stripe_refund_id = 're_mt_32'), now() - interval '3 days',
  'a refund keeps the first time it failed');

select ok(pg_temp.ord(33) in (select id from event_orders_owed_refund(100)), 'a stuck refund is still tried');
select settle_payment_problem(pg_temp.ord(33), 'refund_stuck', 'bank transfer');
select settle_payment_problem(pg_temp.ord(32), 'refund_returned', 'bank transfer');
select settle_payment_problem(pg_temp.ord(36), 'paid_without_seat', 'seated by hand');
select ok(pg_temp.ord(33) not in (select id from event_orders_owed_refund(100)), 'until a person says it is paid');

delete from auth.users where id in (select pg_temp.person(n) from generate_series(30, 36) n);
select results_eq(
  $$ select stripe_payment_intent_id, state, id = record_id from unmatched_payments
      where stripe_payment_intent_id like 'pi_mt_3_' order by 1 $$,
  $$ values ('pi_mt_30'::text, 'refunded'::text, true), ('pi_mt_32', 'refund_failed', true),
            ('pi_mt_33', 'refund_due', true), ('pi_mt_34', 'refund_due', true), ('pi_mt_35', 'refund_failed', true),
            ('pi_mt_36', 'refunded', true) $$,
  'a refund made is remembered for 180 days, a payment never seated goes back, a refund known to have failed says so');
select is(pg_temp.problem(pg_temp.ord(32)), null, 'a returned refund settled before the erasure stays settled');
select results_eq(
  $$ select stripe_payment_intent_id, failed_refund_ids, state_changed_at from unmatched_payments
      where stripe_payment_intent_id in ('pi_mt_30', 'pi_mt_32') order by 1 $$,
  $$ values ('pi_mt_30'::text, '{re_mt_30_old}'::text[], now() - interval '5 days'),
            ('pi_mt_32', '{re_mt_32}', now() - interval '3 days') $$,
  'the record knows which refund failed, and when; a failure nobody has acted on is still to come');
update unmatched_payments set state_changed_at = now() - interval '4 days' where id = pg_temp.ord(33);
select is(pg_temp.problem(pg_temp.ord(33)), null, 'so does a stuck one');
select results_eq(
  $$ select stripe_payment_intent_id from unmatched_refunds_due(100) where stripe_payment_intent_id like 'pi_mt_3_' $$,
  $$ values ('pi_mt_34'::text) $$, 'and the sweep never pays it a second time');
select is(pg_temp.problem(pg_temp.ord(35)), 'refund_returned', 'the failed one is a person''s');

update unmatched_payments set state = 'refund_failed', state_changed_at = now() where id = pg_temp.ord(30);
select is(pg_temp.problem(pg_temp.ord(30)), 'refund_returned', 'a refund that bounces after the erasure is listed');
update unmatched_payments set state_changed_at = now() + interval '1 minute' where id = pg_temp.ord(32);
select is(pg_temp.problem(pg_temp.ord(32)), 'refund_returned', 'a second bounce is not covered by what was settled before it');

insert into unmatched_payments (stripe_payment_intent_id, reason, state, state_changed_at) values
  ('pi_mt_70', 'unknown_order', 'refunded', now() - interval '181 days'),
  ('pi_mt_71', 'unknown_order', 'refunded', now() - interval '179 days'),
  ('pi_mt_72', 'unknown_order', 'refund_failed', now() - interval '181 days');
select is(purge_finished_unmatched_payments(), 1, 'the purge takes a refund older than that');
insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, created_at, state_changed_at)
select pg_temp.ord(v.n), 'pi_mt_' || v.n, 'unknown_order', v.state, now() - interval '300 days', now() - v.changed::interval
  from (values
    (80, 'needs_person', '300 days'), (81, 'needs_person', '300 days'), (82, 'needs_person', '300 days'),
    (83, 'refund_failed', '200 days'), (84, 'refund_failed', '100 days'),
    (85, 'refund_due', '300 days'), (86, 'refund_due', '300 days')) as v(n, state, changed);
insert into payment_problem_settlements (problem_id, reason, note, settled_at)
select pg_temp.ord(v.n), v.reason, 'x', now() - v.settled::interval
  from (values
    (80, 'origin_unknown', '181 days'), (81, 'origin_unknown', '179 days'),
    (83, 'refund_stuck', '190 days'), (84, 'refund_returned', '190 days'),
    (85, 'refund_stuck', '190 days'), (86, 'paid_without_seat', '190 days')) as v(n, reason, settled);
select is(pg_temp.problem(pg_temp.ord(83)), null, 'settling a debt settles a failure from before then, whatever it was listed as');
select is(purge_finished_unmatched_payments(), 3, 'the purge takes what a person settled that long ago');
select results_eq(
  $$ select stripe_payment_intent_id from unmatched_payments where stripe_payment_intent_id like 'pi_mt_8_' order by 1 $$,
  $$ values ('pi_mt_81'::text), ('pi_mt_82'), ('pi_mt_84'), ('pi_mt_86') $$,
  'not one settled lately, never, before its last failure, or for something else');

select results_eq(
  $$ select stripe_payment_intent_id from unmatched_payments where stripe_payment_intent_id like 'pi_mt_7_' order by 1 $$,
  $$ values ('pi_mt_71'::text), ('pi_mt_72') $$, 'and nothing newer or still owed');

insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled, payouts_enabled, details_submitted)
values (pg_temp.person(37), 'acct_moneytell_37', true, true, true);
insert into runs (id, user_id, started_at, duration_s, distance_m, source)
values (pg_temp.ord(60), pg_temp.person(37), now(), 600, 2000, 'app');
insert into fundraisers (id, owner_user_id, run_id, charity_name, title, goal_cents)
values (pg_temp.ord(60), pg_temp.person(37), pg_temp.ord(60), 'C', 'T', 100000);
insert into donations (id, fundraiser_id, owner_user_id, amount_cents, status, stripe_payment_intent_id, paid_at, refunded_at, refunded_cents)
select pg_temp.ord(v.n), pg_temp.ord(60), pg_temp.person(37), 5000, v.status, 'pi_mt_' || v.n, now(),
       case when v.status <> 'paid' then now() end, case when v.status <> 'paid' then 5000 else 0 end
  from (values (61, 'refunded'), (62, 'refund_failed'), (63, 'paid')) as v(n, status);
delete from auth.users where id = pg_temp.person(37);
select results_eq(
  $$ select stripe_payment_intent_id, state from unmatched_payments where stripe_payment_intent_id like 'pi_mt_6_' order by 1 $$,
  $$ values ('pi_mt_61'::text, 'refunded'::text), ('pi_mt_62', 'refund_failed'), ('pi_mt_63', 'refunded') $$,
  'donations leave the same, one the charity keeps included');

-- The date was called off and the buyer told, then the event went.
insert into events (id, club_id, author_id, title, starts_at, timezone)
values (pg_temp.ev(3), 'ab47c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Three', '2031-05-03 10:00+00', 'UTC');
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status,
                          stripe_payment_intent_id, paid_at, seated_at, refund_owed_at) values
  (pg_temp.ord(38), pg_temp.ev(3), '2031-05-03 10:00+00', pg_temp.person(38), 2000, 'usd', 'paid', 'pi_mt_38', now(), now(), now()),
  (pg_temp.ord(39), pg_temp.ev(3), '2031-05-03 10:00+00', pg_temp.person(39), 2000, 'usd', 'paid', 'pi_mt_39', now(), now(), null);
delete from events where id = pg_temp.ev(3);
select is(
  (select count(*)::int from unmatched_payments where stripe_payment_intent_id in ('pi_mt_38', 'pi_mt_39') and state = 'refund_due'), 2,
  'both get the money back');
select is(pg_temp.notices(38), 0, 'one told before is not told again');
select is(pg_temp.notices(39), 1, 'one who was not is');

select is(
  (select convalidated::text || ' ' || confdeltype::text from pg_constraint where conname = 'event_orders_host_user_id_fkey'), 'true n',
  'the host''s foreign key is validated, and sets NULL');

select * from finish();
rollback;
