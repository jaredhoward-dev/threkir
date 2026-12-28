-- What the erasure of a paid order or donation leaves (migration 20280705100000,
-- decisions § 3440).
--
-- Pins that a payment that simply stands leaves a row with no user id, on no list
-- and no refund worklist; that a refund failing later is listed from it, a part as
-- that part; that the row goes 180 days after the last word on it and not before;
-- and that an order that took no money, or was refunded long ago, leaves nothing.

begin;

select plan(12);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab51a000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ord(n int) returns uuid language sql immutable as $$
  select ('ab51d000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.problem(n int) returns text language sql stable as $$
  select string_agg(reason || ' ' || amount_cents, ',' order by reason) from payment_problems() where problem_id = pg_temp.ord(n);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 's' || n || '@standing.local', '', now(), now()
  from generate_series(1, 7) n;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab51c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Standing', 'standing-club', true);
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq) values
  ('ab51e000-0000-0000-0000-000000000001', 'ab51c000-0000-0000-0000-000000000001', pg_temp.person(1), 'One', '2031-03-01 10:00+00', 'UTC', 'weekly');
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status,
                          stripe_payment_intent_id, stripe_checkout_session_id, paid_at, seated_at, refunded_at)
select pg_temp.ord(v.n), 'ab51e000-0000-0000-0000-000000000001', '2031-03-01 10:00+00', pg_temp.person(v.n), 2000, 'usd', v.status,
       case when v.status <> 'canceled' then 'pi_st_' || v.n end, 'cs_st_' || v.n, now() - interval '300 days', now() - interval '300 days',
       now() - v.refunded::interval
  from (values
    (2, 'paid', null),
    (3, 'paid', null),
    (4, 'partially_refunded', '200 days'),
    (5, 'refunded', '200 days'),
    (6, 'canceled', null),
    (7, 'paid', null)) as v(n, status, refunded);

select lives_ok(
  $$ delete from auth.users where id in (select pg_temp.person(n) from generate_series(2, 7) n) $$, 'the buyers can be erased');
select results_eq(
  $$ select stripe_payment_intent_id, reason, state, refunded_at, amount_cents, state_changed_at from unmatched_payments
      where stripe_payment_intent_id like 'pi_st_%' order by 1 $$,
  $$ select 'pi_st_' || n, 'record_deleted', 'refunded', null::timestamptz, 2000, now() from unnest(array[2, 3, 4, 7]) n $$,
  'each payment that stands leaves a row timed from the erasure; one refunded long ago and one never paid leave none');
select is(
  (select count(*)::int from information_schema.columns
    where table_schema = 'public' and table_name = 'unmatched_payments' and column_name like '%user%'), 0,
  'and the row has nowhere to name a person');
select is(
  (select count(*)::int from payment_problems() where stripe_payment_intent_id like 'pi_st_%'), 0, 'none of it is a problem');
select is(
  (select count(*)::int from unmatched_refunds_due(100) where stripe_payment_intent_id like 'pi_st_%'), 0,
  'and nothing refunds it');

-- As reopenUnmatchedRefund writes them.
update unmatched_payments
   set failed_refund_ids = '{re_st_2}', failed_refund_at = array[now()], failed_refund_cents = '{500}'
 where id = pg_temp.ord(2);
select is(pg_temp.problem(2), 'part_refund_returned 500', 'a part the bank sends back later is listed as that part');
update unmatched_payments
   set state = 'refund_failed', failed_refund_ids = '{re_st_3}', failed_refund_at = array[now()], failed_refund_cents = '{2000}'
 where id = pg_temp.ord(3);
select is(pg_temp.problem(3), 'refund_returned 2000', 'and all of it as all of it');

-- A refund Stripe settled as made in the second an earlier part failed.
update unmatched_payments set refunded_at = now() + interval '1 millisecond' where id = pg_temp.ord(2);
select is(pg_temp.problem(2), null, 'a full refund proven later than the failure takes the part off the list');
update unmatched_payments set refunded_at = now() where id = pg_temp.ord(2);
select is(pg_temp.problem(2), 'part_refund_returned 500', 'the same time proves nothing');

update unmatched_payments set state_changed_at = now() - interval '181 days' where id in (pg_temp.ord(2), pg_temp.ord(4));
update unmatched_payments set instance_start = now() - interval '190 days' where id = pg_temp.ord(4);
update unmatched_payments set state_changed_at = now() - interval '179 days' where id = pg_temp.ord(7);
select is(purge_finished_unmatched_payments(), 1, 'a payment nobody has refunded for 180 days is forgotten once its date is over');
select is(
  (select count(*)::int from unmatched_payments where id = pg_temp.ord(4)), 0, 'that one');
select is(
  (select count(*)::int from unmatched_payments where id in (pg_temp.ord(2), pg_temp.ord(7))), 2,
  'one with a part still owed, or not yet that old, is kept');

select * from finish();
rollback;
