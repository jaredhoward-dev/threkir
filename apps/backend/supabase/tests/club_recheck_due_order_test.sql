-- Pins 20280906100000: clubs whose re-check never gives an answer cannot hold
-- the head of the capped hourly list and keep every other club off it.

begin;
select plan(4);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('c7f00000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'cr-owner@cr.local', '', now(), now());

select tests.confirm_consent();

-- Clubs 1-10 have been due for a week, 11 since yesterday, 12 is not due.
insert into clubs (id, owner_id, name, slug, is_public, website_url)
select ('c7f11111-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, 'c7f00000-0000-0000-0000-000000000001',
       'CR Club ' || n, 'cr-club-' || n, true, 'https://cr' || n || '.example.org'
  from generate_series(1, 12) n;

insert into club_verification_requests
  (id, club_id, organisation, domain, status, proof_method, proof_verified_at, decided_at, last_checked_at)
select ('c7f22222-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid,
       ('c7f11111-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid,
       'CR Org ' || n, 'cr' || n || '.example.org', 'approved', 'dns_txt',
       now() - interval '30 days', now() - interval '30 days',
       now() - case when n <= 10 then interval '7 days' when n = 11 then interval '1 day' else interval '1 hour' end
  from generate_series(1, 12) n;

set local role service_role;

select is((select count(*)::int from club_verifications_due_for_recheck(10)), 10, 'one run stays capped');

create temp table cr_runs on commit drop as
select run, due.id
  from generate_series(1, 200) run
 cross join lateral club_verifications_due_for_recheck(10 + 0 * run) due;

-- Missing from all 200 runs by chance is (1/11)^200.
select isnt_empty(
  $$ select 1 from cr_runs where id = 'c7f22222-0000-0000-0000-000000000011' $$,
  'ten clubs that stay due do not keep an eleventh off every run');
select is((select count(distinct id)::int from cr_runs), 11, 'every due club gets a turn');
select is_empty(
  $$ select 1 from cr_runs where id = 'c7f22222-0000-0000-0000-000000000012' $$,
  'a club checked an hour ago is not due');
reset role;

select * from finish();
rollback;
