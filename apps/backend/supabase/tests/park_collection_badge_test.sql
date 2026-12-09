-- The park_collection badge family (migration 20280129100000, issue #1586 S2,
-- decisions § 2900): percent of a collection's runnable units ticked, graded
-- 25 / 50 / 75 / 100, floor of three runnable units, named by collection.
--
-- Fixture region US-ZQ is fictional, so no seeded park is in these rules.
--
--   park  agency  nps code  designation    courses
--   Q1    nps     zzqa      national_park  c1 open
--   Q2    nps     zzqb      national_park  c2 open
--   Q3    nps     zzqc      national_park  c3 seasonal
--   Q4    nps     zzqd      national_park  c4 open
--   Q5    nps     zzqe      national_park  c5 closed (in the collection, not in the total)
--
--   KQ   nps + US-ZQ            Q1..Q5: four runnable units
--   KS   slugs Q1, Q2           two units: under the floor
--   KR   US-ZQ, retired         awards nothing

begin;

select plan(16);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000cb001', 'authenticated', 'authenticated', 'a@pcb.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000cb002', 'authenticated', 'authenticated', 'b@pcb.local', '', now(), now());

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
select ('cb0d9e00-0000-0000-0000-0000000000d' || n)::uuid, 'Collection Badge Course ' || n,
       '[{"lat":35.0,"lng":-79.0},{"lat":35.004,"lng":-79.0}]', 5000, true
from generate_series(1, 6) n;

insert into parks (id, slug, name, agency, nps_park_code, designation, region_code, country_code, timezone)
select ('cb0d9e00-0000-0000-0000-0000000000a' || n)::uuid, 'pcb-q' || n, 'Q' || n || ' National Park', 'nps',
       'zzq' || chr(96 + n), 'national_park', 'US-ZQ', 'US', 'America/New_York'
from generate_series(1, 5) n;

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
select ('cb0d9e00-0000-0000-0000-0000000000c' || n)::uuid, ('cb0d9e00-0000-0000-0000-0000000000a' || n)::uuid,
       ('cb0d9e00-0000-0000-0000-0000000000d' || n)::uuid, 'loop', 'loop',
       case n when 3 then 'seasonal' when 5 then 'closed' else 'open' end, 'osm'
from generate_series(1, 5) n;

insert into park_collections (id, slug, title, is_active, rule_agencies, rule_region_codes, rule_park_slugs)
values
  ('cb0d9e00-0000-0000-0000-0000000000e1', 'pcb-zq-parks', 'ZQ national parks', true, array['nps'], array['US-ZQ'], null),
  ('cb0d9e00-0000-0000-0000-0000000000e2', 'pcb-two', 'Two parks', true, null, null, array['pcb-q1', 'pcb-q2']),
  ('cb0d9e00-0000-0000-0000-0000000000e3', 'pcb-retired', 'Retired', false, null, array['US-ZQ'], null);

create function pg_temp.tiers(p_user uuid, p_slug text) returns text
language sql as $$
  select coalesce(string_agg(m.tier || ' ' || round(m.value_num)::text, ', ' order by m.rank), '')
    from achievement_tiers_met(p_user) m
   where m.badge_key = 'park_collection:' || p_slug;
$$;

create function pg_temp.held(p_user uuid, p_slug text) returns text
language sql as $$
  select coalesce(string_agg(a.tier, ', ' order by array_position(array['bronze','silver','gold','platinum'], a.tier)), '')
    from achievements a
   where a.user_id = p_user and a.badge_key = 'park_collection:' || p_slug;
$$;

create function pg_temp.run_course(p_user uuid, p_n int, p_at timestamptz, p_activity text, p_dnf boolean)
returns void language sql as $$
  with r as (
    insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, is_dnf)
    values (gen_random_uuid(), p_user, p_at, 5000, 1500, 'app', p_activity,
            jsonb_build_object('activity_type', p_activity), true, p_dnf)
    returning id
  )
  insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state)
  select ('cb0d9e00-0000-0000-0000-0000000000d' || p_n)::uuid, r.id, p_user, 1500, p_at, 'ok' from r;
$$;

