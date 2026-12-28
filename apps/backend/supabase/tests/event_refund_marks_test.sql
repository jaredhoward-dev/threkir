-- What the organiser's Refunds list is told beside the orders (migration
-- 20280720100000, decisions § 3503).
--
-- Pins which orders count as settled by a person, that an erased buyer's payment
-- on a dropped date is counted and not named, that only an organiser of the club is
-- told, and which payments Refund now leaves alone on a dropped date.

begin;

select plan(15);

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
  select string_agg(to_char(m.instance_start at time zone 'UTC', 'MM-DD') || ' [' || pg_temp.short(m.settled_order_ids) || '] ' || m.erased_dropped,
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
select is(pg_temp.told(1, 1), '03-08 [7] 0; 03-15 [3] 0', 'the date called off, only money already back is settled');

-- ── A dropped date that has passed ──────────────────────────────────────────

update events set recurrence_until = '2020-03-05 00:00+00' where id = pg_temp.ev(2);
select is(event_date_refund_state(pg_temp.ev(2), '2020-03-08 10:00+00'), 'on', 'a class already held is not refundable');
insert into unmatched_payments (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, event_id, instance_start)
values (pg_temp.ord(11), 'pi_rm_11', 'record_deleted', 'needs_person', pg_temp.ord(11), 2000, 'usd', pg_temp.ev(2), '2020-03-08 10:00+00');
select is(event_date_refund_state(pg_temp.ev(2), '2020-03-08 10:00+00'), 'dropped', 'one dropped before it came is, for an erased buyer too');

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
