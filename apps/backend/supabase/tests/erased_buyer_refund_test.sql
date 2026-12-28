-- A date called off after a buyer erased their account (migration 20280710100000,
-- decisions § 3477).
--
-- Pins that the payment an erasure leaves names its date and no person; that
-- calling the date off, or deleting the event before it, owes it back once; that
-- one refunded or paid back by hand is left alone and names no date; that an edit
-- moves or lists it as it does an order; and that a missing seat a person settled
-- is refunded when its date is called off. And that a dropped date a person settled
-- stays settled through the erasure and later edits, and a partial refund made
-- meanwhile is still counted from once the date is back (decisions § 3503).

begin;

select plan(40);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab77a000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab77e000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ord(n int) returns uuid language sql immutable as $$
  select ('ab77d000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.kept(n int) returns text language sql stable as $$
  select state || case when event_id is null then '' else ' ' || to_char(instance_start at time zone 'UTC', 'YYYY-MM-DD') end
    from unmatched_payments where id = pg_temp.ord(n);
$$;
create function pg_temp.due(n int) returns boolean language sql volatile as $$
  select exists (select 1 from unmatched_refunds_due(100) d where d.record_id = pg_temp.ord(n));
$$;
create function pg_temp.order_due(n int) returns boolean language sql volatile as $$
  select exists (select 1 from event_orders_owed_refund(100) d where d.id = pg_temp.ord(n));
$$;
create function pg_temp.listed(n int) returns text language sql stable as $$
  select string_agg(reason, ',' order by reason) from payment_problems() where problem_id = pg_temp.ord(n);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'eb' || n || '@erased-buyer.local', '', now(), now()
  from generate_series(1, 25) n;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab77c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Erased buyer', 'erased-buyer-club', true);
-- 1: Saturdays from 2031. 2: one date. 3: Sundays since 2020. 4: one date, moved.
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq) values
  (pg_temp.ev(1), 'ab77c000-0000-0000-0000-000000000001', pg_temp.person(1), 'One', '2031-03-01 10:00+00', 'UTC', 'weekly'),
  (pg_temp.ev(2), 'ab77c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Two', '2031-06-07 10:00+00', 'UTC', null),
  (pg_temp.ev(3), 'ab77c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Three', '2020-03-01 10:00+00', 'UTC', 'weekly'),
  (pg_temp.ev(4), 'ab77c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Four', '2031-07-05 10:00+00', 'UTC', null),
  (pg_temp.ev(5), 'ab77c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Five', '2031-03-01 10:00+00', 'UTC', 'weekly');
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status,
                          stripe_payment_intent_id, stripe_checkout_session_id, paid_at, seated_at, refunded_at)
select pg_temp.ord(v.n), pg_temp.ev(v.e), v.at::timestamptz, pg_temp.person(v.n), 2000, 'usd', v.status,
       'pi_eb_' || v.n, 'cs_eb_' || v.n, now() - interval '5 days',
       case when v.n not in (20, 21, 22, 23) then now() - interval '5 days' end,
       case when v.status = 'refunded' then now() end
  from (values
    (2, 1, '2031-03-15 10:00+00', 'paid'),
    (3, 1, '2031-03-15 10:00+00', 'partially_refunded'),
    (4, 1, '2031-03-15 10:00+00', 'refunded'),
    (5, 1, '2031-03-22 10:00+00', 'paid'),
    (6, 1, '2031-03-15 10:00+00', 'paid'),
    (7, 1, '2031-03-29 10:00+00', 'paid'),
    (8, 1, '2031-03-29 10:00+00', 'paid'),
    (9, 2, '2031-06-07 10:00+00', 'paid'),
    (10, 3, '2020-03-08 10:00+00', 'paid'),
    (11, 4, '2031-07-05 10:00+00', 'paid'),
    (20, 1, '2031-04-05 10:00+00', 'paid'),
    (21, 1, '2031-04-05 10:00+00', 'paid'),
    (22, 1, '2031-04-05 10:00+00', 'paid'),
    (23, 1, '2031-04-05 10:00+00', 'paid'),
    (24, 5, '2031-03-15 10:00+00', 'paid'),
    (25, 5, '2031-03-15 10:00+00', 'paid')) as v(n, e, at, status);

-- ── What the erasure leaves ─────────────────────────────────────────────────

