-- Pins 20280614100000 and 20280616100000: park_course_group_runs, the read
-- behind the group runs a park page and a course page list (decisions § 3339
-- and § 3365,
-- docs/features/park_courses.md § Group runs on a course).
--
--   * a posted run is not returned to a runner its host blocked, nor to a
--     runner who blocked its host;
--   * an unblocked runner, a signed-out caller and the host still get it;
--   * a club event the host wrote is the club's listing and is returned to
--     both blocked runners;
--   * with posted runs turned off, the posted run leaves for everyone and the
--     club event stays;
--   * a members-only event is the events policy's answer: not returned to a
--     runner outside the club or to a signed-out caller;
--   * the candidates are what can still be ahead: a one-off already run and a
--     series past its until-date are not returned, and another course's run
--     is not;
--   * order and cut are by the next occurrence: a one-off tomorrow comes
--     before 100 series that started years ago, a called-off next occurrence
--     moves its series back, and a series with no occurrence left (count used
--     up, or every remaining one called off) is not returned; a series with no
--     timezone is never dropped, and one that has ended comes last;
--   * the function is SECURITY INVOKER and capped at 100 rows, the bound the
--     clients' follow-up in-filter leans on.
--
-- Everything sits in the Southern Ocean (-63, -130), far from seed data and
-- the other suites.

begin;
select plan(30);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('9c6a0000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'host@pcgr.local', '', now(), now()),
  ('9c6a0000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'blocked@pcgr.local', '', now(), now()),
  ('9c6a0000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'blocker@pcgr.local', '', now(), now()),
  ('9c6a0000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'other@pcgr.local', '', now(), now())
on conflict (id) do nothing;

insert into user_profiles (id, display_name) values
  ('9c6a0000-0000-0000-0000-000000000001', 'Hana Host'),
  ('9c6a0000-0000-0000-0000-000000000002', 'Bo Blocked'),
  ('9c6a0000-0000-0000-0000-000000000003', 'Kit Blocker'),
  ('9c6a0000-0000-0000-0000-000000000004', 'Oli Other')
on conflict (id) do update set display_name = excluded.display_name;

insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

insert into global_segments (id, name, waypoints, distance_m, is_active) values
  ('9c6a3333-0000-0000-0000-000000000001', 'Group Run Lake Loop',
   '[{"lat":-63.0,"lng":-130.0},{"lat":-63.004,"lng":-130.0}]', 5000, true),
  ('9c6a3333-0000-0000-0000-000000000002', 'Group Run Ridge Loop',
   '[{"lat":-63.0,"lng":-130.0},{"lat":-63.004,"lng":-130.0}]', 8000, true);

insert into parks (id, slug, name, agency, kind, region_code, country_code, timezone, is_active) values
  ('9c6a4444-0000-0000-0000-000000000001', 'pcgr-park', 'Group Run Park', 'state', 'park', 'US-ZD', 'US', 'UTC', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source) values
  ('9c6a5555-0000-0000-0000-000000000001', '9c6a4444-0000-0000-0000-000000000001',
   '9c6a3333-0000-0000-0000-000000000001', 'lake-loop', 'loop', 'open', 'osm'),
  ('9c6a5555-0000-0000-0000-000000000002', '9c6a4444-0000-0000-0000-000000000001',
   '9c6a3333-0000-0000-0000-000000000002', 'ridge-loop', 'loop', 'open', 'osm');

-- The host also owns an ordinary club. On the lake loop it has a public
-- event, a members-only one, a one-off already run and a series that ended;
-- on the ridge loop, one public event.
insert into clubs (id, owner_id, name, slug, is_public, location_point) values
  ('9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001', 'Lake Loopers', 'pcgr-lake-loopers', true,
   ST_SetSRID(ST_MakePoint(-130.00, -63.02), 4326)::geography);

insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public,
                    recurrence_freq, recurrence_until, park_course_id) values
  ('9c6a2222-0000-0000-0000-000000000001', '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
   'Loopers lake lap', 'run', now() + interval '2 days', 'UTC', true, null, null,
   '9c6a5555-0000-0000-0000-000000000001'),
  ('9c6a2222-0000-0000-0000-000000000002', '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
   'Loopers members lap', 'run', now() + interval '3 days', 'UTC', false, null, null,
   '9c6a5555-0000-0000-0000-000000000001'),
  ('9c6a2222-0000-0000-0000-000000000003', '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
   'Loopers last week', 'run', now() - interval '7 days', 'UTC', true, null, null,
   '9c6a5555-0000-0000-0000-000000000001'),
  ('9c6a2222-0000-0000-0000-000000000004', '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
   'Loopers autumn series', 'run', now() - interval '60 days', 'UTC', true, 'weekly', now() - interval '10 days',
   '9c6a5555-0000-0000-0000-000000000001'),
  ('9c6a2222-0000-0000-0000-000000000005', '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
   'Loopers ridge lap', 'run', now() + interval '4 days', 'UTC', true, null, null,
   '9c6a5555-0000-0000-0000-000000000002');

create temporary table pcgr (k text primary key, id uuid);
grant all on pcgr to anon, authenticated, service_role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000001","role":"authenticated"}';
insert into pcgr (k, id)
select 'run', post_group_run('Lake dawn run', 'SA', '07:00', 'weekly', 'UTC',
                             'Lake car park', -63.00, -130.00, true);
reset role;

update events set park_course_id = '9c6a5555-0000-0000-0000-000000000001'
 where id = (select id from pcgr where k = 'run');

-- The host blocks one runner; another runner blocks the host.
insert into user_blocks (blocker_id, blocked_id) values
  ('9c6a0000-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000002'),
  ('9c6a0000-0000-0000-0000-000000000003', '9c6a0000-0000-0000-0000-000000000001');

-- ── The function's own shape ─────────────────────────────────────────────────

select is(
  (select prosecdef from pg_proc where oid = 'public.park_course_group_runs(uuid[])'::regprocedure),
  false, 'park_course_group_runs is SECURITY INVOKER: the events and clubs policies decide what a caller reads');
select matches(
  pg_get_functiondef('public.park_course_group_runs(uuid[])'::regprocedure),
  'limit 100;', 'park_course_group_runs returns at most 100 rows, the bound the clients'' in-filter leans on');

-- ── A runner the host blocked ────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  0, 'a posted run is not returned to a runner its host blocked');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000001'),
  1, 'a runner the host blocked still gets the host''s club event');
reset role;

-- ── A runner who blocked the host ────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000003","role":"authenticated"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  0, 'a posted run is not returned to a runner who blocked its host');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000001'),
  1, 'a runner who blocked the host still gets the host''s club event');
