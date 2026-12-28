-- Refund now without calling the date off (migration 20280708110000, decisions
-- § 3467).
--
-- Pins which dates event_date_refund_state lets be refunded; that a payment
-- settled as `date_dropped` is refunded once its date is called off, and one
-- whose money went back another way is not; and who can ask.

begin;

select plan(24);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab67a000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab67e000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ord(n int) returns uuid language sql immutable as $$
  select ('ab67d000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.due(n int) returns boolean language sql volatile as $$
  select exists (select 1 from event_orders_owed_refund(100) d where d.id = pg_temp.ord(n));
$$;
create function pg_temp.listed(n int) returns text language sql stable as $$
  select string_agg(reason, ',' order by reason) from payment_problems() where problem_id = pg_temp.ord(n);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'rd' || n || '@refund-date.local', '', now(), now()
  from generate_series(1, 6) n;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab67c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Refund date', 'refund-date-club', true);
-- Saturdays from 2031, and Sundays since 2020.
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq) values
  (pg_temp.ev(1), 'ab67c000-0000-0000-0000-000000000001', pg_temp.person(1), 'One', '2031-03-01 10:00+00', 'UTC', 'weekly'),
  (pg_temp.ev(2), 'ab67c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Two', '2020-03-01 10:00+00', 'UTC', 'weekly');
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status,
                          stripe_payment_intent_id, stripe_checkout_session_id, paid_at, seated_at)
select pg_temp.ord(v.n), pg_temp.ev(v.e), v.at::timestamptz, pg_temp.person(v.who), 2000, 'usd', 'paid',
       'pi_rd_' || v.n, 'cs_rd_' || v.n, now(), now()
  from (values
    (1, 1, 2, '2031-03-15 10:00+00'),
    (2, 1, 3, '2031-03-15 10:00+00'),
    (3, 1, 4, '2031-03-15 10:00+00'),
    (4, 1, 5, '2031-03-15 10:00+00'),
    (5, 2, 2, '2020-03-08 10:00+00')) as v(n, e, who, at);

-- ── Which dates may be refunded ─────────────────────────────────────────────

select is(event_date_refund_state(pg_temp.ev(1), '2031-03-15 10:00+00'), 'on', 'a date of the series is on');
insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(1), '2031-03-15 10:00+00', pg_temp.person(1));
select is(event_date_refund_state(pg_temp.ev(1), '2031-03-15 10:00+00'), 'called_off', 'one called off may be refunded');
delete from event_exceptions where event_id = pg_temp.ev(1);
select is(event_date_refund_state(pg_temp.ev(1), '2031-03-15 10:00+00'), 'on', 'one put back may not');

update events set recurrence_until = '2031-03-10 00:00+00' where id = pg_temp.ev(1);
select is(event_date_refund_state(pg_temp.ev(1), '2031-03-15 10:00+00'), 'dropped', 'one an edit took off the event may be');
select is(event_date_refund_state(pg_temp.ev(1), '2031-03-08 10:00+00'), 'on', 'and not one the edit left');
update events set recurrence_until = null where id = pg_temp.ev(1);
select is(event_date_refund_state(pg_temp.ev(1), '2031-03-15 10:00+00'), 'on', 'nor one the next edit brought back');

update events set recurrence_until = '2020-03-05 00:00+00' where id = pg_temp.ev(2);
select is(event_date_refund_state(pg_temp.ev(2), '2020-03-08 10:00+00'), 'on',
  'a class already held is not refundable because the series was edited since');

-- ── A dropped date called off later ─────────────────────────────────────────

update events set recurrence_until = '2031-03-10 00:00+00' where id = pg_temp.ev(1);
select settle_payment_problem(pg_temp.ord(1), 'date_dropped', 'moved to the next class');
select settle_payment_problem(pg_temp.ord(2), 'refund_returned', 'bank transfer');
select is(pg_temp.listed(1), null, 'a buyer who took another date is off the list');
select is(pg_temp.listed(2), null, 'and so is one who has the money back');
select is(pg_temp.listed(3), 'date_dropped', 'one nobody settled is on it');
select results_eq(
  format('select reason from payment_problem_settlements where problem_id = %L order by reason', pg_temp.ord(2)),
  $$ values ('date_dropped'::text), ('refund_returned') $$, 'money back is recorded as both');
select throws_ok(
  format('select settle_payment_problem(%L, ''refund_stuck'', ''no'')', pg_temp.ord(3)), 'P0002', null,
  'no other reason stands in for the one listed');
select throws_ok(
  format('select settle_payment_problem(%L, ''refund_returned'', ''again'')', pg_temp.ord(2)), 'P0002', null,
  'nor for a payment no longer listed');
select is(pg_temp.due(1) or pg_temp.due(2) or pg_temp.due(3), false, 'nothing refunds a dropped date by itself');

insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(1), '2031-03-15 10:00+00', pg_temp.person(1));
select is(pg_temp.due(1), true, 'called off, the buyer who had settled for another date is refunded');
select is(pg_temp.due(3), true, 'like every other buyer');
select is(pg_temp.due(2), false, 'and the one who has the money back is not paid twice');
select lives_ok(
  format('select settle_payment_problem(%L, ''refund_returned'', ''cash at the door'')', pg_temp.ord(1)),
  'one settled for another date can still be recorded as paid back');
select is(pg_temp.due(1), false, 'and is then not paid twice either');
update event_exceptions set cancelled_at = now() - interval '4 days' where event_id = pg_temp.ev(1);
select is(pg_temp.listed(3), 'refund_stuck', 'days later an operator is asked to look at the one still owed');
select is(pg_temp.listed(2), null, 'and not at the one paid back by hand');
select is(
  (select refunded from notifications where user_id = pg_temp.person(2) and kind = 'event_cancel' and event_id = pg_temp.ev(1)
    and event_instance_start = '2031-03-15 10:00+00' order by created_at desc limit 1),
  true, 'which is what the first buyer is told');

-- ── Who can ask ─────────────────────────────────────────────────────────────

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_function_privilege(r, 'public.event_date_refund_state(uuid,timestamptz)', 'execute')
       or has_function_privilege(r, 'private.refund_settled_by_hand(uuid)', 'execute')
       or has_function_privilege(r, 'public.settle_payment_problem(uuid,text,text)', 'execute')
       or has_function_privilege(r, 'public.event_orders_owed_refund(integer)', 'execute')
       or has_function_privilege(r, 'public.unmatched_refunds_due(integer)', 'execute')),
  0, 'no client role');
select is(
  has_function_privilege('service_role', 'public.event_date_refund_state(uuid,timestamptz)', 'execute')
  and has_function_privilege('service_role', 'private.refund_settled_by_hand(uuid)', 'execute'),
  true, 'the function and the sweep can');

select * from finish();
rollback;
