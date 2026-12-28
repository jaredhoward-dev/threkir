-- Pins migration 20280717100000 (decisions § 3488): a signed-in runner cannot
-- delete or decline a place a live order stands behind, and every other way a
-- row goes still works.

begin;
select plan(38);

create function pg_temp.person(n int) returns uuid language sql immutable as
$$ select ('aaaa3488-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.ev(n int) returns uuid language sql immutable as
$$ select ('cccc3488-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.ord(n int) returns uuid language sql immutable as
$$ select ('dddd3488-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.at() returns timestamptz language sql stable as
$$ select now() + interval '7 days' $$;

create function pg_temp.sign_in(n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.person(n), 'role', 'authenticated')::text, true) $$;

create function pg_temp.answer(e int, n int) returns text language sql stable as $$
  select status from event_attendees
   where event_id = pg_temp.ev(e) and user_id = pg_temp.person(n) $$;

-- What the clients send: a filtered delete, and an upsert.
create function pg_temp.leave(e int, n int) returns text language sql immutable as $$
  select format('delete from event_attendees where event_id = %L and user_id = %L',
                pg_temp.ev(e), pg_temp.person(n)) $$;
create function pg_temp.send(e int, n int, s text) returns text language sql stable as $$
  select format('insert into event_attendees (event_id, user_id, status, instance_start)
                 values (%L, %L, %L, %L)
                 on conflict (event_id, user_id, instance_start)
                 do update set status = excluded.status',
                pg_temp.ev(e), pg_temp.person(n), s, pg_temp.at()) $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'pp-' || n || '@evt.local', '', now(), now()
  from generate_series(1, 14) n;

insert into clubs (id, owner_id, name, slug, is_public)
values ('bbbb3488-0000-0000-0000-000000000001', pg_temp.person(1), 'Paid Place Studio', 'pp-studio', true);

insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values (pg_temp.person(1), 'acct_test_pp_host', true);

-- 1 is priced; 2 had its price removed after somebody paid; 3 is the host's own.
insert into events (id, club_id, title, starts_at, author_id, host_user_id, category)
select pg_temp.ev(n), 'bbbb3488-0000-0000-0000-000000000001', 'Paid place ' || n, pg_temp.at(),
       pg_temp.person(1), pg_temp.person(1), 'class'
  from generate_series(1, 3) n;

-- A free place, taken before the price.
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(1), pg_temp.person(5), 'going', pg_temp.at()),
       (pg_temp.ev(1), pg_temp.person(12), 'going', pg_temp.at());
insert into event_pricing (event_id, price_cents) values (pg_temp.ev(1), 2200), (pg_temp.ev(2), 2200);

insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id,
                          amount_cents, platform_fee_cents, status, paid_at, reserved_until, refund_owed_at)
select pg_temp.ord(n), pg_temp.ev(e), pg_temp.at(), pg_temp.person(n), pg_temp.person(1),
       2200, 110, s, case when s <> 'pending' then now() end, hold, owed
  from (values
    (2,  1, 'paid',    null::timestamptz,           null::timestamptz),
    (3,  1, 'paid',    null,                        null),
    (4,  1, 'pending', now() + interval '10 minutes', null),
    (6,  1, 'pending', now() + interval '10 minutes', null),
    (7,  1, 'paid',    null,                        null),
    (8,  1, 'pending', now() - interval '1 minute', null),
    (9,  2, 'paid',    null,                        null),
    (10, 1, 'paid',    null,                        now()),
    (11, 1, 'paid',    null,                        null),
    (13, 1, 'paid',    null,                        null),
    (14, 1, 'paid',    null,                        null)
  ) v(n, e, s, hold, owed);

insert into event_attendees (event_id, user_id, status, instance_start, order_id)
select pg_temp.ev(e), pg_temp.person(n), s, pg_temp.at(), o
  from (values
    (2,  1, 'going',      pg_temp.ord(2)),
    (3,  1, 'going',      pg_temp.ord(3)),
    (4,  1, 'maybe',      null::uuid),
    (6,  1, 'waitlisted', null),
    (7,  1, 'going',      pg_temp.ord(7)),
    (8,  1, 'maybe',      null),
    (9,  2, 'going',      pg_temp.ord(9)),
    (10, 1, 'maybe',      null),
    (11, 1, 'maybe',      pg_temp.ord(11)),
    (13, 1, 'going',      pg_temp.ord(13)),
    (14, 1, 'going',      pg_temp.ord(14))
  ) v(n, e, s, o);

update event_orders set status = 'partially_refunded' where id = pg_temp.ord(3);
update event_orders set status = 'refunded', refunded_at = now() where id = pg_temp.ord(7);
delete from event_pricing where event_id = pg_temp.ev(2);

-- ── refused ─────────────────────────────────────────────────────────────────

select pg_temp.sign_in(2);
set local role authenticated;
select throws_ok(pg_temp.leave(1, 2), 'P0001', 'event_place_paid', 'a paid place is not deleted');
select throws_ok(pg_temp.send(1, 2, 'declined'), 'P0001', 'event_place_paid', 'nor is a paid place declined');
select throws_ok(pg_temp.send(1, 2, 'maybe'), 'P0001', 'event_place_paid', 'nor moved to maybe');
select throws_ok(
  format('update event_attendees set status = ''waitlisted'' where event_id = %L and user_id = %L',
         pg_temp.ev(1), pg_temp.person(2)),
  'P0001', 'event_place_paid', 'nor put on the waitlist');