delete from auth.users where id in (select pg_temp.person(n) from generate_series(2, 11) n);
select is(pg_temp.kept(2), 'refunded 2031-03-15', 'a payment that stands says which date it was for');
select is(pg_temp.kept(4), 'refunded', 'one already refunded does not');
select is(
  (select array_agg(column_name::text order by column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'unmatched_payments' and data_type = 'uuid'),
  array['event_id', 'id', 'paid_event_id', 'record_id'], 'and nothing names a person');
select is(pg_temp.due(2) or pg_temp.due(3) or pg_temp.due(9) or pg_temp.due(10), false,
  'nothing is refunded while the date is on');

-- ── Calling a date off ──────────────────────────────────────────────────────

-- Before the cancel, a refund made from the Stripe dashboard is heard of.
update unmatched_payments set refunded_at = now(), state_changed_at = now() where id = pg_temp.ord(6);
select is(pg_temp.kept(6), 'refunded', 'a payment refunded in the meantime names no date any more');
-- As an organiser's own session writes it when no order is left on the date.
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.person(1), 'role', 'authenticated')::text, true);
set local role authenticated;
insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(1), '2031-03-15 10:00+00', pg_temp.person(1));
reset role;
select set_config('request.jwt.claims', '', true);
select is(pg_temp.kept(2), 'refund_due 2031-03-15', 'the date called off, the payment is owed back');
select is(pg_temp.due(2) and pg_temp.due(3), true, 'and the sweep has it, one refunded in part too');
select is(pg_temp.due(4) or pg_temp.due(6), false, 'not one already refunded');
select is(pg_temp.kept(5), 'refunded 2031-03-22', 'another date is left alone');
update unmatched_payments set created_at = now() - interval '30 days' where id = pg_temp.ord(2);
select is(pg_temp.listed(2), null, 'a refund owed since now is not stuck, however old the row is');
update unmatched_payments set state = 'refunded', state_changed_at = now() where id = pg_temp.ord(2);
select is(pg_temp.kept(2), 'refunded', 'once it is sent the date is forgotten');
select is(pg_temp.due(2), false, 'and the date still off does not owe it again');

-- An erasure the cancel could not see: the row is written after the exception.
insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, event_id, instance_start)
values (pg_temp.ord(12), 'pi_eb_12', 'record_deleted', 'refunded', pg_temp.ord(12), 2000, 'usd', pg_temp.ev(1), '2031-03-15 10:00+00');
select is(pg_temp.due(12), true, 'the sweep finds what a cancel under way missed');

-- ── A date an edit drops ────────────────────────────────────────────────────

update events set recurrence_until = '2031-03-25 00:00+00' where id = pg_temp.ev(1);
select is(pg_temp.kept(7), 'needs_person 2031-03-29', 'a dropped date is put to a person');
select is(pg_temp.listed(7), 'date_dropped', 'by that name');
select is(pg_temp.due(7), false, 'and nothing refunds it by itself');
update events set recurrence_until = null where id = pg_temp.ev(1);
select is(pg_temp.kept(7), 'refunded 2031-03-29', 'back on, it stands again');
update events set recurrence_until = '2031-03-25 00:00+00' where id = pg_temp.ev(1);
select settle_payment_problem(pg_temp.ord(7), 'date_dropped', 'took another date');
select settle_payment_problem(pg_temp.ord(8), 'refund_returned', 'bank transfer');
insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(1), '2031-03-29 10:00+00', pg_temp.person(1));
select is(pg_temp.due(7), true, 'called off after that, one who took another date is refunded');
select is(pg_temp.due(8), false, 'and one paid back by hand is not paid twice');
update events set recurrence_until = null where id = pg_temp.ev(1);

-- ── A dropped date settled before the erasure ───────────────────────────────

update events set recurrence_until = '2031-03-10 00:00+00' where id = pg_temp.ev(5);
select settle_payment_problem(pg_temp.ord(24), 'date_dropped', 'took another date');
-- Three days ago, so an edit now that marked it again would be a new problem.
update event_orders set date_dropped_at = now() - interval '4 days' where id in (pg_temp.ord(24), pg_temp.ord(25));
update payment_problem_settlements set settled_at = now() - interval '3 days' where problem_id = pg_temp.ord(24);
delete from auth.users where id in (pg_temp.person(24), pg_temp.person(25));
select is(pg_temp.kept(24), 'needs_person 2031-03-15', 'one settled before the erasure is kept as a dropped date');
select is(
  (select state_changed_at from unmatched_payments where id = pg_temp.ord(24)), now() - interval '4 days', 'since it was dropped');
