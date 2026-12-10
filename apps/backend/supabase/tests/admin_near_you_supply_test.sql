-- Pins migrations 20280130100100 and 20280130120100 (issue #1596): the supply
-- read behind /admin/home-metrics for the Near you section.
--
--   * the boundary: anon has no EXECUTE, a signed-in non-admin is refused
--     (42501), an admin reads one row;
--   * the shape: five counts, no id;
--   * each count moves by one for a row its arm draws on and not for a row
--     happening_near cannot show (a private club's event, a recurring series
--     with no timezone, an unverified race, a race past today + 183, a closed
--     course, an un-run route).

begin;
select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('0e580000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'ns-admin@ns.local', '', now(), now()),
  ('0e580000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'ns-user@ns.local', '', now(), now())
on conflict (id) do nothing;

insert into app_admins (user_id) values ('0e580000-0000-0000-0000-0000000000a1');

select ok(
  not has_function_privilege('anon', 'public.admin_near_you_supply()', 'EXECUTE'),
  'anon has no EXECUTE on the supply read'
);
select ok(
  has_function_privilege('authenticated', 'public.admin_near_you_supply()', 'EXECUTE'),
  'authenticated may call it (the body does the gating)'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"0e580000-0000-0000-0000-0000000000b1","role":"authenticated"}';
select throws_ok(
  $$select * from public.admin_near_you_supply()$$,
  '42501', null, 'a signed-in non-admin is refused');
reset role;

select is(
  pg_get_function_result('public.admin_near_you_supply()'::regprocedure),
  'TABLE(public_upcoming_events bigint, located_public_clubs bigint, upcoming_verified_races bigint, open_park_courses bigint, discoverable_routes bigint)',
  'the result carries five counts, no id'
);

-- auth.uid() reads the claim whatever the session role, so the baseline is
-- taken as the admin while still able to create a temp table.
set local "request.jwt.claims" = '{"sub":"0e580000-0000-0000-0000-0000000000a1","role":"authenticated"}';
create temp table ns_before as select * from public.admin_near_you_supply();

select is((select count(*) from ns_before), 1::bigint, 'an admin reads one row');

-- One row each arm counts, one each it excludes. The claim is cleared first so
-- the consent gate on user writes sees no user.
set local "request.jwt.claims" = '';
insert into clubs (id, owner_id, name, slug, is_public, location_point) values
  ('0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-0000000000b1', 'Counted', 'ns-counted', true,
   ST_SetSRID(ST_MakePoint(-140.00, -57.01), 4326)::geography),
  ('0e581111-0000-0000-0000-000000000002', '0e580000-0000-0000-0000-0000000000b1', 'Private', 'ns-private', false,
   ST_SetSRID(ST_MakePoint(-140.00, -57.02), 4326)::geography);

insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone, recurrence_freq, recurrence_byday, is_public)
values
  ('0e582222-0000-0000-0000-000000000001', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-0000000000b1',
   'Weekly', 'run', 'run', '2025-12-06 08:00 UTC', 'UTC', 'weekly', array['SA'], true),
  ('0e582222-0000-0000-0000-000000000002', '0e581111-0000-0000-0000-000000000002', '0e580000-0000-0000-0000-0000000000b1',
   'Private club weekly', 'run', 'run', '2025-12-06 08:00 UTC', 'UTC', 'weekly', array['SA'], true),
  ('0e582222-0000-0000-0000-000000000003', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-0000000000b1',
   'Legacy weekly, no timezone', 'run', 'run', '2025-12-06 08:00 UTC', null, 'weekly', array['SA'], true);

insert into race_listings (id, provider, provider_race_id, name, race_date, distance_m, is_verified) values
  ('0e583333-0000-0000-0000-000000000001', 'runsignup', 'ns-1', 'Verified', current_date + 10, 10000, true),
  ('0e583333-0000-0000-0000-000000000002', 'manual', null, 'Unverified', current_date + 10, 10000, false),
  ('0e583333-0000-0000-0000-000000000003', 'runsignup', 'ns-3', 'Verified, next year', current_date + 200, 10000, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, centroid_lat, centroid_lng)
values ('0e585555-0000-0000-0000-000000000001', 'ns-park', 'NS Park', 'other', 'XX-SEA', 'XX', 'UTC', -57.20, -140.00);
insert into global_segments (id, name, waypoints, distance_m) values
  ('0e586666-0000-0000-0000-000000000001', 'NS open', '[{"lat": -57.20, "lng": -140.00}, {"lat": -57.21, "lng": -140.00}]'::jsonb, 5000),
  ('0e586666-0000-0000-0000-000000000002', 'NS closed', '[{"lat": -57.20, "lng": -140.00}, {"lat": -57.21, "lng": -140.00}]'::jsonb, 5000);
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source) values
  ('0e587777-0000-0000-0000-000000000001', '0e585555-0000-0000-0000-000000000001', '0e586666-0000-0000-0000-000000000001', 'open', 'loop', 'open', 'traced'),
  ('0e587777-0000-0000-0000-000000000002', '0e585555-0000-0000-0000-000000000001', '0e586666-0000-0000-0000-000000000002', 'closed', 'loop', 'closed', 'traced');

insert into routes (id, user_id, name, waypoints, distance_m, surface, is_public, run_count) values
  ('0e584444-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-0000000000b1', 'Run', '[{"lat": -57.07, "lng": -140.00}]'::jsonb, 5000, 'road', true, 3),
  ('0e584444-0000-0000-0000-000000000002', '0e580000-0000-0000-0000-0000000000b1', 'Un-run', '[{"lat": -57.08, "lng": -140.00}]'::jsonb, 5000, 'road', true, 0);

set local "request.jwt.claims" = '{"sub":"0e580000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select is(
  (select array[a.public_upcoming_events - b.public_upcoming_events, a.located_public_clubs - b.located_public_clubs,
                a.upcoming_verified_races - b.upcoming_verified_races, a.open_park_courses - b.open_park_courses,
                a.discoverable_routes - b.discoverable_routes]
     from public.admin_near_you_supply() a, ns_before b),
  array[1, 1, 1, 1, 1]::bigint[],
  'each count moves by one for the row its arm draws on and not for one happening_near cannot show'
);
select ok(
  (select bool_and(v >= 1) from public.admin_near_you_supply() s,
     lateral unnest(array[s.public_upcoming_events, s.located_public_clubs, s.upcoming_verified_races,
                          s.open_park_courses, s.discoverable_routes]) v),
  'every count is at least the row just added'
);

select * from finish();
rollback;
