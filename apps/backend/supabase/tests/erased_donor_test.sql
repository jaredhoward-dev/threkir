-- Pins 20280711100000 (decisions § 3478): erasing an account takes the name and
-- message off what it gave, on every path that deletes the account.
--   1. The public feed shows the donation with no name and no message, and the
--      totals and number of donors do not move.
--   2. A paid, a refunded and a still-open donation are all cleared.
--   3. A guest's donation, another donor's, and the erased donor's own amounts
--      are left as they were.
--   4. The session does not matter: a signed-in runner's claims stand in for
--      GoTrue, which pgtap cannot be; service_role claims and none are the rest.
--   5. Taking the id off while the account still exists clears nothing.

begin;
select plan(16);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('34780000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@eraseddonor.local', '', now(), now()
  from unnest(array['a1', 'd1', 'd2', 'd3', 'd4', 'd5']) k;
select tests.confirm_consent();
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values (pg_temp.u('a1'), 'acct_test_erased_donor', true);
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public)
values (pg_temp.u('10'), pg_temp.u('a1'), now() - interval '1 day', 1500, 5000, 'app', true);
insert into fundraisers (id, owner_user_id, run_id, charity_name, title, goal_cents)
values (pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('10'), 'Red Cross', 'Run for relief', 50000);

insert into donations (id, fundraiser_id, owner_user_id, donor_user_id, display_name, message,
                       amount_cents, refunded_cents, status, stripe_checkout_session_id, paid_at)
values
  (pg_temp.u('31'), pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('d1'), 'Erin Erased', 'Go Erin', 1100, 0, 'paid', 'cs_erased_1', now()),
  (pg_temp.u('32'), pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('d1'), 'Erin Erased', 'Again', 1200, 1200, 'refunded', 'cs_erased_2', now()),
  (pg_temp.u('33'), pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('d1'), 'Erin Erased', 'Soon', 1300, 0, 'pending', 'cs_erased_3', null),
  (pg_temp.u('34'), pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('d2'), 'Sam Service', 'By service', 1400, 0, 'paid', 'cs_erased_4', now()),
  (pg_temp.u('35'), pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('d3'), 'Dee Direct', 'By SQL', 1500, 0, 'paid', 'cs_erased_5', now()),
  (pg_temp.u('36'), pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('d4'), 'Kim Kept', 'Still here', 1600, 0, 'paid', 'cs_erased_6', now()),
  (pg_temp.u('37'), pg_temp.u('20'), pg_temp.u('a1'), null, 'Gus Guest', 'No account', 1700, 0, 'paid', 'cs_erased_7', now()),
  (pg_temp.u('38'), pg_temp.u('20'), pg_temp.u('a1'), pg_temp.u('d5'), 'Una Unlinked', 'Has an account', 1800, 0, 'paid', 'cs_erased_8', now());

create temp table before_erasure as
select id, to_jsonb(d) - 'donor_user_id' - 'display_name' - 'message' as rest from donations d where fundraiser_id = pg_temp.u('20');
create temp table totals_before as select * from fundraiser_totals(pg_temp.u('20'));
select is((select raised_cents || ' ' || donor_count from totals_before), '9100 6', 'six donations count before');
select is((select display_name || ': ' || message from fundraiser_feed(pg_temp.u('20')) where amount_cents = 1100), 'Erin Erased: Go Erin', 'the feed names a donor who has an account');

-- ── 4. Three sessions ──
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('d1'), 'role', 'authenticated')::text, true);
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('d1')), 'a donor is erased by a session the ledger does not trust');
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('d2')), 'one by the service role');
select set_config('request.jwt.claims', '', true);
select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('d3')), 'and one by direct SQL');

-- ── 1. What everyone sees ──
set local role anon;
select results_eq(
  format('select amount_cents, display_name, message from fundraiser_feed(%L) where amount_cents in (1100, 1400, 1500) order by 1', pg_temp.u('20')),
  $$ values (1100, null::text, null::text), (1400, null, null), (1500, null, null) $$,
  'the feed keeps their donations with no name and no message');
reset role;
select results_eq(format('select * from fundraiser_totals(%L)', pg_temp.u('20')), 'select * from totals_before', 'the totals and the number of donors are the same');

-- ── 2. Donations the feed does not show ──
select results_eq(
  format('select id, donor_user_id, display_name, message from donations where id in (%L, %L) order by id', pg_temp.u('32'), pg_temp.u('33')),
  format('values (%L::uuid, null::uuid, null::text, null::text), (%L, null, null, null)', pg_temp.u('32'), pg_temp.u('33')),
  'a refunded and a still-open donation are cleared too');
update donations set status = 'paid', paid_at = now() where id = pg_temp.u('33');
select is((select count(*)::int from fundraiser_feed(pg_temp.u('20')) where amount_cents = 1300 and display_name is null and message is null), 1, 'so one paid after the erasure names nobody');

-- ── 3. Left alone ──
select is(
  (select count(*)::int from donations d join before_erasure b using (id)
    where d.id <> pg_temp.u('33') and to_jsonb(d) - 'donor_user_id' - 'display_name' - 'message' = b.rest), 7,
  'nothing else on any donation changed');
select is((select display_name || ': ' || message from donations where id = pg_temp.u('36')), 'Kim Kept: Still here', 'another donor keeps their name');
select is((select donor_user_id from donations where id = pg_temp.u('36')), pg_temp.u('d4'), 'and their link');
select is((select display_name || ': ' || message from donations where id = pg_temp.u('37')), 'Gus Guest: No account', 'as does a guest, who has no link either');

-- ── 5. Not an erasure ──
update donations set donor_user_id = null where id = pg_temp.u('38');
select is((select display_name || ': ' || message from donations where id = pg_temp.u('38')), 'Una Unlinked: Has an account', 'taking the id off a donor who has an account clears nothing');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('d4'), 'role', 'authenticated')::text, true);
select throws_ok(format('update donations set display_name = null, message = null where id = %L', pg_temp.u('36')), '42501', null, 'a session the ledger does not trust still cannot edit a name');
select throws_ok(format('update donations set donor_user_id = null where id = %L', pg_temp.u('36')), '42501', null, 'nor unlink a donor who has an account');

select * from finish();
rollback;
