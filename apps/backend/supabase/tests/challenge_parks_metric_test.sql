-- The `parks` challenge metric and a collection-scoped park challenge
-- (migration 20280130110000, issue #1586 S3, decisions § 2903): a park unit
-- counts once however many of its courses were run, a collection narrows the
-- count to its units, and a DNF or an excluded effort counts for nothing. An
-- admin's exclusion of a counted effort revokes a parks badge and a restore
-- re-awards it (20280130120000, decisions § 2908). A collection retired while its
-- challenges run goes on counting for them and is still hidden everywhere else
-- (20280723100000, decisions § 3510).
--
-- Fixture region US-ZQ is fictional, so no seeded park is in these rules.
--
--   park  nps code  region  courses
--   Q1    zzqa      US-ZQ   c1 open        } one unit, two areas
--   Q2    zzqa      US-ZQ   c2 open        }
--   Q3    zzqc      US-ZQ   c3 seasonal
--   Q4    zzqd      US-ZQ   c4 open
--   Q5    zzqe      US-ZQ   c5 closed
--   Q6    zzqf      US-ZY   c6 open        outside the collection

begin;

select plan(36);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000cd001', 'authenticated', 'authenticated', 'a@cpm.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000cd002', 'authenticated', 'authenticated', 'b@cpm.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000cd003', 'authenticated', 'authenticated', 'admin@cpm.local', '', now(), now());

select tests.confirm_consent();

insert into app_admins (user_id) values ('00000000-0000-0000-0000-0000000cd003');

insert into global_segments (id, name, waypoints, distance_m, is_active)
select ('cd0d9e00-0000-0000-0000-0000000000d' || n)::uuid, 'Parks Metric Course ' || n,
       '[{"lat":35.0,"lng":-79.0},{"lat":35.004,"lng":-79.0}]', 5000, true
from generate_series(1, 6) n;

insert into parks (id, slug, name, agency, nps_park_code, designation, region_code, country_code, timezone)
select ('cd0d9e00-0000-0000-0000-0000000000a' || n)::uuid, 'cpm-q' || n, 'Q' || n || ' National Park', 'nps',
       case n when 2 then 'zzqa' else 'zzq' || chr(96 + n) end, 'national_park',
       case n when 6 then 'US-ZY' else 'US-ZQ' end, 'US', 'America/New_York'
from generate_series(1, 6) n;

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
select ('cd0d9e00-0000-0000-0000-0000000000c' || n)::uuid, ('cd0d9e00-0000-0000-0000-0000000000a' || n)::uuid,
       ('cd0d9e00-0000-0000-0000-0000000000d' || n)::uuid, 'loop', 'loop',
       case n when 3 then 'seasonal' when 5 then 'closed' else 'open' end, 'osm'
from generate_series(1, 6) n;

insert into park_collections (id, slug, title, is_active, rule_agencies, rule_region_codes)
values ('cd0d9e00-0000-0000-0000-0000000000e1', 'cpm-zq-parks', 'ZQ national parks', true, array['nps'], array['US-ZQ']);

-- ── The CHECKs ──
select lives_ok($$
  insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
  values ('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001', 'Three parks', 'parks',
          'individual', 3, now() - interval '30 days', now() + interval '30 days', true) $$,
  'parks is a challenge metric');
select lives_ok($$
  insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public, park_collection_id)
  values ('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd001', 'ZQ parks', 'parks',
          'individual', 3, now() - interval '30 days', now() + interval '30 days', true,
          'cd0d9e00-0000-0000-0000-0000000000e1') $$,
  'a parks challenge takes a collection');
select lives_ok($$
  insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public, park_collection_id)
  values ('cd0d9e00-0000-0000-0000-0000000000f3', '00000000-0000-0000-0000-0000000cd001', 'ZQ courses', 'park_courses',
          'individual', 5, now() - interval '30 days', now() + interval '30 days', true,
          'cd0d9e00-0000-0000-0000-0000000000e1') $$,
  'a park_courses challenge takes a collection');
