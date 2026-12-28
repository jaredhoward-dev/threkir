-- What the organiser's Refunds list is told beside the orders (migration
-- 20280720100000, decisions § 3503).
--
-- Pins which orders count as settled by a person, that an erased buyer's payment
-- on a dropped date is counted and not named, that only an organiser of the club is
-- told, and which payments Refund now leaves alone on a dropped date. And that a
-- refund owed to an erased buyer, or sent back by the bank, is counted until the
-- money is back (migration 20280725800000, decisions § 3529). And that a second
-- payment and a part of a refund sent back are counted, each once, and named by
-- nothing a refund goes by (migration 20280726300000, decisions § 3537).

begin;

select plan(38);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab03a000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab03e000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ord(n int) returns uuid language sql immutable as $$
  select ('ab03d000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.short(ids uuid[]) returns text language sql immutable as $$
  select coalesce(string_agg(ltrim(right(i::text, 12), '0'), ',' order by i), '') from unnest(ids) i;
$$;
-- What the list is told about one event, read as `who`.
create function pg_temp.told(who int, e int) returns text language plpgsql as $$
declare
  v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.person(who), 'role', 'authenticated')::text, true);
  select string_agg(to_char(m.instance_start at time zone 'UTC', 'MM-DD') || ' [' || pg_temp.short(m.settled_order_ids) || '] ' || m.erased_dropped
                    || case when m.erased_owed + m.other_returned > 0 then format(' owed %s returned %s', m.erased_owed, m.other_returned) else '' end
                    || case when m.second_owed > 0 then format(' second %s', m.second_owed) else '' end,
                    '; ' order by m.instance_start)
    into v from public.event_refund_marks(pg_temp.ev(e)) m;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
create function pg_temp.left_alone(at timestamptz) returns text language sql stable as $$
  select pg_temp.short(array(select k from event_date_kept_payments(pg_temp.ev(1), at) k));
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'rm' || n || '@refund-marks.local', '', now(), now()
  from generate_series(1, 12) n;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab03c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Refund marks', 'refund-marks-club', true);
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq) values
  (pg_temp.ev(1), 'ab03c000-0000-0000-0000-000000000001', pg_temp.person(1), 'One', '2031-03-01 10:00+00', 'UTC', 'weekly'),
  (pg_temp.ev(2), 'ab03c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Two', '2020-03-01 10:00+00', 'UTC', 'weekly');
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status,
                          stripe_payment_intent_id, stripe_checkout_session_id, paid_at, seated_at, refunded_at)
select pg_temp.ord(v.n), pg_temp.ev(1), v.at::timestamptz, pg_temp.person(v.n), 2000, 'usd', v.status,
       'pi_rm_' || v.n, 'cs_rm_' || v.n, now(), now(), case when v.status = 'refund_failed' then now() end
  from (values
    (2, '2031-03-15 10:00+00', 'paid'),
    (3, '2031-03-15 10:00+00', 'paid'),
    (4, '2031-03-15 10:00+00', 'paid'),
    (5, '2031-03-15 10:00+00', 'paid'),
    (6, '2031-03-15 10:00+00', 'paid'),
    (7, '2031-03-08 10:00+00', 'refund_failed'),
    (8, '2031-03-08 10:00+00', 'refund_failed')) as v(n, at, status);

select is(pg_temp.told(1, 1), null, 'nothing settled, nothing to tell');

-- ── A dropped date ──────────────────────────────────────────────────────────

update events set recurrence_until = '2031-03-10 00:00+00' where id = pg_temp.ev(1);
select settle_payment_problem(pg_temp.ord(2), 'date_dropped', 'took another date');
select settle_payment_problem(pg_temp.ord(3), 'refund_returned', 'bank transfer');
select settle_payment_problem(pg_temp.ord(5), 'date_dropped', 'took another date');
select settle_payment_problem(pg_temp.ord(7), 'refund_returned', 'cheque');
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [2,3,5] 0', 'an order kept, one paid back and a returned refund are settled');
delete from auth.users where id in (pg_temp.person(5), pg_temp.person(6));
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [2,3] 1', 'an erased buyer is a number, and not once a person has settled them');
select is(pg_temp.told(12, 1), null, 'nobody but an organiser is told');
select is(pg_temp.left_alone('2031-03-15 10:00+00'), '2,5',
  'Refund now leaves the ones who kept their payment, and counts the one paid back by itself');
select is(pg_temp.left_alone('2031-03-08 10:00+00'), '', 'and nobody on another date');

