-- Pins migration 20280131160000 (issue #1596): the weekly new-account cohort
-- read behind /admin/home-metrics.
--
--   * the boundary: anon has no EXECUTE, a signed-in non-admin is refused
--     (42501), an admin reads 26 weeks;
--   * the shape: a week, a flag and six counts, no id;
--   * the arithmetic on a cohort whose 7 days are over: each action counts
--     once per account, an account that did three is one in any_action, and a
--     decline, a pending join, an imported run and a manual entry count for
--     nothing;
--   * the 7-day edge: one second inside counts, exactly 7 days does not;
--   * a cohort is complete only once 7 days have passed since its week ended.

begin;
select plan(11);

create temp table na_t as
select (now() at time zone 'UTC')::date
         - (extract(isodow from (now() at time zone 'UTC'))::int - 1) as monday;
create temp table na_s as
select (((monday - 20)::timestamp + interval '12 hours') at time zone 'UTC') as done_at,
       (((monday - 6)::timestamp + interval '12 hours') at time zone 'UTC') as open_at
from na_t;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('0a510000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'na-admin@na.local', '', now(), now()),
  ('0a510000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'na-host@na.local', '', now(), now())
on conflict (id) do nothing;

insert into app_admins (user_id) values ('0a510000-0000-0000-0000-0000000000a1');

insert into clubs (id, owner_id, name, slug, is_public) values
  ('0a511111-0000-0000-0000-000000000001', '0a510000-0000-0000-0000-0000000000b1', 'NA club', 'na-club', true);
insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone, is_public) values
  ('0a512222-0000-0000-0000-000000000001', '0a511111-0000-0000-0000-000000000001', '0a510000-0000-0000-0000-0000000000b1',
   'NA run', 'run', 'run', '2030-01-05 08:00 UTC', 'UTC', true);
insert into routes (id, user_id, name, waypoints, distance_m, surface, is_public) values
  ('0a514444-0000-0000-0000-000000000001', '0a510000-0000-0000-0000-0000000000b1', 'NA route',
   '[{"lat": -57.07, "lng": -140.00}]'::jsonb, 5000, 'road', true);

select ok(
  not has_function_privilege('anon', 'public.admin_new_account_activation_weeks()', 'EXECUTE'),
  'anon has no EXECUTE on the cohort read'
);
select ok(
  has_function_privilege('authenticated', 'public.admin_new_account_activation_weeks()', 'EXECUTE'),
  'authenticated may call it (the body does the gating)'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"0a510000-0000-0000-0000-0000000000b1","role":"authenticated"}';
select throws_ok(
  $$select * from public.admin_new_account_activation_weeks()$$,
  '42501', null, 'a signed-in non-admin is refused');
reset role;

select is(
  pg_get_function_result('public.admin_new_account_activation_weeks()'::regprocedure),
  'TABLE(week_start date, complete boolean, new_accounts bigint, rsvped bigint, joined_club bigint, saved_route bigint, recorded_run bigint, any_action bigint)',
  'the result carries a week, a flag and six counts, no id'
);

-- auth.uid() reads the claim whatever the session role, so the baseline is
-- taken as the admin while still able to create a temp table.
set local "request.jwt.claims" = '{"sub":"0a510000-0000-0000-0000-0000000000a1","role":"authenticated"}';
create temp table na_before as select * from public.admin_new_account_activation_weeks();

select is((select count(*) from na_before), 26::bigint, 'an admin reads 26 weeks');
select is(
  (select array[min(week_start), max(week_start)] from na_before),
  (select array[monday - 175, monday] from na_t),
  'from the current ISO week back 25, Monday starts in UTC'
);

-- The claim is cleared so the consent gate on user writes sees no user.
set local "request.jwt.claims" = '';

-- Five accounts in a week whose 7 days are over, one in last week's.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('0a510000-0000-0000-0000-00000000c00' || k)::uuid, 'authenticated', 'authenticated',
       'na-c' || k || '@na.local', '', s.done_at, s.done_at
from na_s s, generate_series(1, 5) k;
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select '0a510000-0000-0000-0000-00000000d001', 'authenticated', 'authenticated',
       'na-d1@na.local', '', s.open_at, s.open_at
from na_s s;

-- c1: an RSVP one second inside the 7 days. c2: one at exactly 7 days.
-- c4: a decline. d1: a maybe, in the cohort still open.
insert into event_attendees (event_id, instance_start, user_id, status, joined_at)
select '0a512222-0000-0000-0000-000000000001', '2030-01-05 08:00 UTC', v.uid::uuid, v.status,
       case when v.late is null then s.open_at + interval '1 hour' else s.done_at + v.late end
from na_s s,
     (values ('0a510000-0000-0000-0000-00000000c001', 'going', interval '7 days' - interval '1 second'),
             ('0a510000-0000-0000-0000-00000000c002', 'going', interval '7 days'),
             ('0a510000-0000-0000-0000-00000000c004', 'declined', interval '1 day'),
             ('0a510000-0000-0000-0000-00000000d001', 'maybe', null)) as v(uid, status, late);

-- c3: an active member. c4: a request still pending.
insert into club_members (club_id, user_id, role, status, joined_at)
select '0a511111-0000-0000-0000-000000000001', v.uid::uuid, 'member', v.status, s.done_at + interval '1 day'
from na_s s,
     (values ('0a510000-0000-0000-0000-00000000c003', 'active'),
             ('0a510000-0000-0000-0000-00000000c004', 'pending')) as v(uid, status);

-- c3: a saved route.
insert into saved_routes (user_id, route_id, saved_at)
select '0a510000-0000-0000-0000-00000000c003', '0a514444-0000-0000-0000-000000000001', s.done_at + interval '2 days'
from na_s s;

-- c3: a phone recording. c5: a watch recording one second inside the 7 days,
-- and a phone one at exactly 7 days. c4: an import and a manual entry.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata)
select ('0a515555-0000-0000-0000-00000000000' || v.n)::uuid, v.uid::uuid, s.done_at + v.late, 5000, 1800,
       v.source, 'run', v.metadata::jsonb
from na_s s,
     (values (1, '0a510000-0000-0000-0000-00000000c003', 'app', interval '3 days', '{}'),
             (2, '0a510000-0000-0000-0000-00000000c005', 'watch', interval '7 days' - interval '1 second', '{}'),
             (3, '0a510000-0000-0000-0000-00000000c005', 'app', interval '7 days', '{}'),
             (4, '0a510000-0000-0000-0000-00000000c004', 'strava', interval '1 day', '{}'),
             (5, '0a510000-0000-0000-0000-00000000c004', 'app', interval '1 day', '{"manual_entry": true}'))
       as v(n, uid, source, late, metadata);

set local "request.jwt.claims" = '{"sub":"0a510000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select is(
  (select array[a.new_accounts - b.new_accounts, a.rsvped - b.rsvped, a.joined_club - b.joined_club,
                a.saved_route - b.saved_route, a.recorded_run - b.recorded_run, a.any_action - b.any_action]
     from public.admin_new_account_activation_weeks() a
     join na_before b using (week_start)
    where a.week_start = (select monday - 21 from na_t)),
  array[5, 1, 1, 1, 2, 3]::bigint[],
  'five accounts: one RSVP (not the one at 7 days, not the decline), one member, one save, two recordings, three who did anything'
);
select is(
  (select array[a.new_accounts - b.new_accounts, a.rsvped - b.rsvped, a.any_action - b.any_action]
     from public.admin_new_account_activation_weeks() a
     join na_before b using (week_start)
    where a.week_start = (select monday - 7 from na_t)),
  array[1, 1, 1]::bigint[],
  'last week''s account and its RSVP are counted so far'
);
select is(
  (select array_agg(a.complete order by a.week_start)
     from public.admin_new_account_activation_weeks() a
    where a.week_start >= (select monday - 21 from na_t)),
  array[true, true, false, false],
  'a cohort is complete once 7 days have passed since its week ended: not last week, not this one'
);
select ok(
  (select bool_and(a.complete) from public.admin_new_account_activation_weeks() a
    where a.week_start < (select monday - 7 from na_t)),
  'every earlier week is complete'
);
select ok(
  (select bool_and(a.any_action <= a.new_accounts
                   and a.any_action >= greatest(a.rsvped, a.joined_club, a.saved_route, a.recorded_run)
                   and a.any_action <= a.rsvped + a.joined_club + a.saved_route + a.recorded_run)
     from public.admin_new_account_activation_weeks() a),
  'any_action is a count of accounts: between the largest single action and their sum, never above the cohort'
);

select * from finish();
rollback;
