-- Park collections: who is in one and what a runner has ticked (migration
-- 20280128100000, issue #1586, decisions § 2890).
--
-- Fixture regions US-ZX and US-ZW are fictional, so the seed's Fixture State
-- Park (US-VA) is in no collection here.
--
--   park  agency  nps code  designation     region  courses (m, status)
--   N1a   nps     zzyn      national_park   US-ZX   c1 5000 open
--   N1b   nps     zzyn      national_park   US-ZX   c2 1500 seasonal
--   N2    nps     zzbt      (none)          US-ZX   c3 5000 open
--   N3    nps     zzcl      national_park   US-ZX   c4 5000 closed
--   S1    state   (none)    (none)          US-ZX   c5 5000 open, c6 1000 open
--   S2    state   (none)    (none)          US-ZW   c7 3000 open
--
--   K1  nps + national_park           N1a, N1b (one unit), N3 (closed only)
--   K2  US-ZX, courses of 3 km up     N1a, N2, N3 (closed only), S1
--   K3  US-ZW, retired                no members

begin;

select plan(20);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000c0a01', 'authenticated', 'authenticated', 'a@pcol.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000c0a02', 'authenticated', 'authenticated', 'b@pcol.local', '', now(), now());

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
select ('c011ec70-0000-0000-0000-0000000000d' || n)::uuid, 'Collection Course ' || n,
       '[{"lat":36.0,"lng":-78.0},{"lat":36.004,"lng":-78.0}]', m, true
from (values (1, 5000), (2, 1500), (3, 5000), (4, 5000), (5, 5000), (6, 1000), (7, 3000)) v(n, m);

insert into parks (id, slug, name, agency, nps_park_code, designation, unit_name, region_code, country_code, timezone)
values
  ('c011ec70-0000-0000-0000-0000000000a1', 'pcol-zed-north', 'Zed National Park: North', 'nps', 'zzyn',
   'national_park', 'Zed National Park', 'US-ZX', 'US', 'America/New_York'),
  ('c011ec70-0000-0000-0000-0000000000a2', 'pcol-zed-south', 'Zed National Park: South', 'nps', 'zzyn',
   'national_park', 'Zed National Park', 'US-ZX', 'US', 'America/New_York'),
  ('c011ec70-0000-0000-0000-0000000000a3', 'pcol-battlefield', 'Zed Battlefield', 'nps', 'zzbt',
   null, null, 'US-ZX', 'US', 'America/New_York'),
  ('c011ec70-0000-0000-0000-0000000000a4', 'pcol-closed', 'Closed National Park', 'nps', 'zzcl',
   'national_park', null, 'US-ZX', 'US', 'America/New_York'),
  ('c011ec70-0000-0000-0000-0000000000a5', 'pcol-state-one', 'State Park One', 'state', null,
   null, null, 'US-ZX', 'US', 'America/New_York'),
  ('c011ec70-0000-0000-0000-0000000000a6', 'pcol-state-two', 'State Park Two', 'state', null,
   null, null, 'US-ZW', 'US', 'America/New_York');

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values
  ('c011ec70-0000-0000-0000-0000000000c1', 'c011ec70-0000-0000-0000-0000000000a1', 'c011ec70-0000-0000-0000-0000000000d1', 'one', 'loop', 'open', 'osm'),
  ('c011ec70-0000-0000-0000-0000000000c2', 'c011ec70-0000-0000-0000-0000000000a2', 'c011ec70-0000-0000-0000-0000000000d2', 'two', 'loop', 'seasonal', 'osm'),
  ('c011ec70-0000-0000-0000-0000000000c3', 'c011ec70-0000-0000-0000-0000000000a3', 'c011ec70-0000-0000-0000-0000000000d3', 'three', 'loop', 'open', 'osm'),
  ('c011ec70-0000-0000-0000-0000000000c4', 'c011ec70-0000-0000-0000-0000000000a4', 'c011ec70-0000-0000-0000-0000000000d4', 'four', 'loop', 'closed', 'osm'),
  ('c011ec70-0000-0000-0000-0000000000c5', 'c011ec70-0000-0000-0000-0000000000a5', 'c011ec70-0000-0000-0000-0000000000d5', 'five', 'loop', 'open', 'osm'),
  ('c011ec70-0000-0000-0000-0000000000c6', 'c011ec70-0000-0000-0000-0000000000a5', 'c011ec70-0000-0000-0000-0000000000d6', 'six', 'loop', 'open', 'osm'),
  ('c011ec70-0000-0000-0000-0000000000c7', 'c011ec70-0000-0000-0000-0000000000a6', 'c011ec70-0000-0000-0000-0000000000d7', 'seven', 'loop', 'open', 'osm');

insert into park_collections (id, slug, title, is_active, rule_agencies, rule_designations, rule_region_codes,
                              min_course_distance_m)
values
  ('c011ec70-0000-0000-0000-0000000000e1', 'pcol-national-parks', 'Zed national parks', true,
   array['nps'], array['national_park'], null, null),
  ('c011ec70-0000-0000-0000-0000000000e2', 'pcol-zx-parks', 'ZX parks', true,
   null, null, array['US-ZX'], 3000),
  ('c011ec70-0000-0000-0000-0000000000e3', 'pcol-retired', 'ZW parks', false,
   null, null, array['US-ZW'], null);

create function pg_temp.members(p_slug text) returns text[]
language sql as $$
  select array_agg(p.slug order by p.slug)
    from park_collection_units u join parks p on p.id = u.park_id
   where u.collection_slug = p_slug;
$$;

create function pg_temp.units(p_slug text, p_open_only boolean) returns text[]
language sql as $$
  select array_agg(distinct u.unit_key order by u.unit_key)
    from park_collection_units u
   where u.collection_slug = p_slug and (u.has_open_course or not p_open_only);
$$;

-- ── Membership ──
select is(pg_temp.members('pcol-national-parks'),
  array['pcol-closed', 'pcol-zed-north', 'pcol-zed-south'],
  'the rule columns are ANDed: only the nps parks designated a national park are members');
select is(pg_temp.units('pcol-national-parks', false),
  array['nps:zzcl', 'nps:zzyn'],
  'two areas that share an nps_park_code are one unit');
select is(pg_temp.units('pcol-national-parks', true),
  array['nps:zzyn'],
  'a unit whose only course is closed is a member with no open course, so it leaves the total');
select is(pg_temp.members('pcol-zx-parks'),
  array['pcol-battlefield', 'pcol-closed', 'pcol-state-one', 'pcol-zed-north'],
  'a park whose every course is under the minimum distance is not a member, nor is a park of another region');
select is(pg_temp.units('pcol-zx-parks', false),
  array['nps:zzbt', 'nps:zzcl', 'nps:zzyn', 'park:c011ec70-0000-0000-0000-0000000000a5'],
  'a park with no nps_park_code is its own unit, keyed by its id');
select is(
  (select array_agg(distinct u.collection_slug order by u.collection_slug)
     from park_collection_units u where u.collection_slug like 'pcol-%'),
  array['pcol-national-parks', 'pcol-zx-parks'],
  'a retired collection has no members, whoever reads');

update park_collections set max_course_distance_m = 4000 where slug = 'pcol-zx-parks';
select is(pg_temp.members('pcol-zx-parks'), null,
  'a distance window no course is inside leaves the collection without members');
update park_collections set max_course_distance_m = null where slug = 'pcol-zx-parks';

set local role anon;
select is(
  (select count(*)::int from park_collection_units where collection_slug = 'pcol-national-parks'),
  3,
  'a signed-out reader sees who is in a collection');
select is_empty(
  $$ select 1 from park_collections where slug = 'pcol-retired' $$,
  'a retired collection is hidden from a signed-out reader');
select throws_ok(
  $$ select * from park_collection_ticks() $$,
  '42501', 'permission denied for function park_collection_ticks',
  'a signed-out caller is refused the ticks');
reset role;

-- ── Ticks ──
-- A: r1 on c2 (the short southern course) first, r2 on c1 a day later; an
-- excluded effort on c3; an effort on the closed c4; on c5 a DNF, an effort
-- under review and a ride. B: one counted effort on c3.
create temp table pcol_efforts (
  n int, user_id uuid, run_id uuid, segment_id uuid, at timestamptz,
  activity text, dnf boolean, state text
);
insert into pcol_efforts values
  (1, '00000000-0000-0000-0000-0000000c0a01', 'c011ec70-0000-0000-0000-0000000001a1', 'c011ec70-0000-0000-0000-0000000000d2', '2027-03-01T12:00:00Z', 'run', false, 'ok'),
  (2, '00000000-0000-0000-0000-0000000c0a01', 'c011ec70-0000-0000-0000-0000000001a2', 'c011ec70-0000-0000-0000-0000000000d1', '2027-03-02T12:00:00Z', 'run', false, 'ok'),
  (3, '00000000-0000-0000-0000-0000000c0a01', 'c011ec70-0000-0000-0000-0000000001a3', 'c011ec70-0000-0000-0000-0000000000d3', '2027-03-03T12:00:00Z', 'run', false, 'excluded'),
  (4, '00000000-0000-0000-0000-0000000c0a01', 'c011ec70-0000-0000-0000-0000000001a4', 'c011ec70-0000-0000-0000-0000000000d4', '2027-03-04T12:00:00Z', 'run', false, 'ok'),
  (5, '00000000-0000-0000-0000-0000000c0a01', 'c011ec70-0000-0000-0000-0000000001a5', 'c011ec70-0000-0000-0000-0000000000d5', '2027-03-05T12:00:00Z', 'run', true, 'ok'),
  (6, '00000000-0000-0000-0000-0000000c0a01', 'c011ec70-0000-0000-0000-0000000001a6', 'c011ec70-0000-0000-0000-0000000000d5', '2027-03-06T12:00:00Z', 'run', false, 'under_review'),
  (7, '00000000-0000-0000-0000-0000000c0a01', 'c011ec70-0000-0000-0000-0000000001a7', 'c011ec70-0000-0000-0000-0000000000d5', '2027-03-07T12:00:00Z', 'cycle', false, 'ok'),
  (8, '00000000-0000-0000-0000-0000000c0a02', 'c011ec70-0000-0000-0000-0000000001b1', 'c011ec70-0000-0000-0000-0000000000d3', '2027-03-08T12:00:00Z', 'run', false, 'ok');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, is_dnf)