update payment_problem_settlements set settled_at = now() - interval '1 day' where problem_id in (pg_temp.ord(2), pg_temp.ord(5), pg_temp.ord(7));
select is(pg_temp.told(1, 1), '03-15 [3] 2', 'a settlement from before the last drop or the last failure settles nothing');
select is(pg_temp.left_alone('2031-03-15 10:00+00'), '', 'here either');
update payment_problem_settlements set settled_at = now() where problem_id in (pg_temp.ord(2), pg_temp.ord(5), pg_temp.ord(7));

-- ── Called off after that ───────────────────────────────────────────────────

update event_orders set refund_owed_at = now() where id = pg_temp.ord(2);
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [3] 1', 'a refund decided since is owed again');
select is(pg_temp.left_alone('2031-03-15 10:00+00'), '5', 'and no longer left alone');
update event_orders set refund_owed_at = null where id = pg_temp.ord(2);
insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(1), '2031-03-15 10:00+00', pg_temp.person(1));
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [3] 0 owed 2 returned 0', 'the date called off, only money already back is settled, and the erased are owed');

-- ── An erased buyer's refund, until the money is back (§ 3529) ───────────────

create function pg_temp.refund_state(n int, s text, back timestamptz default null) returns void language sql as $$
  update unmatched_payments set state = s, state_changed_at = now(), refunded_at = coalesce(back, refunded_at) where id = pg_temp.ord(n);
$$;
select pg_temp.refund_state(5, 'refunded');
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [3] 0 owed 1 returned 0', 'one Stripe has taken is not owed, and one it refused still is');
select pg_temp.refund_state(5, 'refunded', now());
select pg_temp.refund_state(5, 'refund_failed');
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [3] 0 owed 1 returned 1', 'one the bank sent back is counted as that');
select is(
  (select event_id is null and instance_start is null from unmatched_payments where id = pg_temp.ord(5)), true,
  'and names no date a refund goes by, so a cancel cannot send it twice');
select is(
  (select count(*)::int from unmatched_refunds_due(100) d where d.record_id = pg_temp.ord(5)), 0, 'nor does the sweep');
select settle_payment_problem(pg_temp.ord(5), 'refund_returned', 'bank transfer');
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [3] 0 owed 1 returned 0', 'paid back by hand it is off the list');

-- Owed, and sent back, before the buyer erased their account.
update event_orders set refund_owed_at = now() where id = pg_temp.ord(2);
delete from auth.users where id in (pg_temp.person(2), pg_temp.person(3), pg_temp.person(7), pg_temp.person(8));
select is(pg_temp.told(1, 1), '03-08 [] 0 owed 0 returned 1; 03-15 [] 0 owed 2 returned 0',
  'an erasure takes nothing owed off the list, and puts nothing settled on it');
select is(
  (select event_id from unmatched_payments where id = pg_temp.ord(2)), pg_temp.ev(1), 'Refund now finds one owed before the erasure');
select is(
  (select event_id from unmatched_payments where id = pg_temp.ord(3)), null, 'and not one already paid back by hand');
select is(pg_temp.told(12, 1), null, 'nobody else is told of these');
update events set recurrence_until = null where id = pg_temp.ev(1);
update events set starts_at = starts_at + interval '1 hour' where id = pg_temp.ev(1);
select results_eq(
  format('select instance_start, paid_instance_start from unmatched_payments where id in (%L, %L) order by id', pg_temp.ord(2), pg_temp.ord(8)),
  $$ values ('2031-03-15 11:00+00'::timestamptz, '2031-03-15 11:00+00'::timestamptz), (null, '2031-03-08 11:00+00') $$,
  'a moved date takes the ones on the list along');

-- ── A dropped date that has passed ──────────────────────────────────────────

update events set recurrence_until = '2020-03-05 00:00+00' where id = pg_temp.ev(2);
select is(event_date_refund_state(pg_temp.ev(2), '2020-03-08 10:00+00'), 'on', 'a class already held is not refundable');
insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, event_id, instance_start)
values (pg_temp.ord(11), 'pi_rm_11', 'record_deleted', 'needs_person', pg_temp.ord(11), 2000, 'usd', pg_temp.ev(2), '2020-03-08 10:00+00');
select is(event_date_refund_state(pg_temp.ev(2), '2020-03-08 10:00+00'), 'dropped', 'one dropped before it came is, for an erased buyer too');

-- ── Paid twice, and part of a refund sent back (§ 3537) ─────────────────────

insert into events (id, club_id, author_id, title, starts_at, timezone) values
  (pg_temp.ev(3), 'ab03c000-0000-0000-0000-000000000001', pg_temp.person(1), 'Three', '2031-04-05 10:00+00', 'UTC');