update events set recurrence_until = '2031-03-09 00:00+00' where id = pg_temp.ev(5);
select is(pg_temp.listed(24), null, 'and the next edit does not list it again');
select is(pg_temp.listed(25), 'date_dropped', 'as it does one nobody settled');
select is(pg_temp.due(24), false, 'nor refund it');

update unmatched_payments set created_at = now() - interval '100 days' where id in (pg_temp.ord(24), pg_temp.ord(25));
update unmatched_payments set part_refunded_at = now() - interval '2 days' where id = pg_temp.ord(25);
update events set recurrence_until = null where id = pg_temp.ev(5);
select results_eq(
  format('select state, state_changed_at from unmatched_payments where id in (%L, %L) order by id', pg_temp.ord(24), pg_temp.ord(25)),
  $$ values ('refunded'::text, now() - interval '100 days'), ('refunded', now() - interval '2 days') $$,
  'back on, each counts from its erasure, or from a part refunded since');
update events set recurrence_until = '2031-03-10 00:00+00' where id = pg_temp.ev(5);
select is(pg_temp.listed(24), 'date_dropped', 'dropped again after that, it is a new problem');

-- ── An event moved, and one deleted ─────────────────────────────────────────

update events set starts_at = '2031-07-06 10:00+00' where id = pg_temp.ev(4);
select is(pg_temp.kept(11), 'refunded 2031-07-06', 'a moved date takes the payment along');
delete from events where id in (pg_temp.ev(2), pg_temp.ev(3));
select is(pg_temp.kept(9), 'refund_due', 'an event deleted before its date owes it back');
select is(pg_temp.kept(10), 'refunded', 'one for a class already held stands');
select is(
  (select count(*)::int from unmatched_payments where paid_event_id in (pg_temp.ev(2), pg_temp.ev(3))), 0, 'and neither names the event any more');

-- ── A missing seat a person settled ─────────────────────────────────────────

select is(pg_temp.listed(20), 'paid_without_seat', 'a payment with no seat is a person''s');
select settle_payment_problem(pg_temp.ord(20), 'paid_without_seat', 'seated by hand');
select settle_payment_problem(pg_temp.ord(21), 'refund_returned', 'bank transfer');
select settle_payment_problem(pg_temp.ord(22), 'paid_without_seat', 'seated by hand');
select settle_payment_problem(pg_temp.ord(22), 'refund_returned', 'then cash');
select settle_payment_problem(pg_temp.ord(23), 'paid_without_seat', 'seated by hand');
select results_eq(
  format('select reason from payment_problem_settlements where problem_id = %L order by reason', pg_temp.ord(21)),
  $$ values ('paid_without_seat'::text), ('refund_returned') $$, 'money back is recorded as both');
select is(pg_temp.listed(20) is null and pg_temp.listed(21) is null, true, 'settled either way it is off the list');
update event_orders set refund_owed_at = now(), unseated_reason = 'full' where id = pg_temp.ord(23);
select is(pg_temp.order_due(20) or pg_temp.order_due(23), false,
  'while the date is on nothing refunds it, even when a later delivery finds it full');
insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(1), '2031-04-05 10:00+00', pg_temp.person(1));
select is(pg_temp.order_due(20) and pg_temp.order_due(23), true, 'the date called off, it is refunded');
select is(pg_temp.order_due(21) or pg_temp.order_due(22), false, 'and an order settled as paid back by hand is not paid twice');
delete from auth.users where id in (pg_temp.person(20), pg_temp.person(22));
select is(pg_temp.due(20), true, 'nor does an erasure lose it');
select is(pg_temp.due(22), false, 'or pay the other');

-- ── Who can reach it ────────────────────────────────────────────────────────

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.unmatched_payments', 'select')
       or has_any_column_privilege(r, 'public.unmatched_payments', 'select')), 0,
  'no organiser can read which date an erased buyer paid for');
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated', 'service_role']) r,
          unnest(array['owe_retained_payments(uuid)', 'owe_retained_payments_of_date()',
                       'owe_retained_payments_of_deleted_event()', 'forget_returned_payment_date()']) f
    where has_function_privilege(r, 'private.' || f, 'execute')), 0, 'and no API role can mark one');

select * from finish();
rollback;
