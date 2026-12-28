-- An operator's note goes with the last record of its payment (migration
-- 20280712100000, decisions § 3479).
--
-- Pins that a settlement outlives the order or donation while unmatched_payments
-- still holds the payment, and goes on keeping a second refund off it; that it goes
-- with that row when the purge takes it; that it goes at once when an erasure leaves
-- no row; and that no other settlement goes with it. And that the purge keeps a
-- payment not returned yet until the day after its date is over, however long that
-- is, whether it stands or a person settled its dropped date (decisions § 3503).

begin;

select plan(17);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab5ea000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.pay(n int) returns uuid language sql immutable as $$
  select ('ab5ed000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.notes() returns text language sql stable as $$
  select coalesce(string_agg(ltrim(right(problem_id::text, 12), '0') || ' ' || note, ',' order by problem_id), '')
    from payment_problem_settlements where problem_id::text like 'ab5ed000-%';
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'n' || n || '@settle.local', '', now(), now()
  from generate_series(1, 5) n;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab5ec000-0000-0000-0000-000000000001', pg_temp.person(1), 'Settled', 'settled-club', true);
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq) values
  ('ab5ee000-0000-0000-0000-000000000001', 'ab5ec000-0000-0000-0000-000000000001', pg_temp.person(1), 'One', '2031-03-01 10:00+00', 'UTC', 'weekly');
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status, created_at,
                          stripe_payment_intent_id, stripe_checkout_session_id, paid_at, seated_at, refund_owed_at)
select pg_temp.pay(v.n), 'ab5ee000-0000-0000-0000-000000000001', '2031-03-01 10:00+00', pg_temp.person(v.n), 2000, 'usd', v.status,
       now() - interval '20 days', v.pi, 'cs_se_' || v.n, v.paid, v.paid, v.owed
  from (values
    (2, 'paid', 'pi_se_2', now() - interval '19 days', now() - interval '4 days'),
    (3, 'pending', null, null, null),
    (4, 'paid', 'pi_se_4', now() - interval '19 days', now() - interval '4 days')) as v(n, status, pi, paid, owed);

insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled, payouts_enabled, details_submitted)
values (pg_temp.person(5), 'acct_settle_5', true, true, true);
insert into runs (id, user_id, started_at, duration_s, distance_m, source)
values (pg_temp.pay(50), pg_temp.person(5), now(), 600, 2000, 'app');
insert into fundraisers (id, owner_user_id, run_id, charity_name, title, goal_cents)
values (pg_temp.pay(50), pg_temp.person(5), pg_temp.pay(50), 'C', 'T', 100000);
insert into donations (id, fundraiser_id, owner_user_id, amount_cents, status, stripe_payment_intent_id, paid_at, refunded_at, refunded_cents)
values (pg_temp.pay(51), pg_temp.pay(50), pg_temp.person(5), 5000, 'refund_failed', 'pi_se_51', now(), now(), 5000);

select settle_payment_problem(pg_temp.pay(2), 'refund_stuck', 'paid in cash');
select settle_payment_problem(pg_temp.pay(3), 'no_outcome', 'never paid');
select settle_payment_problem(pg_temp.pay(4), 'refund_stuck', 'by bank');
select settle_payment_problem(pg_temp.pay(51), 'refund_returned', 'cheque');
select is(pg_temp.notes(), '2 paid in cash,3 never paid,4 by bank,51 cheque', 'four problems are settled');

delete from auth.users where id = pg_temp.person(3);
select is(pg_temp.notes(), '2 paid in cash,4 by bank,51 cheque', 'an order that leaves no record takes its note with it');

delete from auth.users where id in (pg_temp.person(2), pg_temp.person(5));
select results_eq(
  $$ select id, state from unmatched_payments where stripe_payment_intent_id like 'pi_se_%' order by id $$,
  $$ values (pg_temp.pay(2), 'refund_due'::text), (pg_temp.pay(51), 'refund_failed') $$,
  'an order and a donation with money owed leave a record');
select is(pg_temp.notes(), '2 paid in cash,4 by bank,51 cheque', 'and what was settled stays with it');
select is(
  (select count(*)::int from unmatched_refunds_due(100) where stripe_payment_intent_id = 'pi_se_2'), 0,
  'so the payment returned by hand is not refunded again');
select is(
  (select count(*)::int from payment_problems() where stripe_payment_intent_id in ('pi_se_2', 'pi_se_51')), 0,
  'nor listed again');

update payment_problem_settlements set settled_at = now() - interval '181 days'
 where problem_id in (pg_temp.pay(2), pg_temp.pay(4));
select is(purge_finished_unmatched_payments(), 1, 'the purge takes the one settled long enough ago');
select is(pg_temp.notes(), '4 by bank,51 cheque', 'and its note goes with it');
select is(
  (select count(*)::int from event_orders where id = pg_temp.pay(4)), 1, 'an order that is still there keeps a note as old');

delete from unmatched_payments where id = pg_temp.pay(51);
select is(pg_temp.notes(), '4 by bank', 'a donation''s note goes with its record too');