select throws_ok($$
  insert into challenges (creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public, park_collection_id)
  values ('00000000-0000-0000-0000-0000000cd001', 'Far', 'distance', 'individual', 100000,
          now() - interval '30 days', now() + interval '30 days', true, 'cd0d9e00-0000-0000-0000-0000000000e1') $$,
  '23514', null, 'a collection is refused on a distance challenge');
select lives_ok($$
  insert into challenges (creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public, park_region_code)
  values ('00000000-0000-0000-0000-0000000cd001', 'ZQ by region', 'parks', 'individual', 2,
          now() - interval '30 days', now() + interval '30 days', true, 'US-ZQ') $$,
  'a parks challenge takes a region');

insert into challenge_participants (challenge_id, user_id)
select c, u
from unnest(array['cd0d9e00-0000-0000-0000-0000000000f1', 'cd0d9e00-0000-0000-0000-0000000000f2',
                  'cd0d9e00-0000-0000-0000-0000000000f3']::uuid[]) c,
     unnest(array['00000000-0000-0000-0000-0000000cd001', '00000000-0000-0000-0000-0000000cd002']::uuid[]) u;

create function pg_temp.run_course(p_user uuid, p_n int, p_dnf boolean, p_state text default 'ok')
returns uuid language sql as $$
  with r as (
    insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, is_dnf)
    values (gen_random_uuid(), p_user, now() - make_interval(days => p_n), 5000, 1500, 'app', 'run',
            '{"activity_type":"run"}'::jsonb, true, p_dnf)
    returning id
  ), e as (
    insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
    select ('cd0d9e00-0000-0000-0000-0000000000d' || p_n)::uuid, r.id, p_user, 1500, now() - make_interval(days => p_n), p_state,
           case when p_state = 'ok' then null else 'Fixture exclusion' end
    from r
    returning id
  )
  select id from e;
$$;

create function pg_temp.value(p_challenge uuid, p_user uuid) returns int
language sql as $$
  select private.park_courses_challenge_value(p_challenge, p_user)::int;
$$;

create function pg_temp.board(p_challenge uuid, p_user uuid) returns int
language sql as $$
  select value::int from challenge_leaderboard(p_challenge) where user_id = p_user;
$$;

-- ── One unit, two courses ──
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 1, false);
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 2, false);
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001'), 1,
  'two courses of one unit are one park');
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f3', '00000000-0000-0000-0000-0000000cd001'), 2,
  'and two park courses');
select is(pg_temp.board('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001'), 1,
  'the board agrees with the value');

-- ── Outside the collection, closed, DNF, excluded ──
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 6, false);
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001'), 2,
  'a park in another region counts on an unscoped challenge');
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd001'), 1,
  'and not on one scoped to the collection');
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 5, false);
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 4, true);
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001'), 2,
  'a closed course and a DNF count for nothing');
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 3, false, 'excluded');
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001'), 2,
  'an excluded effort counts for nothing');

-- ── The third unit completes the challenge ──
create temp table cpm_third as
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 4, false) as effort_id;
grant select on cpm_third to authenticated;
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001'), 3,
  'three units');
select recompute_challenge_completion('cd0d9e00-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000cd001');
select is(
  (select final_value::int from challenge_badges
    where challenge_id = 'cd0d9e00-0000-0000-0000-0000000000f1' and user_id = '00000000-0000-0000-0000-0000000cd001'),
  3, 'the goal of three parks is met and the badge records three');
select isnt(
  (select completed_at from challenge_participants
    where challenge_id = 'cd0d9e00-0000-0000-0000-0000000000f1' and user_id = '00000000-0000-0000-0000-0000000cd001'),
  null, 'and the participant row is completed');
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd001'), 2,
  'two units in the collection');

-- ── The ticks and the collection badge read the same count ──
select is(
  (select count(*)::int from private.park_collection_ticks_for('00000000-0000-0000-0000-0000000cd001')
    where collection_id = 'cd0d9e00-0000-0000-0000-0000000000e1'),
  2, 'the collection ticks the same two units');
select is(
  (select string_agg(m.tier, ',' order by m.rank) from achievement_tiers_met('00000000-0000-0000-0000-0000000cd001') m
    where m.badge_key = 'park_collection:cpm-zq-parks'),
  'bronze,silver', 'two of four runnable units is 50 %, the collection badge grades silver');