reset role;

-- ── An unblocked runner ──────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000004","role":"authenticated"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  1, 'a posted run is returned to an unblocked runner');
select is(
  (select clubs from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000001'),
  jsonb_build_object('name', 'Lake Loopers', 'slug', 'pcgr-lake-loopers', 'kind', 'club'),
  'a club event carries its club as {name, slug, kind}');
select is(
  (select clubs->>'kind' from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  'host', 'a posted run carries its host club''s kind');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000002'),
  0, 'a members-only event is not returned to a runner outside the club');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id in ('9c6a2222-0000-0000-0000-000000000003', '9c6a2222-0000-0000-0000-000000000004')),
  0, 'a one-off already run and a series past its until-date are not candidates');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000005'),
  0, 'another course''s run is left out of this course''s list');
select is(
  (select array_agg(park_course_id order by park_course_id)
     from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001',
                                       '9c6a5555-0000-0000-0000-000000000002']::uuid[])
    where id in ('9c6a2222-0000-0000-0000-000000000001', '9c6a2222-0000-0000-0000-000000000005')),
  array['9c6a5555-0000-0000-0000-000000000001', '9c6a5555-0000-0000-0000-000000000002']::uuid[],
  'a park''s courses are read in one call, each row naming its course');
reset role;

-- ── A signed-out caller ──────────────────────────────────────────────────────

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  1, 'a posted run is returned to a signed-out caller');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000001'),
  1, 'a club event is returned to a signed-out caller');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000002'),
  0, 'a members-only event is not returned to a signed-out caller');
reset role;

-- ── The host ─────────────────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000001","role":"authenticated"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  1, 'the host gets their own posted run: nobody blocks themselves');
reset role;

-- ── Posted runs turned off ───────────────────────────────────────────────────

update private.feature_flags set enabled = false where name = 'clubless_group_runs';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000004","role":"authenticated"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  0, 'with posted runs off, a posted run is not returned to an unblocked runner');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000001'),
  1, 'with posted runs off, a club event is still returned');
reset role;

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000001']::uuid[])
    where id = (select id from pcgr where k = 'run')),
  0, 'with posted runs off, a posted run is not returned to a signed-out caller');
select is(
  (select count(*)::int from park_course_group_runs(null)),
  0, 'no course ids returns no rows');
reset role;

-- ── Ordered by, and cut on, the next occurrence ──────────────────────────────
--
-- All on the ridge loop, which so far has one one-off in 4 days. No series
-- starts a multiple of 7 days from now, so none has an occurrence at this very
-- second. The comment on each row is its next occurrence.

set local timezone to 'UTC';
update private.feature_flags set enabled = true where name = 'clubless_group_runs';

insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public,
                    recurrence_freq, recurrence_count, park_course_id)
