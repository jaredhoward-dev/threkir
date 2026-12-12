-- Pins 20280126100000: Explore's empty view asks for the closest route and the
-- closest race to the map's centre (issue #1558).
--
--   * each arm keeps its layer's visibility: a private or shadow-hidden route
--     and an unverified or past race are never named, however close;
--   * the route arm follows the lens and the length range;
--   * p_layers asks for only the layers the map shows;
--   * the distance is metres from the point;
--   * a logged-out caller can read it.
--
-- Everything sits in the Southern Ocean, thousands of kilometres from seed data
-- and other suites' rows, so the nearest of each is always one of these.

begin;
select plan(11);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('0e510000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'en-owner@en.local', '', now(), now())
on conflict (id) do nothing;

-- From the probe point (-60.00, -130.00), going east: an un-run 2 km route
-- (0.01 deg), a private route (0.02), a shadow-hidden one (0.03), a run 8 km
-- route (0.05) and a run 30 km route (0.08).
insert into routes (id, user_id, name, waypoints, distance_m, surface, is_public, run_count)
values
  ('0e512222-0000-0000-0000-000000000001', '0e510000-0000-0000-0000-000000000001', 'Quiet loop',
   '[{"lat": -60.00, "lng": -129.99}]'::jsonb, 2000, 'trail', true, 0),
  ('0e512222-0000-0000-0000-000000000002', '0e510000-0000-0000-0000-000000000001', 'Private loop',
   '[{"lat": -60.00, "lng": -129.98}]'::jsonb, 8000, 'road', false, 50),
  ('0e512222-0000-0000-0000-000000000003', '0e510000-0000-0000-0000-000000000001', 'Hidden loop',
   '[{"lat": -60.00, "lng": -129.97}]'::jsonb, 8000, 'road', true, 50),
  ('0e512222-0000-0000-0000-000000000004', '0e510000-0000-0000-0000-000000000001', 'Popular loop',
   '[{"lat": -60.00, "lng": -129.95}]'::jsonb, 8000, 'road', true, 12),
  ('0e512222-0000-0000-0000-000000000005', '0e510000-0000-0000-0000-000000000001', 'Long loop',
   '[{"lat": -60.00, "lng": -129.92}]'::jsonb, 30000, 'road', true, 3);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update routes set shadow_hidden = true where id = '0e512222-0000-0000-0000-000000000003';
reset role;

insert into race_listings (id, provider, provider_race_id, name, race_date, distance_m, location_label,
                           location_point, is_verified)
values
  -- Unverified, closest.
  ('0e513333-0000-0000-0000-000000000001', 'manual', null, 'Fan copy', current_date + 30, 10000, 'Sea',
   ST_SetSRID(ST_MakePoint(-130.00, -60.01), 4326)::geography, false),
  -- Already run.
  ('0e513333-0000-0000-0000-000000000002', 'runsignup', 'en-2', 'Last month', current_date - 30, 10000, 'Sea',
   ST_SetSRID(ST_MakePoint(-130.00, -60.02), 4326)::geography, true),
  -- The one to name.
  ('0e513333-0000-0000-0000-000000000003', 'runsignup', 'en-3', 'Southern 10K', current_date + 30, 10000, 'Sea',
   ST_SetSRID(ST_MakePoint(-130.00, -60.04), 4326)::geography, true);

-- 1. Popular: the nearest run route, past the closer un-run, private and hidden ones.
select results_eq(
  $$ select layer, id from explore_nearest(-60.00, -130.00) order by layer desc $$,
  $$ values ('routes'::text, '0e512222-0000-0000-0000-000000000004'::uuid),
            ('races'::text, '0e513333-0000-0000-0000-000000000003'::uuid) $$,
  'the closest visible route and the closest verified upcoming race'
);

-- 2. The distance is metres: 0.05 deg of longitude at 60 S is about 2.8 km.
select ok(
  (select distance_m between 2700 and 2900 from explore_nearest(-60.00, -130.00) where layer = 'routes'),
  'distance_m is metres from the point'
);

-- 3. The Hidden gems lens finds the un-run route.
select is(
  (select id from explore_nearest(-60.00, -130.00, array['routes'], 'hidden_gems')),
  '0e512222-0000-0000-0000-000000000001'::uuid,
  'the lens is the viewport read''s lens'
);

-- 4. A length range: 20 km and up skips the 8 km route.
select is(
  (select id from explore_nearest(-60.00, -130.00, array['routes'], 'popular', 20000, null)),
  '0e512222-0000-0000-0000-000000000005'::uuid,
  'p_dist_min narrows the routes'
);

-- 5. An upper bound is exclusive and can leave nothing.
select is(
  (select count(*)::int from explore_nearest(-60.00, -130.00, array['routes'], 'popular', 0, 8000)
    where id::text like '0e51%'),
  0,
  'p_dist_max is exclusive; nothing under 8 km is popular here'
);

-- 6. Only the layers asked for.
select results_eq(
  $$ select layer from explore_nearest(-60.00, -130.00, array['races']) $$,
  $$ values ('races'::text) $$,
  'p_layers limits the arms'
);

-- 7. A route made private stops being named.
update routes set is_public = false where id = '0e512222-0000-0000-0000-000000000004';
select is(
  (select id from explore_nearest(-60.00, -130.00, array['routes'])),
  '0e512222-0000-0000-0000-000000000005'::uuid,
  'a private route is never the closest'
);

-- 10-11. The Official lens names only a race an official organiser claims,
-- as the in-view races under that lens are (decisions § 2949).
select is(
  (select count(*)::int from explore_nearest(-60.00, -130.00, array['races'], 'official')),
  0,
  'under the Official lens a race no official organiser claims is not the closest'
);
insert into clubs (id, owner_id, name, slug, is_public)
values ('0e514444-0000-0000-0000-000000000001', '0e510000-0000-0000-0000-000000000001',
        'Southern Org', 'en-southern-org', true);
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '0e514444-0000-0000-0000-000000000001';
reset role;
update race_listings set organiser_club_id = '0e514444-0000-0000-0000-000000000001'
 where id = '0e513333-0000-0000-0000-000000000003';
select is(
  (select id from explore_nearest(-60.00, -130.00, array['races'], 'official')),
  '0e513333-0000-0000-0000-000000000003'::uuid,
  'once a verified public organiser claims it, the Official lens names it'
);

-- 8-9. A logged-out caller reads it.
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select lives_ok(
  $$ select * from explore_nearest(-60.00, -130.00) $$,
  'anon can execute explore_nearest'
);
select is(
  (select count(*)::int from explore_nearest(-60.00, -130.00)),
  2,
  'anon gets a route and a race'
);
reset role;

select * from finish();
rollback;