-- ── The team board counts units across the team ──
select pg_temp.run_course('00000000-0000-0000-0000-0000000cd002', 3, false);
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd002'), 1,
  'a seasonal course ticks its unit for the second runner');
select is(
  (select value::int from challenge_leaderboard('cd0d9e00-0000-0000-0000-0000000000f2', true)),
  3, 'the team board counts three distinct units, not the two plus one');

-- ── An admin's exclusion revokes the parks badge; a restore re-awards it ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000cd003","role":"authenticated"}';
select lives_ok($$ select admin_set_segment_effort_state((select effort_id from cpm_third), 'excluded', 'Fixture exclusion') $$,
  'an admin excludes the third unit''s effort');
select is(
  (select count(*)::int from challenge_badges
    where challenge_id = 'cd0d9e00-0000-0000-0000-0000000000f1' and user_id = '00000000-0000-0000-0000-0000000cd001'),
  0, 'excluding the third unit''s effort revokes the parks badge');
select is(
  (select completed_at from challenge_participants
    where challenge_id = 'cd0d9e00-0000-0000-0000-0000000000f1' and user_id = '00000000-0000-0000-0000-0000000cd001'),
  null, 'and clears completed_at');
select lives_ok($$ select admin_set_segment_effort_state((select effort_id from cpm_third), 'ok', 'Fixture restore') $$,
  'an admin restores it');
select is(
  (select final_value::int from challenge_badges
    where challenge_id = 'cd0d9e00-0000-0000-0000-0000000000f1' and user_id = '00000000-0000-0000-0000-0000000cd001'),
  3, 'restoring it re-awards the parks badge at three');
select isnt(
  (select completed_at from challenge_participants
    where challenge_id = 'cd0d9e00-0000-0000-0000-0000000000f1' and user_id = '00000000-0000-0000-0000-0000000cd001'),
  null, 'and completes the participant row again');
reset role;

-- ── The collection is retired while its challenges run ──
set local "request.jwt.claims" = '';
update park_collections set is_active = false where id = 'cd0d9e00-0000-0000-0000-0000000000e1';
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd001'), 2,
  'a retired collection''s parks still count on the challenge that has it');
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f3', '00000000-0000-0000-0000-0000000cd001'), 3,
  'and its courses do');
select is(pg_temp.board('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd001'), 2,
  'the board is unchanged');
select is(
  (select value::int from challenge_leaderboard('cd0d9e00-0000-0000-0000-0000000000f2', true)),
  3, 'and so is the team board');
select is(
  (select count(*)::int from park_collection_units where collection_id = 'cd0d9e00-0000-0000-0000-0000000000e1'),
  0, 'a retired collection lists no parks');
select is(
  (select count(*)::int from private.park_collection_ticks_for('00000000-0000-0000-0000-0000000cd001')
    where collection_id = 'cd0d9e00-0000-0000-0000-0000000000e1'),
  0, 'and has no ticks');

set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000cd001","role":"authenticated"}';
set local role authenticated;
select is(
  (select count(*)::int from private.park_collection_courses_in(array['cd0d9e00-0000-0000-0000-0000000000e1']::uuid[])),
  0, 'a client asking for a retired collection''s courses is given none');
reset role;
set local "request.jwt.claims" = '';

select pg_temp.run_course('00000000-0000-0000-0000-0000000cd001', 3, false);
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd001'), 3,
  'a run made after the collection was retired counts');
select is(pg_temp.value('cd0d9e00-0000-0000-0000-0000000000f3', '00000000-0000-0000-0000-0000000cd001'), 4,
  'on the course challenge too, and the course outside the collection still does not');
select recompute_challenge_completion('cd0d9e00-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000cd001');
select is(
  (select final_value::int from challenge_badges
    where challenge_id = 'cd0d9e00-0000-0000-0000-0000000000f2' and user_id = '00000000-0000-0000-0000-0000000cd001'),
  3, 'and completes the challenge');

select * from finish();
rollback;
