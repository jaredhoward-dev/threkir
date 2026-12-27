-- A block reaches the checkout of a posted run (migration 20280626100000,
-- decisions § 3386).
--
-- Pins: a host can price the run they posted, so the question is live; a
-- blocked runner holding an RSVP can pay for the date they hold and no other,
-- by the checkout's door and by the order row; the unblocked, a site admin and
-- a club event are untouched; an open order still settles; the door is
-- service-role only; and an RSVP planted on a date the run does not have no
-- longer keeps the run open to a blocked runner.
--
-- Readers: 1 host, 2 blocked, 3 blocked the host, 4 unblocked, 5 blocked and
-- going, 6 blocked with a planted RSVP, 7 blocked and a site admin.

begin;

select plan(21);

create function pg_temp.reader(n int) returns uuid language sql immutable as $$
  select ('c1ed0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.sign_in(n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.reader(n), 'role', 'authenticated')::text, true);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.reader(n), 'authenticated', 'authenticated', 'r' || n || '@prcb.local', '', now(), now()
  from generate_series(1, 7) n;
insert into user_profiles (id, display_name)
select pg_temp.reader(n), 'Reader ' || n from generate_series(1, 7) n
on conflict (id) do update set display_name = excluded.display_name;
insert into app_admins (user_id) values (pg_temp.reader(7));
insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

create temporary table prcb (k text primary key, id uuid);
grant all on prcb to anon, authenticated, service_role;

select pg_temp.sign_in(1);
set local role authenticated;
insert into prcb (k, id)
select 'run', post_group_run('Weir path run', 'SA', '07:00', 'weekly', 'UTC',
                             'Weir path steps', -64.00, -141.00, true);
reset role;

insert into clubs (id, owner_id, name, slug, is_public) values
  ('c1ed1111-0000-0000-0000-000000000001', pg_temp.reader(1), 'Weir Striders', 'prcb-weir-striders', true);
insert into events (id, club_id, author_id, title, category, starts_at, timezone, recurrence_freq, is_public)
select 'c1ed2222-0000-0000-0000-000000000001', 'c1ed1111-0000-0000-0000-000000000001', pg_temp.reader(1),
       'Striders hill night', 'run', e.starts_at, 'UTC', 'weekly', true
  from events e join prcb r on r.id = e.id where r.k = 'run';
insert into prcb (k, id) values ('club event', 'c1ed2222-0000-0000-0000-000000000001');

create function pg_temp.at(p_weeks int) returns timestamptz language sql stable as $$
  select e.starts_at + make_interval(days => 7 * p_weeks)
    from public.events e where e.id = (select id from prcb where k = 'run');
$$;
create function pg_temp.door(p_k text, p_weeks int, p_reader int) returns boolean language sql as $$
  select public.event_checkout_refused_by_block(
    (select id from prcb where k = p_k), pg_temp.at(p_weeks), pg_temp.reader(p_reader));
$$;
create function pg_temp.order_sql(p_weeks int, p_reader int) returns text language sql as $$
  select format('insert into event_orders (event_id, instance_start, buyer_user_id, host_user_id, amount_cents, status)
                 values (%L, %L, %L, %L, 2000, ''pending'')',
    (select id from prcb where k = 'run'), pg_temp.at(p_weeks), pg_temp.reader(p_reader), pg_temp.reader(1));
$$;

insert into event_attendees (event_id, user_id, instance_start, status)
select r.id, pg_temp.reader(5), e.starts_at, 'going'
  from prcb r join events e on e.id = r.id where r.k = 'run';
-- Planted before the occurrence guard, so with it off.
alter table event_attendees disable trigger event_attendees_occurrence_guard;
insert into event_attendees (event_id, user_id, instance_start, status)
select id, pg_temp.reader(6), '2099-01-01 03:17:00+00', 'going' from prcb where k = 'run';
alter table event_attendees enable trigger event_attendees_occurrence_guard;

insert into user_blocks (blocker_id, blocked_id)
select pg_temp.reader(1), pg_temp.reader(n) from unnest(array[2, 5, 6, 7]) n
union all
select pg_temp.reader(3), pg_temp.reader(1);

-- ── A posted run can be priced ──────────────────────────────────────────────

insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values (pg_temp.reader(1), 'acct_prcb_host', true);
select pg_temp.sign_in(1);
set local role authenticated;
select lives_ok(
  format('insert into event_pricing (event_id, price_cents) values (%L, 2000)', (select id from prcb where k = 'run')),
  'a host whose payout account can charge can price the run they posted');
reset role;
select is((select count(*)::int from event_pricing where event_id = (select id from prcb where k = 'run')), 1,
  'and the price is on it');

-- ── What events-checkout asks ───────────────────────────────────────────────

select pg_temp.sign_in(5);
set local role authenticated;
select is(is_event_visible((select id from prcb where k = 'run')), true,
  'a blocked runner with an RSVP ahead can read the run, so visibility lets them through the checkout');
reset role;

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select is(pg_temp.door('run', 1, 5), true, 'the block refuses them another date');
select is(pg_temp.door('run', 0, 5), false, 'and not the date they hold');
select is(pg_temp.door('run', 0, 2), true, 'a blocked runner with no RSVP is refused');
select is(pg_temp.door('run', 0, 3), true, 'as is one who blocked the host');
select is(pg_temp.door('run', 1, 4), false, 'an unblocked runner is not');
select is(pg_temp.door('run', 1, 7), false, 'nor a site admin');
select is(pg_temp.door('run', 1, 1), false, 'nor the host');
select is(pg_temp.door('club event', 1, 2), false, 'and a club event never follows its author''s blocks');

-- ── The order row holds the same rule ───────────────────────────────────────

select throws_ok(pg_temp.order_sql(1, 5), '42501', 'event order buyer is blocked from this run',
  'no order is written for a blocked runner''s other date');
select lives_ok(pg_temp.order_sql(0, 5), 'one is for the date they hold');
select lives_ok(pg_temp.order_sql(1, 4), 'and for an unblocked runner');
reset role;

-- A block after the sale: the order still settles.
insert into user_blocks (blocker_id, blocked_id) values (pg_temp.reader(1), pg_temp.reader(4));
set local role service_role;
select lives_ok(
  format($$ update event_orders set status = 'paid', paid_at = now() where buyer_user_id = %L $$, pg_temp.reader(4)),
  'an order open when the block lands can still be marked paid');
reset role;

-- ── An RSVP on no date of the run ───────────────────────────────────────────

select pg_temp.sign_in(6);
set local role authenticated;
select is((select count(*)::int from events where id = (select id from prcb where k = 'run')), 0,
  'an RSVP planted on a date the run does not have no longer keeps its page');
select is((select count(*)::int from event_attendees where user_id = pg_temp.reader(6)), 1,
  'the runner still reads the row');
select lives_ok(
  format('delete from event_attendees where user_id = %L', pg_temp.reader(6)), 'and can delete it');
reset role;

-- ── Grants ──────────────────────────────────────────────────────────────────

select ok(not has_function_privilege('authenticated',
  'public.event_checkout_refused_by_block(uuid, timestamptz, uuid)', 'execute'),
  'a signed-in account cannot ask who is blocked');
select ok(not has_function_privilege('anon',
  'public.event_checkout_refused_by_block(uuid, timestamptz, uuid)', 'execute'), 'nor can anon');
select ok(has_function_privilege('service_role',
  'public.event_checkout_refused_by_block(uuid, timestamptz, uuid)', 'execute'), 'the service role can');

select * from finish();
rollback;