select lives_ok(
  format('update event_attendees set status = ''going'' where event_id = %L and user_id = %L',
         pg_temp.ev(1), pg_temp.person(2)),
  'saying going again is fine');
reset role;
select is(pg_temp.answer(1, 2), 'going', 'and the place stands');

select pg_temp.sign_in(3);
set local role authenticated;
select throws_ok(pg_temp.leave(1, 3), 'P0001', 'event_place_paid', 'a partly refunded place is not deleted');
select throws_ok(pg_temp.send(1, 3, 'declined'), 'P0001', 'event_place_paid', 'nor is a partly refunded place declined');
reset role;
select is(pg_temp.answer(1, 3), 'going', 'and a partly refunded place stands');

select pg_temp.sign_in(4);
set local role authenticated;
select throws_ok(pg_temp.leave(1, 4), 'P0001', 'event_place_paid', 'an answer with a checkout open is not deleted');
select throws_ok(pg_temp.send(1, 4, 'declined'), 'P0001', 'event_place_paid', 'nor is one with a checkout open declined');
reset role;
select is(pg_temp.answer(1, 4), 'maybe', 'and one with a checkout open stands');

select pg_temp.sign_in(9);
set local role authenticated;
select throws_ok(pg_temp.leave(2, 9), 'P0001', 'event_place_paid',
  'a paid place on an event with no price any more is not deleted');
select throws_ok(pg_temp.send(2, 9, 'declined'), 'P0001', 'event_place_paid', 'nor is a paid place with no price any more declined');
reset role;
select is(pg_temp.answer(2, 9), 'going', 'and a paid place with no price any more stands');

-- An older phone already moved this one to maybe.
select pg_temp.sign_in(11);
set local role authenticated;
select throws_ok(pg_temp.send(1, 11, 'declined'), 'P0001', 'event_place_paid', 'a paid maybe is not declined');
select throws_ok(pg_temp.leave(1, 11), 'P0001', 'event_place_paid', 'nor deleted');
select lives_ok(
  format('update event_attendees set status = ''going'' where event_id = %L and user_id = %L',
         pg_temp.ev(1), pg_temp.person(11)),
  'and can be taken back up');
reset role;
select is(pg_temp.answer(1, 11), 'going', 'and is going again');

-- ── allowed ─────────────────────────────────────────────────────────────────

select pg_temp.sign_in(5);
set local role authenticated;
select lives_ok(pg_temp.leave(1, 5), 'a free place is given up');
reset role;
select is(pg_temp.answer(1, 5), null, 'and is gone');

select pg_temp.sign_in(12);
set local role authenticated;
select lives_ok(pg_temp.send(1, 12, 'declined'), 'a free place is declined');
reset role;
select is(pg_temp.answer(1, 12), 'declined', 'and its decline is stored');

select pg_temp.sign_in(6);
set local role authenticated;
select lives_ok(pg_temp.leave(1, 6), 'the waitlist can be left, a checkout open or not');
reset role;
select is(pg_temp.answer(1, 6), null, 'and is');

select pg_temp.sign_in(7);
set local role authenticated;
select lives_ok(pg_temp.leave(1, 7), 'a refunded order holds nothing');
reset role;
select is(pg_temp.answer(1, 7), null, 'and its row is gone');

select pg_temp.sign_in(8);
set local role authenticated;
select lives_ok(pg_temp.send(1, 8, 'declined'), 'nor does a checkout whose hold ran out');
reset role;
select is(pg_temp.answer(1, 8), 'declined', 'and the decline is stored');

select pg_temp.sign_in(10);
set local role authenticated;
select lives_ok(pg_temp.send(1, 10, 'declined'), 'nor a payment that bought no place and is going back');
reset role;
select is(pg_temp.answer(1, 10), 'declined', 'and that decline is stored');

-- The caller's claims stay set below, so only the role they run as lets these by.
select pg_temp.sign_in(13);
set local role service_role;
select lives_ok(pg_temp.leave(1, 13), 'the webhook''s role removes a paid place');
reset role;
select is(pg_temp.answer(1, 13), null, 'and it is gone');

select set_config('request.jwt.claims',
  json_build_object('sub', pg_temp.person(14), 'role', 'service_role')::text, true);
select lives_ok(format('delete from auth.users where id = %L', pg_temp.person(14)),
  'an account with a paid place can be erased');
select is(pg_temp.answer(1, 14), null, 'and its row goes with it');

-- A host's own place on their event, with a checkout still held, is removed by
-- the cascade of a delete they send themselves.
select set_config('request.jwt.claims', '', true);
insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id,
                          amount_cents, platform_fee_cents, status, reserved_until, created_at)
values (pg_temp.ord(1), pg_temp.ev(3), pg_temp.at(), pg_temp.person(1), pg_temp.person(1),
        2200, 110, 'pending', now() + interval '10 minutes', now() - interval '40 days');
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(3), pg_temp.person(1), 'going', pg_temp.at());
select pg_temp.sign_in(1);
set local role authenticated;
select throws_ok(pg_temp.leave(3, 1), 'P0001', 'event_place_paid', 'the host is held to it as a runner');
select lives_ok(format('delete from events where id = %L', pg_temp.ev(3)), 'and can delete the event');
reset role;
select is(pg_temp.answer(3, 1), null, 'which takes the row with it');

select * from finish();
rollback;
