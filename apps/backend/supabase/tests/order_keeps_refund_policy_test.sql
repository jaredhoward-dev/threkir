-- Pins migrations 20280721100000 and 20280721100100 (decisions § 3504): an order
-- keeps the refund policy it was sold under, one that never had one says so, and
-- the backfill reads the price of the order's own date.

begin;
select plan(10);

create function pg_temp.at(d int) returns timestamptz language sql stable as
$$ select date_trunc('hour', now()) + make_interval(days => d) $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('aaaa3504-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated',
       'krp-' || n || '@evt.local', '', now(), now()
  from generate_series(1, 6) n;

insert into clubs (id, owner_id, name, slug, is_public)
values ('bbbb3504-0000-0000-0000-000000000001', 'aaaa3504-0000-0000-0000-000000000001',
        'Kept Policy Studio', 'krp-studio', true);

insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values ('aaaa3504-0000-0000-0000-000000000001', 'acct_test_krp_host', true);

-- 1 is priced for every date and has another policy on one; 2 has no price.
insert into events (id, club_id, title, starts_at, author_id, host_user_id, category,
                    recurrence_freq, timezone)
values ('cccc3504-0000-0000-0000-000000000001', 'bbbb3504-0000-0000-0000-000000000001',
        'Weekly class', pg_temp.at(7), 'aaaa3504-0000-0000-0000-000000000001',
        'aaaa3504-0000-0000-0000-000000000001', 'class', 'weekly', 'UTC'),
       ('cccc3504-0000-0000-0000-000000000002', 'bbbb3504-0000-0000-0000-000000000001',
        'Unpriced class', pg_temp.at(7), 'aaaa3504-0000-0000-0000-000000000001',
        'aaaa3504-0000-0000-0000-000000000001', 'class', null, 'UTC');

insert into event_pricing (event_id, instance_start, price_cents, refund_policy)
values ('cccc3504-0000-0000-0000-000000000001', null, 2200, 'full_until_24h'),
       ('cccc3504-0000-0000-0000-000000000001', pg_temp.at(14), 2200, 'full_until_start');

create function pg_temp.buy(n int, e int, d int, policy text default null) returns void
language sql as $$
  insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id,
                            amount_cents, platform_fee_cents, status, paid_at, refund_policy)
  values (('dddd3504-0000-0000-0000-00000000000' || n)::uuid,
          ('cccc3504-0000-0000-0000-00000000000' || e)::uuid, pg_temp.at(d),
          ('aaaa3504-0000-0000-0000-00000000000' || n)::uuid,
          'aaaa3504-0000-0000-0000-000000000001', 2200, 110, 'paid', now(), policy) $$;
create function pg_temp.kept(n int) returns text language sql stable as $$
  select refund_policy from event_orders
   where id = ('dddd3504-0000-0000-0000-00000000000' || n)::uuid $$;

select pg_temp.buy(2, 1, 7);
select pg_temp.buy(3, 1, 14);
select pg_temp.buy(4, 1, 7, 'no_refund');
select pg_temp.buy(5, 2, 7);

select is(pg_temp.kept(2), 'full_until_24h', 'an insert that names no policy takes the series one');
select is(pg_temp.kept(3), 'full_until_start', 'and the one of its own date where that has one');
select is(pg_temp.kept(4), 'no_refund', 'a policy the checkout names is the one that is kept');
select is(pg_temp.kept(5), null, 'an order for a date with no price says the policy is not known');

select throws_ok(
  $$ update event_orders set refund_policy = 'half_back'
      where id = 'dddd3504-0000-0000-0000-000000000002' $$,
  '23514', null, 'only the three policies can be kept');

update event_pricing set refund_policy = 'no_refund'
 where event_id = 'cccc3504-0000-0000-0000-000000000001' and instance_start is null;
select is(pg_temp.kept(2), 'full_until_24h', 'a policy changed later leaves the earlier buyer''s alone');

-- What the backfill leaves behind, run over orders put back to before it.
update event_orders set refund_policy = null
 where id in ('dddd3504-0000-0000-0000-000000000002', 'dddd3504-0000-0000-0000-000000000003');
-- The statement of 20280721100100.
update public.event_orders o
   set refund_policy = (
         select p.refund_policy
           from public.event_pricing p
          where p.event_id = o.event_id
            and (p.instance_start = o.instance_start or p.instance_start is null)
          order by p.instance_start nulls last
          limit 1)
 where o.refund_policy is null
   and exists (
         select 1 from public.event_pricing p
          where p.event_id = o.event_id
            and (p.instance_start = o.instance_start or p.instance_start is null));

select is(pg_temp.kept(2), 'no_refund', 'the backfill takes the series policy as it is now');
select is(pg_temp.kept(3), 'full_until_start', 'the backfill prefers the date''s own policy');
select is(pg_temp.kept(5), null, 'the backfill invents nothing for a date with no price');

delete from event_pricing where event_id = 'cccc3504-0000-0000-0000-000000000001';
select is(pg_temp.kept(3), 'full_until_start', 'taking the price off leaves the policy on the order');

select * from finish();
rollback;