select e.run_id, e.user_id, e.at, 5000, 1500, 'app', e.activity,
       jsonb_build_object('activity_type', e.activity), true, e.dnf
  from pcol_efforts e;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
select e.segment_id, e.run_id, e.user_id, 600 + e.n, e.at, e.state,
       case when e.state <> 'ok' then 'This time is held while someone checks it.' end
  from pcol_efforts e;

create function pg_temp.ticks_as(p_user uuid) returns setof text
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  return query
    select x.line
      from (select c.slug || ' ' || t.unit_key || ' ' || p.slug || ' '
                   || to_char(t.done_at at time zone 'UTC', 'MM-DD') as line
              from park_collection_ticks() t
              join park_collections c on c.id = t.collection_id
              join parks p on p.id = t.park_id) x
     order by x.line collate "C";
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;

select results_eq(
  $$ select pg_temp.ticks_as('00000000-0000-0000-0000-0000000c0a01') $$,
  $$ values ('pcol-national-parks nps:zzyn pcol-zed-south 03-01'),
            ('pcol-zx-parks nps:zzyn pcol-zed-north 03-02') $$,
  'a unit is ticked once, by its earliest counted effort on a course inside the collection''s distance window; '
  'an excluded effort, a closed course, a DNF, an effort under review and a ride tick nothing');
