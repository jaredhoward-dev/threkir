-- Pins 20280628110000 (decisions § 3407): donations and their refunds outlive a
-- delete of the run or the fundraiser they were given to.
--   1. A run is refused with 55006 while its fundraiser holds a donation, whoever
--      deletes it and by whichever route. One that never charged holds it for 30
--      days, since its payment may still arrive.
--   2. A run nobody paid into still deletes, fundraiser and all.
--   3. The fundraiser itself is held by the same rule.
--   4. Recently deleted takes a run whose only donation never charged, and no
--      other that has one.
--   5. Erasing an account still takes everything, also where a club's event
--      carries another organiser's fundraiser, and takes a donor's name off
--      what they gave. pgtap cannot be GoTrue's session, so the last is asked
--      with a signed-in runner's claims, which the ledger's lock trusts no more.
--
-- Two sessions racing is not exercised: that a donation being written is waited
-- for rests on the row lock its foreign key takes.

begin;
select plan(41);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('34070000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@paidrecords.local', '', now(), now()
  from unnest(array['a1', 'b2', 'c3', 'd4']) k;
select tests.confirm_consent();
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled) values
  (pg_temp.u('a1'), 'acct_test_paid_records_a', true),
  (pg_temp.u('b2'), 'acct_test_paid_records_b', true);

create temp table cases (n int, status text, session text, age interval, held boolean);
insert into cases values
  (1, 'paid', 'cs_1', '1 day', true),
  (2, 'partially_refunded', 'cs_2', '1 day', true),
  (3, 'refunded', 'cs_3', '1 day', true),
  (4, 'refund_failed', 'cs_4', '1 day', true),
  (5, 'pending', 'cs_5', '40 days', true),
  (6, 'pending', null, '1 minute', true),
  (7, 'failed', 'cs_7', '31 days', false),
  (8, 'canceled', 'cs_8', '31 days', false),
  (9, 'pending', null, '31 days', false),
  (10, null, null, null, false),
  (11, 'canceled', 'cs_11', '31 days', false),
  (12, 'canceled', 'cs_12', '31 days', false),
  (13, 'failed', 'cs_13', '1 day', true),
  (14, 'canceled', 'cs_14', '1 day', true);
grant select on cases to authenticated;

insert into runs (id, user_id, started_at, duration_s, distance_m, source)
select pg_temp.u('1' || lpad(n::text, 2, '0')), pg_temp.u('a1'), now() - make_interval(days => n), 1500, 5000, 'app' from cases;
insert into fundraisers (id, owner_user_id, run_id, charity_name, title, goal_cents)
select pg_temp.u('2' || lpad(n::text, 2, '0')), pg_temp.u('a1'), pg_temp.u('1' || lpad(n::text, 2, '0')), 'Red Cross', 'Run for relief', 50000 from cases;
insert into donations (id, fundraiser_id, owner_user_id, amount_cents, refunded_cents, status, stripe_checkout_session_id, created_at)
select pg_temp.u('3' || lpad(n::text, 2, '0')), pg_temp.u('2' || lpad(n::text, 2, '0')), pg_temp.u('a1'), 2500,
       case when status in ('refunded', 'refund_failed') then 2500 when status = 'partially_refunded' then 500 else 0 end,
       status, 'paid_records_' || session, now() - age
  from cases where status is not null;
insert into payment_refunds (stripe_refund_id, donation_id, amount_cents, status)
values ('re_paid_records_3', pg_temp.u('303'), 2500, 'succeeded');

set local role authenticated;
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('a1'), 'role', 'authenticated')::text, true);

-- ── 1. Refused ──
select throws_ok(
  format('delete from runs where id = %L', pg_temp.u('1' || lpad(n::text, 2, '0'))), '55006', null,
  format('a run with a %s donation is not deleted', status))
  from cases where held order by n;

-- ── 2. Deleted ──
select lives_ok(
  format('delete from runs where id = %L', pg_temp.u('1' || lpad(n::text, 2, '0'))),
  format('a run whose fundraiser has %s is', coalesce('only an old ' || status || ' donation', 'none')))
  from cases where n in (7, 8, 9, 10) order by n;

-- delete_run_for_good, which the apps call, lists the files after the row.
select throws_ok(format('select delete_run_for_good(%L)', pg_temp.u('101')), '55006', null, 'delete_run_for_good passes the refusal on');
select is(delete_run_for_good(pg_temp.u('110')), 'not_found', 'and answers for a run already gone');

-- ── 3. The fundraiser itself ──
select throws_ok(format('delete from fundraisers where id = %L', pg_temp.u('201')), '55006', null, 'a fundraiser that took money is not deleted');
select throws_ok(format('delete from fundraisers where id = %L', pg_temp.u('203')), '55006', null, 'nor one that gave it back');
select lives_ok(format('delete from fundraisers where id = %L', pg_temp.u('212')), 'one nobody paid into is');