-- ── Nothing ticked ──
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), '',
  'no effort, no tier');

-- ── One unit of four: 25 % ──
select pg_temp.run_course('00000000-0000-0000-0000-0000000cb001', 1, '2027-04-01T12:00:00Z', 'run', false);
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), 'bronze 25',
  'one of four runnable units is 25 %, bronze');
select is(
  (select source_id from achievement_tiers_met('00000000-0000-0000-0000-0000000cb001')
    where badge_key = 'park_collection:pcb-zq-parks' and tier = 'bronze'),
  'cb0d9e00-0000-0000-0000-0000000000e1'::uuid,
  'the award names the collection in source_id');
select is(pg_temp.held('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), 'bronze',
  'the effort trigger awarded bronze');

-- ── The closed-only park is in the collection but not in the total ──
select is(
  (select count(*)::int from park_collection_units where collection_slug = 'pcb-zq-parks'), 5,
  'five parks are members');
select is(
  (select count(*)::int from park_collection_units where collection_slug = 'pcb-zq-parks' and has_open_course), 4,
  'four of them can be run');

-- ── Two, three, four units ──
select pg_temp.run_course('00000000-0000-0000-0000-0000000cb001', 2, '2027-04-02T12:00:00Z', 'run', false);
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), 'bronze 50, silver 50',
  'two of four is 50 %, silver');
select pg_temp.run_course('00000000-0000-0000-0000-0000000cb001', 3, '2027-04-03T12:00:00Z', 'run', false);
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), 'bronze 75, silver 75, gold 75',
  'a seasonal course ticks its unit: three of four is 75 %, gold');
select pg_temp.run_course('00000000-0000-0000-0000-0000000cb001', 4, '2027-04-04T12:00:00Z', 'run', false);
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'),
  'bronze 100, silver 100, gold 100, platinum 100',
  'every runnable unit ticked is 100 %, platinum');
select is(pg_temp.held('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), 'bronze, silver, gold, platinum',
  'each tier was awarded as it was reached');

-- ── Under the floor and retired ──
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-two'), '',
  'a collection with two runnable units grades nothing, even at 100 %');
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-retired'), '',
  'a retired collection grades nothing');

-- ── A park loaded later lowers the percent and takes nothing back ──
insert into parks (id, slug, name, agency, nps_park_code, designation, region_code, country_code, timezone)
values ('cb0d9e00-0000-0000-0000-0000000000a6', 'pcb-q6', 'Q6 National Park', 'nps', 'zzqf', 'national_park',
        'US-ZQ', 'US', 'America/New_York');
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values ('cb0d9e00-0000-0000-0000-0000000000c6', 'cb0d9e00-0000-0000-0000-0000000000a6',
        'cb0d9e00-0000-0000-0000-0000000000d6', 'loop', 'loop', 'open', 'osm');
select is(pg_temp.tiers('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), 'bronze 80, silver 80, gold 80',
  'a sixth park makes four of five, 80 %');
select is(pg_temp.held('00000000-0000-0000-0000-0000000cb001', 'pcb-zq-parks'), 'bronze, silver, gold, platinum',
  'platinum stays held');

-- ── A DNF ticks nothing, and a collection added later awards on insert ──
select pg_temp.run_course('00000000-0000-0000-0000-0000000cb002', 1, '2027-04-05T12:00:00Z', 'run', true);
select pg_temp.run_course('00000000-0000-0000-0000-0000000cb002', 2, '2027-04-06T12:00:00Z', 'run', false);
insert into park_collections (id, slug, title, is_active, rule_agencies, rule_region_codes)
values ('cb0d9e00-0000-0000-0000-0000000000e4', 'pcb-late', 'Late', true, array['nps'], array['US-ZQ']);
select is(pg_temp.held('00000000-0000-0000-0000-0000000cb002', 'pcb-late'), '',
  'one of five with a DNF on another is 20 %, under bronze');
select is(pg_temp.held('00000000-0000-0000-0000-0000000cb001', 'pcb-late'), 'gold',
  'a collection inserted after the runs is awarded by its own trigger, the top tier only as the awarder does');

select * from finish();
rollback;