-- ── How long a payment that stands is kept ──────────────────────────────────

insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, created_at, state_changed_at, refunded_at, part_refunded_at, event_id, instance_start)
select pg_temp.pay(v.n), 'pi_keep_' || v.n, 'record_deleted', v.state, pg_temp.pay(v.n), 2000, 'usd',
       now() - case when v.n = 71 then '10 days' else v.changed end::interval, now() - v.changed::interval, v.refunded,
       case when v.n = 72 then now() - interval '10 days' end,
       case when v.at is not null then 'ab5ee000-0000-0000-0000-000000000001'::uuid end, v.at
  from (values
    (60, 'refunded', '400 days', null::timestamptz, now() + interval '100 days'),
    (61, 'refunded', '400 days', null, (date_trunc('day', now() at time zone 'UTC') - interval '1 day') at time zone 'UTC'),
    (62, 'refunded', '181 days', null, (date_trunc('day', now() at time zone 'UTC') - interval '1 day 1 minute') at time zone 'UTC'),
    (63, 'refunded', '179 days', null, now() - interval '100 days'),
    (64, 'refunded', '181 days', null, null),
    (65, 'refunded', '181 days', now() - interval '181 days', null),
    (66, 'refunded', '179 days', now() - interval '179 days', null),
    (67, 'refunded', '400 days', null, now() + interval '100 days'),
    (68, 'needs_person', '400 days', null, now() + interval '100 days'),
    (69, 'needs_person', '200 days', null, now() - interval '100 days'),
    (70, 'needs_person', '400 days', null, now() - interval '100 days'),
    (71, 'needs_person', '400 days', null, now() - interval '100 days'),
    (72, 'needs_person', '400 days', null, now() - interval '100 days'),
    (73, 'refund_due', '400 days', null, null)) as v(n, state, changed, refunded, at);
insert into payment_problem_settlements (problem_id, reason, note, settled_at) values
  (pg_temp.pay(62), 'paid_without_seat', 'gone', now() - interval '400 days'),
  (pg_temp.pay(67), 'paid_without_seat', 'kept', now() - interval '400 days'),
  (pg_temp.pay(68), 'date_dropped', 'agreed', now() - interval '181 days'),
  (pg_temp.pay(69), 'date_dropped', 'before', now() - interval '300 days'),
  (pg_temp.pay(70), 'date_dropped', 'over', now() - interval '181 days'),
  (pg_temp.pay(71), 'date_dropped', 'erased', now() - interval '181 days'),
  (pg_temp.pay(72), 'date_dropped', 'part', now() - interval '181 days'),
  (pg_temp.pay(73), 'refund_returned', 'by hand', now() - interval '181 days');
select is(purge_finished_unmatched_payments(), 5, 'the purge takes five');
select results_eq(
  $$ select stripe_payment_intent_id from unmatched_payments where stripe_payment_intent_id like 'pi_keep_%' order by 1 $$,
  $$ values ('pi_keep_60'::text), ('pi_keep_61'), ('pi_keep_63'), ('pi_keep_66'), ('pi_keep_67'), ('pi_keep_68'),
            ('pi_keep_69'), ('pi_keep_71'), ('pi_keep_72') $$,
  'a date ahead or only yesterday outlasts 180 days, a settled dropped date too; a date that is over, no date and a refund go at 180 days and not before, one owed but paid back by hand too, and a settled dropped date not before its last drop is settled, 180 days from the erasure or from a partial refund');
select is(pg_temp.notes(), '4 by bank,67 kept,68 agreed,69 before,71 erased,72 part', 'each note goes or stays with its record');
insert into event_exceptions (event_id, instance_start, cancelled_by)
select distinct event_id, instance_start, pg_temp.person(1) from unmatched_payments where id in (pg_temp.pay(60), pg_temp.pay(67));
select results_eq(
  $$ select stripe_payment_intent_id from unmatched_refunds_due(100) where stripe_payment_intent_id like 'pi_keep_%' order by 1 $$,
  $$ values ('pi_keep_60'::text), ('pi_keep_67'), ('pi_keep_68') $$,
  'calling the date off that late still refunds it, one settled as a missing seat or a dropped date too');
update unmatched_payments set state = 'refunded', state_changed_at = now() - interval '181 days'
 where id in (pg_temp.pay(60), pg_temp.pay(67), pg_temp.pay(68));
select is(purge_finished_unmatched_payments(), 3, 'and once the money is back only the 180 days count, whatever the date');

select is(
  (select string_agg(tgrelid::regclass::text, ',' order by tgrelid::regclass::text) from pg_trigger
    where tgfoid = 'private.forget_payment_settlements()'::regprocedure),
  'donations,event_orders,unmatched_payments', 'every table a settlement can name is covered');
select is(
  (select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) r
    where has_function_privilege(r, 'private.forget_payment_settlements()', 'execute')), 0,
  'no role calls the function directly');

select * from finish();
rollback;