reset role;

select is((select count(*)::int from runs where user_id = pg_temp.u('a1')), 10, 'every held run is still there, and the two not yet deleted');
select is((select count(*)::int from fundraisers where owner_user_id = pg_temp.u('a1')), 9, 'with its fundraiser');
select is((select count(*)::int from donations where owner_user_id = pg_temp.u('a1')), 9, 'and its donation');
select is((select count(*)::int from payment_refunds where stripe_refund_id = 're_paid_records_3'), 1, 'and the refund');
select is((select count(*)::int from private.run_file_erasures where run_id = pg_temp.u('101')), 0, 'and no file of a refused run is listed for removal');

-- ── 1. Whoever deletes it ──
set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select throws_ok(format('delete from runs where id = %L', pg_temp.u('101')), '55006', null, 'the service role is refused too');
reset role;
select set_config('request.jwt.claims', '', true);
select throws_ok(format('delete from runs where id = %L', pg_temp.u('101')), '55006', null, 'and so is a job');

-- ── 4. Recently deleted ──
update private.feature_flags set enabled = true where name in ('recently_deleted', 'recently_deleted_runs');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('a1'), 'role', 'authenticated')::text, true);
select throws_ok(format('select move_to_trash(''run'', %L)', pg_temp.u('103')), '55006', null, 'a run whose donation was refunded does not go in the trash');
select throws_ok(format('select move_to_trash(''run'', %L)', pg_temp.u('106')), '55006', null, 'nor one somebody is paying into');
select throws_ok(format('select move_to_trash(''run'', %L)', pg_temp.u('114')), '55006', null, 'nor one whose checkout was given up this month');
select is(move_to_trash('run', pg_temp.u('111')), 'moved', 'one whose only donation never charged does');
update deleted_items set deleted_at = now() - interval '28 days' where item_id = pg_temp.u('111');
select is(private.purge_deleted_items(), 1, 'and the sweep removes it');

-- ── 5. Erasure ──
select set_config('request.jwt.claims', '', true);
insert into clubs (id, owner_id, name, slug, is_public) values (pg_temp.u('41'), pg_temp.u('c3'), 'Paid Records Club', 'paid-records-club', true);
insert into events (id, club_id, title, starts_at, author_id) values (pg_temp.u('42'), pg_temp.u('41'), 'Charity 5k', now() + interval '7 days', pg_temp.u('c3'));
insert into fundraisers (id, owner_user_id, event_id, charity_name, title, goal_cents)
values (pg_temp.u('43'), pg_temp.u('b2'), pg_temp.u('42'), 'Red Cross', 'Run for relief', 50000);
insert into donations (fundraiser_id, owner_user_id, donor_user_id, amount_cents, status)
values (pg_temp.u('43'), pg_temp.u('b2'), pg_temp.u('a1'), 2500, 'paid');

insert into donations (id, fundraiser_id, owner_user_id, donor_user_id, amount_cents, status)
values (pg_temp.u('44'), pg_temp.u('43'), pg_temp.u('b2'), pg_temp.u('d4'), 700, 'paid');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('d4'), 'role', 'authenticated')::text, true);
select throws_ok(format('update donations set donor_user_id = null where id = %L', pg_temp.u('44')), '42501', null, 'a donor''s name is not taken off while they have an account');
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('d4')), 'a donor is erased');
select is((select donor_user_id from donations where id = pg_temp.u('44')), null, 'and the donation no longer names them');
select is((select status || ' ' || amount_cents from donations where id = pg_temp.u('44')), 'paid 700', 'but is kept as it was');
select set_config('request.jwt.claims', '', true);

savepoint organiser;
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('c3'), 'role', 'authenticated')::text, true);
set local role authenticated;
select throws_ok(format('delete from events where id = %L', pg_temp.u('42')), 'P0001', 'paid_event_has_orders', 'an event''s donations hold it as before');
select throws_ok(format('delete from clubs where id = %L', pg_temp.u('41')), 'P0001', 'paid_event_has_orders', 'and its club');
rollback to savepoint organiser;

select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('a1')), 'an account whose runs took donations is erased');
select is((select count(*)::int from runs where user_id = pg_temp.u('a1')), 0, 'its runs are gone');
select is((select count(*)::int from donations where owner_user_id = pg_temp.u('a1')), 0, 'as are the donations to it');
select is((select count(*)::int from donations where fundraiser_id = pg_temp.u('43') and amount_cents = 2500 and donor_user_id is null), 1, 'a donation it gave stays, naming nobody');
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('c3')), 'a club owner is erased though another organiser raised money at their event');
select is((select count(*)::int from fundraisers where id = pg_temp.u('43')), 0, 'and the event''s fundraiser went with it');

select * from finish();
rollback;