select results_eq(
  $$ select pg_temp.ticks_as('00000000-0000-0000-0000-0000000c0a02') $$,
  $$ values ('pcol-zx-parks nps:zzbt pcol-battlefield 03-08') $$,
  'another runner gets their own ticks and none of the first runner''s');

-- The same courses do tick once the effort counts: the rows above were absent
-- for what the effort was, not for the course.
update global_segment_efforts set state = 'ok', state_reason = null
 where run_id = 'c011ec70-0000-0000-0000-0000000001a6';
update park_courses set status = 'open' where id = 'c011ec70-0000-0000-0000-0000000000c4';
select results_eq(
  $$ select pg_temp.ticks_as('00000000-0000-0000-0000-0000000c0a01') $$,
  $$ values ('pcol-national-parks nps:zzcl pcol-closed 03-04'),
            ('pcol-national-parks nps:zzyn pcol-zed-south 03-01'),
            ('pcol-zx-parks nps:zzcl pcol-closed 03-04'),
            ('pcol-zx-parks nps:zzyn pcol-zed-north 03-02'),
            ('pcol-zx-parks park:c011ec70-0000-0000-0000-0000000000a5 pcol-state-one 03-06') $$,
  'an effort put back on the boards and a reopened course tick their units, dated by the effort');
select is(pg_temp.units('pcol-national-parks', true),
  array['nps:zzcl', 'nps:zzyn'],
  'a reopened unit is back in the total');

