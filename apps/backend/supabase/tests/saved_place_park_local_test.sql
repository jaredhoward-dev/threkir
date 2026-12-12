-- The saved place and the park_local badge family (migration 20280202100000,
-- issue #1586 S7, decisions § 2953): owner-only, coarse, writable only through
-- set_saved_place behind the saved_place flag, cleared without the flag, gone
-- with the account, and clearing it deletes the caller's park_local badges
-- (and no one else's, and no other family); park_local counts parks with a counted effort within
-- 25 km of the place, graded 1 / 3 / 5, and only while the flag is on.
--
-- Fixture region US-ZL is fictional, so no seeded park is in these rules.
--
--   park  centroid          from the saved place (35.00, -79.00)
--   L1    35.00, -79.00     0 km
--   L2    35.10, -79.00     about 11 km
--   L3    36.00, -79.00     about 111 km

begin;

select plan(22);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000d5001', 'authenticated', 'authenticated', 'a@spl.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000d5002', 'authenticated', 'authenticated', 'b@spl.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('saved_place', false)
  on conflict (name) do update set enabled = false;

insert into global_segments (id, name, waypoints, distance_m, is_active)
select ('d5d9e000-0000-0000-0000-0000000000d' || n)::uuid, 'Saved Place Course ' || n,
       '[{"lat":35.0,"lng":-79.0},{"lat":35.004,"lng":-79.0}]', 5000, true
from generate_series(1, 3) n;

insert into parks (id, slug, name, agency, region_code, country_code, timezone, centroid_lat, centroid_lng)
select ('d5d9e000-0000-0000-0000-0000000000a' || n)::uuid, 'spl-l' || n, 'L' || n || ' Park', 'state',
       'US-ZL', 'US', 'America/New_York',
       case n when 1 then 35.00 when 2 then 35.10 else 36.00 end, -79.00
from generate_series(1, 3) n;

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
select ('d5d9e000-0000-0000-0000-0000000000c' || n)::uuid, ('d5d9e000-0000-0000-0000-0000000000a' || n)::uuid,
       ('d5d9e000-0000-0000-0000-0000000000d' || n)::uuid, 'loop', 'loop', 'open', 'osm'
from generate_series(1, 3) n;

create function pg_temp.tiers(p_user uuid) returns text
language sql as $$
  select coalesce(string_agg(m.tier || ' ' || round(m.value_num)::text, ', ' order by m.rank), '')
    from achievement_tiers_met(p_user) m
   where m.badge_key = 'park_local';
$$;

create function pg_temp.held(p_user uuid) returns text
language sql as $$
  select coalesce(string_agg(a.tier, ', ' order by array_position(array['bronze','silver','gold'], a.tier)), '')
    from achievements a
   where a.user_id = p_user and a.badge_key = 'park_local';
$$;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, is_dnf)
select ('d5d9e000-0000-0000-0000-0000000000f' || n)::uuid, '00000000-0000-0000-0000-0000000d5001',
       ('2027-05-0' || n || 'T12:00:00Z')::timestamptz, 5000, 1500, 'app', 'run',
       '{"activity_type":"run"}', true, false
from generate_series(1, 3) n;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state)
select ('d5d9e000-0000-0000-0000-0000000000d' || n)::uuid, ('d5d9e000-0000-0000-0000-0000000000f' || n)::uuid,
       '00000000-0000-0000-0000-0000000d5001', 1500, ('2027-05-0' || n || 'T12:00:00Z')::timestamptz, 'ok'
from generate_series(1, 3) n;

-- ── Flag off ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d5001","role":"authenticated"}';
select is(public.saved_place_enabled(), false, 'the reader reports the flag off');
select throws_ok(
  $$ select public.set_saved_place(35.004, -79.003, 'Home') $$,
  '42501', null, 'saving is refused while the flag is off');
reset role;

insert into user_saved_places (user_id, lat, lng) values ('00000000-0000-0000-0000-0000000d5001', 35.00, -79.00);
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000d5001'), '',
  'a place left behind grades nothing while the flag is off');
delete from user_saved_places;

update private.feature_flags set enabled = true where name = 'saved_place';

-- ── Flag on: save, coarse ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d5001","role":"authenticated"}';
select is(public.saved_place_enabled(), true, 'the reader reports the flag on');
select lives_ok(
  $$ select public.set_saved_place(35.004, -79.003, '  Home  ') $$,
  'the owner saves a place');
select results_eq(
  $$ select lat, lng, label from user_saved_places $$,
  $$ values (35.00::numeric, -79.00::numeric, 'Home'::text) $$,
  'stored to two decimals, label trimmed, and the owner reads it back');
select throws_ok(
  $$ select public.set_saved_place(95, 0) $$,
  '22023', null, 'a latitude out of range is refused');
select throws_ok(
  $$ select public.set_saved_place(35, -79, repeat('x', 81)) $$,
  '22023', null, 'a label over 80 characters is refused');
select throws_ok(
  $$ update user_saved_places set lat = 10 $$,
  '42501', null, 'the owner cannot write the row past the RPC');
select throws_ok(
  $$ insert into user_saved_places (user_id, lat, lng) values ('00000000-0000-0000-0000-0000000d5001', 1, 1) $$,
  '42501', null, 'nor insert one');
reset role;

-- ── park_local ──
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000d5001'), 'bronze 2',
  'two parks within 25 km: bronze, the park 111 km away not counted');
select is(pg_temp.held('00000000-0000-0000-0000-0000000d5001'), 'bronze',
  'saving the place awarded bronze');
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000d5001' and badge_key = 'park_local'
      and source_id is not null),
  0, 'the award carries no reference to the place');

-- ── Nobody else ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d5002","role":"authenticated"}';
select is((select count(*)::int from user_saved_places), 0, 'another runner reads no saved place');
reset role;
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000d5002'), '', 'and grades no park_local');

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select count(*) from user_saved_places $$,
  '42501', null, 'anon cannot read the table');
reset role;

-- ── Clear without the flag, and account deletion ──
insert into achievements (user_id, badge_key, tier, source_kind, value_num)
values ('00000000-0000-0000-0000-0000000d5002', 'park_local', 'bronze', 'segment', 1),
       ('00000000-0000-0000-0000-0000000d5001', 'streak', 'bronze', 'streak', 7)
on conflict do nothing;
update private.feature_flags set enabled = false where name = 'saved_place';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d5001","role":"authenticated"}';
select lives_ok($$ select public.clear_saved_place() $$, 'clearing works with the flag off');
select is((select count(*)::int from user_saved_places), 0, 'the place is gone');
reset role;
select is(pg_temp.held('00000000-0000-0000-0000-0000000d5001'), '',
  'clearing the place deletes the caller''s park_local badges');
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000d5002' and badge_key = 'park_local'),
  1, 'and leaves another runner''s park_local badge alone');
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000d5001' and badge_key = 'streak'),
  1, 'and the caller''s other badges stay');

insert into user_saved_places (user_id, lat, lng) values ('00000000-0000-0000-0000-0000000d5002', 10.00, 10.00);
delete from auth.users where id = '00000000-0000-0000-0000-0000000d5002';
select is((select count(*)::int from user_saved_places where user_id = '00000000-0000-0000-0000-0000000d5002'), 0,
  'deleting the account removes the saved place');

select * from finish();
rollback;