select v.id::uuid, '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
       v.title, 'run', date_trunc('second', now()) + v.start_in, v.timezone, true,
       v.freq, v.occurrences, '9c6a5555-0000-0000-0000-000000000002'
  from (values
    ('9c6a2222-0000-0000-0000-000000000011', 'Count used up', interval '-15 days', 'UTC', 'weekly', 3),             -- none
    ('9c6a2222-0000-0000-0000-000000000012', 'One left of its count', interval '-15 days', 'UTC', 'weekly', 4),     -- 6 days
    ('9c6a2222-0000-0000-0000-000000000013', 'Started years ago', interval '-2095 days', 'UTC', 'weekly', null),    -- 5 days
    ('9c6a2222-0000-0000-0000-000000000014', 'Next one called off', interval '-6 days', 'UTC', 'weekly', null),     -- 8 days
    ('9c6a2222-0000-0000-0000-000000000015', 'Last one called off', interval '-15 days', 'UTC', 'weekly', 4),       -- none
    ('9c6a2222-0000-0000-0000-000000000016', 'One-off called off', interval '2 days', 'UTC', null, null),           -- none
    ('9c6a2222-0000-0000-0000-000000000017', 'No timezone', interval '-4 days', null, 'weekly', null),              -- 3 days
    ('9c6a2222-0000-0000-0000-000000000018', 'No timezone, count used up', interval '-29 days', null, 'weekly', 2)  -- none
  ) as v(id, title, start_in, timezone, freq, occurrences);

insert into event_exceptions (event_id, instance_start, cancelled_by)
select e.id, e.starts_at + v.after_start, '9c6a0000-0000-0000-0000-000000000001'
  from (values
    ('9c6a2222-0000-0000-0000-000000000014', interval '7 days'),
    ('9c6a2222-0000-0000-0000-000000000015', interval '21 days'),
    ('9c6a2222-0000-0000-0000-000000000016', interval '0 days')
  ) as v(id, after_start)
  join events e on e.id = v.id::uuid;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000004","role":"authenticated"}';
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000011'),
  0, 'a series that has used up its recurrence_count is left out');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000015'),
  0, 'a series whose only remaining occurrence is called off is left out');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000016'),
  0, 'a one-off that is called off is left out');
select is(
  (select array_agg(r.id order by r.n)
     from (select id, row_number() over () as n from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[])) r),
  array[
    '9c6a2222-0000-0000-0000-000000000017',
    '9c6a2222-0000-0000-0000-000000000005',
    '9c6a2222-0000-0000-0000-000000000013',
    '9c6a2222-0000-0000-0000-000000000012',
    '9c6a2222-0000-0000-0000-000000000014',
    '9c6a2222-0000-0000-0000-000000000018'
  ]::uuid[],
  'runs come back by next occurrence, not first start: a called-off one moves its series back, and an ended series with no timezone comes last');
reset role;

-- A hundred series that started years ago, each next on in 3 days, then a club
-- one-off tomorrow and a posted run in 12 hours.
insert into events (club_id, author_id, title, category, starts_at, timezone, is_public,
                    recurrence_freq, park_course_id)
select '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
       'Old series ' || n, 'run', date_trunc('second', now()) - interval '2097 days', 'UTC', true,
       'weekly', '9c6a5555-0000-0000-0000-000000000002'
  from generate_series(1, 100) n;

insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public,
                    meet_label, meet_lat, meet_lng, park_course_id)
values
  ('9c6a2222-0000-0000-0000-000000000021', '9c6a1111-0000-0000-0000-000000000001', '9c6a0000-0000-0000-0000-000000000001',
   'Ridge one-off tomorrow', 'run', now() + interval '1 day', 'UTC', true, null, null, null,
   '9c6a5555-0000-0000-0000-000000000002'),
  ('9c6a2222-0000-0000-0000-000000000022', (select club_id from events where id = (select id from pcgr where k = 'run')),
   '9c6a0000-0000-0000-0000-000000000001',
   'Ridge posted run', 'run', now() + interval '12 hours', 'UTC', true, 'Ridge car park', -63.00, -130.00,
   '9c6a5555-0000-0000-0000-000000000002');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000004","role":"authenticated"}';
select is(
  (select array_agg(r.id order by r.n)
     from (select id, row_number() over () as n from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[])) r
    where r.n <= 2),
  array['9c6a2222-0000-0000-0000-000000000022', '9c6a2222-0000-0000-0000-000000000021']::uuid[],
  'new one-offs come before 100 series that started years ago');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[])),
  100, 'a crowded course returns 100 rows');
select is(
  (select count(*)::int from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[])
    where id = '9c6a2222-0000-0000-0000-000000000005'),
  0, 'the runs the cap leaves out are the ones furthest ahead');
reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select id from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[]) limit 1),
  '9c6a2222-0000-0000-0000-000000000021'::uuid, 'on a crowded course, a runner the host blocked gets the club one-off first, not the posted run');
reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"9c6a0000-0000-0000-0000-000000000003","role":"authenticated"}';
select is(
  (select id from park_course_group_runs(array['9c6a5555-0000-0000-0000-000000000002']::uuid[]) limit 1),
  '9c6a2222-0000-0000-0000-000000000021'::uuid, 'on a crowded course, a runner who blocked the host gets the club one-off first, not the posted run');
reset role;

select * from finish();
rollback;
