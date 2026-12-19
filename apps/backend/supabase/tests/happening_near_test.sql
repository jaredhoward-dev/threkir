-- Pins 20280130100000: the Near you read (issue #1596).
--
--   * visibility: a private club's events and the club itself, a shadow-hidden
--     club and its events, a private event and a past one-off are never named,
--     however close; an unverified or past race, a private, hidden or un-run
--     route likewise;
--   * the meeting point: an event is pinned at its club's public point and
--     its details carry no meet_* key;
--   * recurrence: a weekly series shows as its next occurrence, in the future,
--     within a week, at the series' own local time of day;
--   * order and caps: kinds in the blend order, nearest first within a kind,
--     at most five of a kind;
--   * widening and fallback: nothing within 50 km widens once to 200 km and
--     says so on every row; nothing within 200 km is one fallback row;
--   * a logged-out caller reads it.
--
-- Everything sits in the Southern Ocean, far from seed data and other suites.

begin;
select plan(16);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('0e570000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'hn-owner@hn.local', '', now(), now())
on conflict (id) do nothing;

-- Clubs, going south from the probe point (-58.00, -140.00): A public at 0.01
-- deg (about 1.1 km), B private at 0.02, C public but shadow-hidden at 0.03,
-- D public with no location, then seven public clubs 0.1 .. 0.16 deg away for
-- the cap.
insert into clubs (id, owner_id, name, slug, is_public, location_point) values
  ('0e571111-0000-0000-0000-000000000001', '0e570000-0000-0000-0000-000000000001', 'Near A', 'hn-near-a', true,
   ST_SetSRID(ST_MakePoint(-140.00, -58.01), 4326)::geography),
  ('0e571111-0000-0000-0000-000000000002', '0e570000-0000-0000-0000-000000000001', 'Private B', 'hn-private-b', false,
   ST_SetSRID(ST_MakePoint(-140.00, -58.02), 4326)::geography),
  ('0e571111-0000-0000-0000-000000000003', '0e570000-0000-0000-0000-000000000001', 'Hidden C', 'hn-hidden-c', true,
   ST_SetSRID(ST_MakePoint(-140.00, -58.03), 4326)::geography),
  ('0e571111-0000-0000-0000-000000000004', '0e570000-0000-0000-0000-000000000001', 'Nowhere D', 'hn-nowhere-d', true, null);

insert into clubs (id, owner_id, name, slug, is_public, location_point)
select ('0e571111-0000-0000-0000-0000000000' || lpad((10 + g)::text, 2, '0'))::uuid,
       '0e570000-0000-0000-0000-000000000001', 'Cap ' || g, 'hn-cap-' || g, true,
       ST_SetSRID(ST_MakePoint(-140.00, -58.10 - 0.01 * g), 4326)::geography
from generate_series(0, 6) as g;

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set shadow_hidden = true where id = '0e571111-0000-0000-0000-000000000003';
reset role;

-- Events on A: a weekly Saturday 08:00 New York series started a year ago (with
-- a meeting point), a one-off in two days, a private one-off in three days and
-- a one-off last week. One each on the private club B and the hidden club C.
insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone,
                    recurrence_freq, recurrence_byday, is_public, meet_lat, meet_lng)
values
  ('0e572222-0000-0000-0000-000000000001', '0e571111-0000-0000-0000-000000000001', '0e570000-0000-0000-0000-000000000001',
   'Saturday long run', 'run', 'run', '2025-12-06 08:00 America/New_York', 'America/New_York', 'weekly', array['SA'], true,
   -58.0105, -140.0005),
  ('0e572222-0000-0000-0000-000000000002', '0e571111-0000-0000-0000-000000000001', '0e570000-0000-0000-0000-000000000001',
   'Track night', 'run', 'run', now() + interval '2 days', 'UTC', null, null, true, null, null),
  ('0e572222-0000-0000-0000-000000000003', '0e571111-0000-0000-0000-000000000001', '0e570000-0000-0000-0000-000000000001',
   'Members only', 'run', 'run', now() + interval '3 days', 'UTC', null, null, false, null, null),
  ('0e572222-0000-0000-0000-000000000004', '0e571111-0000-0000-0000-000000000001', '0e570000-0000-0000-0000-000000000001',
   'Last week', 'run', 'run', now() - interval '7 days', 'UTC', null, null, true, null, null),
  ('0e572222-0000-0000-0000-000000000005', '0e571111-0000-0000-0000-000000000002', '0e570000-0000-0000-0000-000000000001',
   'Private club run', 'run', 'run', now() + interval '1 day', 'UTC', null, null, true, null, null),
  ('0e572222-0000-0000-0000-000000000006', '0e571111-0000-0000-0000-000000000003', '0e570000-0000-0000-0000-000000000001',
   'Hidden club run', 'run', 'run', now() + interval '1 day', 'UTC', null, null, true, null, null);

-- Races: unverified at 0.04, past at 0.05, the one to name at 0.06.
insert into race_listings (id, provider, provider_race_id, name, race_date, distance_m, location_label,
                           location_point, is_verified)
values
  ('0e573333-0000-0000-0000-000000000001', 'manual', null, 'Fan copy', current_date + 30, 10000, 'Sea',
   ST_SetSRID(ST_MakePoint(-140.00, -58.04), 4326)::geography, false),
  ('0e573333-0000-0000-0000-000000000002', 'runsignup', 'hn-2', 'Last month', current_date - 30, 10000, 'Sea',
   ST_SetSRID(ST_MakePoint(-140.00, -58.05), 4326)::geography, true),
  ('0e573333-0000-0000-0000-000000000003', 'runsignup', 'hn-3', 'Southern 10K', current_date + 30, 10000, 'Sea',
   ST_SetSRID(ST_MakePoint(-140.00, -58.06), 4326)::geography, true);

-- Routes: un-run public at 0.07, private at 0.08, hidden at 0.09, run public at 0.095.
insert into routes (id, user_id, name, waypoints, distance_m, surface, is_public, run_count)
values
  ('0e574444-0000-0000-0000-000000000001', '0e570000-0000-0000-0000-000000000001', 'Quiet loop',
   '[{"lat": -58.07, "lng": -140.00}]'::jsonb, 2000, 'trail', true, 0),
  ('0e574444-0000-0000-0000-000000000002', '0e570000-0000-0000-0000-000000000001', 'Private loop',
   '[{"lat": -58.08, "lng": -140.00}]'::jsonb, 8000, 'road', false, 50),
  ('0e574444-0000-0000-0000-000000000003', '0e570000-0000-0000-0000-000000000001', 'Hidden loop',
   '[{"lat": -58.09, "lng": -140.00}]'::jsonb, 8000, 'road', true, 50),
  ('0e574444-0000-0000-0000-000000000004', '0e570000-0000-0000-0000-000000000001', 'Popular loop',
   '[{"lat": -58.095, "lng": -140.00}]'::jsonb, 8000, 'road', true, 12);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update routes set shadow_hidden = true where id = '0e574444-0000-0000-0000-000000000003';
reset role;

-- A park with an open course at 0.2 deg (its route has no start, so it pins at
-- the park's centroid) and a closed one.
insert into parks (id, slug, name, agency, region_code, country_code, timezone, centroid_lat, centroid_lng)
values ('0e575555-0000-0000-0000-000000000001', 'hn-sea-park', 'Sea Park', 'other', 'XX-SEA', 'XX', 'UTC', -58.20, -140.00);

insert into global_segments (id, name, waypoints, distance_m)
values
  ('0e576666-0000-0000-0000-000000000001', 'Sea Park 5K',
   '[{"lat": -58.20, "lng": -140.00}, {"lat": -58.21, "lng": -140.00}]'::jsonb, 5000),
  ('0e576666-0000-0000-0000-000000000002', 'Sea Park closed',
   '[{"lat": -58.20, "lng": -140.00}, {"lat": -58.21, "lng": -140.00}]'::jsonb, 5000);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values
  ('0e577777-0000-0000-0000-000000000001', '0e575555-0000-0000-0000-000000000001',
   '0e576666-0000-0000-0000-000000000001', 'five-k', 'loop', 'open', 'traced'),
  ('0e577777-0000-0000-0000-000000000002', '0e575555-0000-0000-0000-000000000001',
   '0e576666-0000-0000-0000-000000000002', 'closed', 'loop', 'closed', 'traced');

create temp table hn_here as
select * from happening_near(-58.00, -140.00);
grant select on hn_here to anon;

-- 1. Events: the series and the upcoming one-off, nothing private, past or from a private or hidden club.
select results_eq(
  $$ select id from hn_here where kind = 'event' order by id $$,
  $$ values ('0e572222-0000-0000-0000-000000000001'::uuid), ('0e572222-0000-0000-0000-000000000002'::uuid) $$,
  'only the public club''s public upcoming events are named'
);

-- 2. The series is its next occurrence: in the future, within a week, on a
--    Saturday at 08:00 New York.
select ok(
  (select starts_at > now()
      and starts_at <= now() + interval '7 days'
      and extract(isodow from starts_at at time zone 'America/New_York') = 6
      and extract(hour from starts_at at time zone 'America/New_York') = 8
     from hn_here where id = '0e572222-0000-0000-0000-000000000001'),
  'a weekly series shows as its next occurrence at its own local time'
);

-- 3. The event is pinned at the club's public point, not its meeting point.
select is(
  (select array[round(lat::numeric, 4), round(lng::numeric, 4)] from hn_here where id = '0e572222-0000-0000-0000-000000000001'),
  array[-58.0100::numeric, -140.0000::numeric],
  'an event''s pin is the club''s public location_point'
);

-- 4. An event's details are exactly its public fields: no meet_lat, meet_lng
--    or meet_label, though the series has a meeting point stored.
select is(
  (select array_agg(k order by k) from hn_here, jsonb_object_keys(details) k
    where id = '0e572222-0000-0000-0000-000000000001'),
  array['category', 'club_id', 'club_name', 'club_slug', 'discipline', 'duration_min', 'host_run', 'park_course', 'recurrence_freq', 'timezone'],
  'an event''s details carry its public fields only, never a meet_* key'
);

-- 5. Clubs: five of the eight public located ones, nearest first, A first; never B, C or D.
select is(
  (select array_agg(id order by distance_m) from hn_here where kind = 'club'),
  array['0e571111-0000-0000-0000-000000000001', '0e571111-0000-0000-0000-000000000010',
        '0e571111-0000-0000-0000-000000000011', '0e571111-0000-0000-0000-000000000012',
        '0e571111-0000-0000-0000-000000000013']::uuid[],
  'at most five clubs, nearest first, the private, hidden and unlocated ones never'
);

-- 6. Races: the verified upcoming one only.
select results_eq(
  $$ select id from hn_here where kind = 'race' $$,
  $$ values ('0e573333-0000-0000-0000-000000000003'::uuid) $$,
  'an unverified or past race is not named'
);

-- 7. Routes: the run public route only.
select results_eq(
  $$ select id from hn_here where kind = 'route' $$,
  $$ values ('0e574444-0000-0000-0000-000000000004'::uuid) $$,
  'a private, hidden or un-run route is not named'
);

-- 8. Park courses: the open one, at the park's centroid.
select is(
  (select array[id::text, round(lat::numeric, 2)::text, details->>'park_slug', details->>'park_region_code'] from hn_here where kind = 'park_course'),
  array['0e577777-0000-0000-0000-000000000001', '-58.20', 'hn-sea-park', 'XX-SEA'],
  'an open course is named at its park''s centroid with the park''s region; a closed one is not'
);

-- 9. The blend order: events, clubs, races, park courses, routes.
select is(
  (select array_agg(kind order by ord) from (
     select kind, min(ord) as ord from (select kind, row_number() over () as ord from hn_here) r group by kind) k),
  array['event', 'club', 'race', 'park_course', 'route'],
  'kinds come in the blend order'
);

-- 10. Found within the asked radius: 50 km, not widened, not the fallback.
select is(
  (select array_agg(distinct array[search_radius_m::text, widened::text, fallback::text]) from hn_here),
  array[array['50000', 'false', 'false']],
  'every row says it was found within the default 50 km'
);

-- 11. Distance is metres: club A is about 1.1 km south.
select ok(
  (select distance_m between 1050 and 1200 from hn_here where id = '0e571111-0000-0000-0000-000000000001'),
  'distance_m is metres from the point'
);

-- 12. From 1 degree south nothing is within 50 km; the search widens once and says so.
select is(
  (select array[count(*) > 0, bool_and(widened), bool_and(not fallback), bool_and(search_radius_m = 200000)]
     from happening_near(-59.00, -140.00)),
  array[true, true, true, true],
  'nothing within 50 km widens to 200 km, flagged on every row'
);

-- 13. From 8 degrees north nothing is within 200 km: one fallback row.
select results_eq(
  $$ select kind, id, fallback, widened, search_radius_m from happening_near(-50.00, -140.00) $$,
  $$ values ('fallback'::text, null::uuid, true, true, 200000::double precision) $$,
  'nothing within 200 km is one fallback row'
);

-- 14. A caller-chosen radius is honoured below the widened one: 1.5 km reaches
--     club A and its two events, nothing else.
select is(
  (select array[count(*)::text, bool_and(search_radius_m = 1500)::text, bool_and(kind in ('event', 'club'))::text]
     from happening_near(-58.00, -140.00, 1500)),
  array['3', 'true', 'true'],
  'a 1.5 km radius finds club A and its events only'
);

-- 15-16. Signed out: anon may call it and reads the same rows.
select ok(
  has_function_privilege('anon', 'public.happening_near(double precision, double precision, double precision)', 'EXECUTE'),
  'anon has EXECUTE'
);

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  (select count(*) from happening_near(-58.00, -140.00)),
  (select count(*) from hn_here),
  'a logged-out caller reads the same rows'
);
reset role;

select * from finish();
rollback;