select is(
  (select count(*)::int from private.park_collection_ticks_for('00000000-0000-0000-0000-0000000c0a01')),
  5,
  'the private function reads one runner''s ticks by id');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000c0a02","role":"authenticated"}';
select throws_ok(
  $$ insert into park_collections (slug, title, rule_agencies) values ('pcol-mine', 'Mine', array['nps']) $$,
  '42501', 'permission denied for table park_collections',
  'no client writes a collection');
reset role;
set local "request.jwt.claims" = '{}';

-- ── A park loaded later joins by itself ──
insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('c011ec70-0000-0000-0000-0000000000d8', 'Collection Course 8',
        '[{"lat":36.0,"lng":-78.0},{"lat":36.004,"lng":-78.0}]', 5000, true);
insert into parks (id, slug, name, agency, nps_park_code, designation, region_code, country_code, timezone)
values ('c011ec70-0000-0000-0000-0000000000a7', 'pcol-new', 'New National Park', 'nps', 'zznw',
        'national_park', 'US-ZX', 'US', 'America/New_York');
select is(pg_temp.members('pcol-national-parks'),
  array['pcol-closed', 'pcol-zed-north', 'pcol-zed-south'],
  'a park the rule names is not a member until it has a course');
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values ('c011ec70-0000-0000-0000-0000000000c8', 'c011ec70-0000-0000-0000-0000000000a7',
        'c011ec70-0000-0000-0000-0000000000d8', 'eight', 'loop', 'open', 'osm');
select is(pg_temp.units('pcol-national-parks', true),
  array['nps:zzcl', 'nps:zznw', 'nps:zzyn'],
  'a newly loaded park joins the collection its rule names');

-- ── The table refuses what the loader's checks would ──
select throws_ok(
  $$ insert into park_collections (slug, title) values ('pcol-no-rule', 'No rule') $$,
  '23514', null,
  'a collection with no rule column set is refused: no row means every park');

select throws_ok(
  $$ insert into park_collections (slug, title, sort_order, rule_agencies)
     values ('pcol-order', 'Out of range', 100001, array['nps']) $$,
  '23514', null,
  'a sort_order past the range the catalogue check allows is refused');

select * from finish();
rollback;