insert into event_orders (id, event_id, instance_start, buyer_user_id, amount_cents, currency, status,
                          stripe_payment_intent_id, stripe_checkout_session_id, paid_at, seated_at, refunded_at)
select pg_temp.ord(v.n), pg_temp.ev(3), '2031-04-05 10:00+00', pg_temp.person(v.who), 2000, 'usd', v.status,
       'pi_rm_' || v.n, 'cs_rm_' || v.n, now(), now(), case when v.status = 'refund_failed' then now() - interval '2 days' end
  from (values (21, 9, 'partially_refunded'), (22, 10, 'partially_refunded'), (23, 11, 'refund_failed')) as v(n, who, status);
-- As the webhook writes them: one of ours, one nobody can tell the origin of.
insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency) values
  (pg_temp.ord(24), 'pi_rm_24', 'second_payment', 'refund_due', pg_temp.ord(21), 2000, 'usd'),
  (pg_temp.ord(25), 'pi_rm_25', 'second_payment', 'needs_person', pg_temp.ord(21), 2000, 'usd');
select is(pg_temp.told(1, 3), '04-05 [] 0 second 1', 'a second payment of ours is counted by itself, and one that may not be ours is not');
select is(pg_temp.told(12, 3), null, 'to an organiser only');
select results_eq(
  format('select event_id, instance_start, paid_event_id from unmatched_payments where id in (%L, %L) order by id', pg_temp.ord(24), pg_temp.ord(25)),
  format('values (null::uuid, null::timestamptz, %L::uuid), (null, null, null)', pg_temp.ev(3)),
  'neither names a date that a cancel or Refund now would refund by');
select is(
  (select count(*)::int from unmatched_refunds_due(100) d where d.stripe_payment_intent_id in ('pi_rm_24', 'pi_rm_25')), 1,
  'and the sweep still returns the one that is ours');
update events set starts_at = starts_at + interval '1 day' where id = pg_temp.ev(3);
select is(pg_temp.told(1, 3), '04-06 [] 0 second 1', 'a moved date takes it along');

insert into payment_refunds (stripe_refund_id, event_order_id, amount_cents, status, failed_at)
select 're_rm_' || n, pg_temp.ord(n), 500, 'failed', now() - interval '1 day' from unnest(array[21, 22, 23]) n;
select is(pg_temp.told(1, 3), '04-06 [] 0 owed 0 returned 2 second 1',
  'a part sent back of a payment that stands is counted, and an order that says so itself is not counted again');
select settle_payment_problem(pg_temp.ord(21), 'part_refund_returned', 'bank transfer');
select is(pg_temp.told(1, 3), '04-06 [] 0 owed 0 returned 1 second 1', 'until a person returned it');

delete from auth.users where id in (pg_temp.person(10), pg_temp.person(11));
select is(pg_temp.told(1, 3), '04-06 [] 0 owed 0 returned 2 second 1', 'an erasure keeps both of its kinds on the list');
select settle_payment_problem(pg_temp.ord(22), 'part_refund_returned', 'cheque');
select settle_payment_problem(pg_temp.ord(23), 'part_refund_returned', 'cheque');
select is(pg_temp.told(1, 3), '04-06 [] 0 second 1', 'until a person returned those');

select pg_temp.refund_state(24, 'refunded', now());
select is(pg_temp.told(1, 3), null, 'a second payment Stripe has returned is off the list');
select pg_temp.refund_state(24, 'refund_failed');
select is(pg_temp.told(1, 3), '04-06 [] 0 owed 0 returned 1', 'and back on it when the bank sends that back');
select settle_payment_problem(pg_temp.ord(24), 'refund_returned', 'bank transfer');
select is(pg_temp.told(1, 3), null, 'until a person returned it another way');
delete from events where id = pg_temp.ev(3);
select is((select paid_event_id from unmatched_payments where id = pg_temp.ord(24)), null, 'and a deleted event is named no longer');

-- ── Who can ask ─────────────────────────────────────────────────────────────

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_function_privilege(r, 'public.event_date_kept_payments(uuid,timestamptz)', 'execute')
       or has_function_privilege(r, 'private.dropped_payment_settled(uuid,timestamptz)', 'execute')), 0,
  'no client can ask which payments were kept');
select is(
  has_function_privilege('authenticated', 'public.event_refund_marks(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.event_refund_marks(uuid)', 'execute')
  and has_function_privilege('service_role', 'public.event_date_kept_payments(uuid,timestamptz)', 'execute'), true,
  'a signed-in organiser reads the marks and the function reads the kept payments');

select * from finish();
rollback;
