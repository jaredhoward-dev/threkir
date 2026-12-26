-- A park course time counts on a board only for a run that chose the course
-- (issue #1661, decisions § 3095, migration 20280225100000).
--
-- One park, October 2026, America/New_York:
--   S1  course C1, with its route RT; the group run EV names C1
--   S2  a plain catalogue segment, no park course
--   S3  course C3, closed after X's time on it was written
--
--   O   r1  a plain run over S1 and S2          -> S1 unclaimed, S2 ok
--       r2  a run that follows RT                -> S1 ok
--   G   r3  no route; going to EV, in its window -> S1 ok
--       r4  no route; going to EV, another day   -> S1 unclaimed
--       r6  a stored unclaimed time, run deleted
--   X   r5  a plain run over S1                  -> S1 unclaimed, claimed last
--       r8  no route; started an hour before EV  -> S1 ok, by the time's own start
--   Y   r7  an ok time from before the rule      -> stays ok through a re-score

begin;

select plan(54);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000030950001', 'authenticated', 'authenticated', 'o@unclaimed.local', '', now(), now()),
  ('00000000-0000-0000-0000-000030950002', 'authenticated', 'authenticated', 'x@unclaimed.local', '', now(), now()),
  ('00000000-0000-0000-0000-000030950003', 'authenticated', 'authenticated', 'g@unclaimed.local', '', now(), now()),
  ('00000000-0000-0000-0000-000030950004', 'authenticated', 'authenticated', 'y@unclaimed.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-000030950001', 'Unclaimed Owner'),
  ('00000000-0000-0000-0000-000030950002', 'Unclaimed Other'),
  ('00000000-0000-0000-0000-000030950003', 'Unclaimed Group'),
  ('00000000-0000-0000-0000-000030950004', 'Unclaimed Legacy')
on conflict (id) do update set display_name = excluded.display_name;

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('c1a10000-0000-0000-0000-0000000000d1', 'Unclaimed Loop',
   '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true),
  ('c1a10000-0000-0000-0000-0000000000d2', 'Unclaimed Spur',
   '[{"lat":37.31,"lng":-77.3},{"lat":37.314,"lng":-77.3}]', 450, true),
  ('c1a10000-0000-0000-0000-0000000000d3', 'Unclaimed Closed Loop',
   '[{"lat":37.32,"lng":-77.3},{"lat":37.324,"lng":-77.3}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('c1a10000-0000-0000-0000-0000000000a1', 'unclaimed-state-park', 'Unclaimed State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values ('c1a10000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-000030950004', 'Unclaimed Loop',
        '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, route_id)
values
  ('c1a10000-0000-0000-0000-0000000000c1', 'c1a10000-0000-0000-0000-0000000000a1',
   'c1a10000-0000-0000-0000-0000000000d1', 'unclaimed-loop', 'loop', 'osm',
   'c1a10000-0000-0000-0000-0000000000f1'),
  ('c1a10000-0000-0000-0000-0000000000c3', 'c1a10000-0000-0000-0000-0000000000a1',
   'c1a10000-0000-0000-0000-0000000000d3', 'unclaimed-closed-loop', 'loop', 'osm', null);

insert into clubs (id, owner_id, name, slug, is_public, join_policy)
values ('c1a10000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000030950004',
        'Unclaimed Club', 'unclaimed-club-3095', true, 'open');

insert into events (id, club_id, title, starts_at, author_id, park_course_id)
values ('c1a10000-0000-0000-0000-0000000000e1', 'c1a10000-0000-0000-0000-0000000000b1',
        'Saturday loop', '2026-10-17T13:00:00Z', '00000000-0000-0000-0000-000030950004',
        'c1a10000-0000-0000-0000-0000000000c1');

insert into event_attendees (event_id, user_id, instance_start, status)
values ('c1a10000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-000030950003',
        '2026-10-17T13:00:00Z', 'going');

create temp table uc_runs (k text, user_id uuid, started_at timestamptz, route_id uuid);
insert into uc_runs values
  ('1', '00000000-0000-0000-0000-000030950001', '2026-10-15T14:00:00Z', null),
  ('2', '00000000-0000-0000-0000-000030950001', '2026-10-16T14:00:00Z', 'c1a10000-0000-0000-0000-0000000000f1'),
  ('3', '00000000-0000-0000-0000-000030950003', '2026-10-17T13:00:00Z', null),
  ('4', '00000000-0000-0000-0000-000030950003', '2026-10-19T13:00:00Z', null),
  ('5', '00000000-0000-0000-0000-000030950002', '2026-10-20T14:00:00Z', null),
  ('6', '00000000-0000-0000-0000-000030950003', '2026-10-21T14:00:00Z', null),
  ('7', '00000000-0000-0000-0000-000030950004', '2026-10-22T14:00:00Z', null),
  ('8', '00000000-0000-0000-0000-000030950003', '2026-10-17T12:00:00Z', null);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, is_public, route_id)
select ('c1a20000-0000-0000-0000-00000000000' || k)::uuid, user_id, started_at, 5000, 1200, 'app', 'run',
       user_id::text || '/c1a20000-0000-0000-0000-00000000000' || k || '.json.gz', true, route_id
  from uc_runs;

insert into storage.objects (bucket_id, name, version)
select 'runs', user_id::text || '/c1a20000-0000-0000-0000-00000000000' || k || '.json.gz', 'v1'
  from uc_runs;

-- Y's time from before the rule, and G's stored unclaimed time on r6.
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
values ('c1a10000-0000-0000-0000-0000000000d1', 'c1a20000-0000-0000-0000-000000000007',
        '00000000-0000-0000-0000-000030950004', 300, '2026-10-22T14:05:00Z');

select lives_ok(
  $$ insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state)
     values ('c1a10000-0000-0000-0000-0000000000d1', 'c1a20000-0000-0000-0000-000000000006',
             '00000000-0000-0000-0000-000030950003', 280, '2026-10-21T14:05:00Z', 'unclaimed'),
            ('c1a10000-0000-0000-0000-0000000000d3', 'c1a20000-0000-0000-0000-000000000005',
             '00000000-0000-0000-0000-000030950002', 290, '2026-10-20T14:20:00Z', 'unclaimed') $$,
  'the state CHECKs accept unclaimed with no reason'
);

update park_courses set status = 'closed', status_note = 'Closed for the test.'
 where id = 'c1a10000-0000-0000-0000-0000000000c3';

create function pg_temp.uc_score(p_k text, p_segments uuid[], p_time numeric, p_started timestamptz)
returns text language sql as $$
  select record_segment_match(
    ('c1a20000-0000-0000-0000-00000000000' || p_k)::uuid, 'v1', 37.2, -77.4, 37.4, -77.2,
    array['c1a10000-0000-0000-0000-0000000000d1', 'c1a10000-0000-0000-0000-0000000000d2']::uuid[],
    coalesce((select jsonb_agg(jsonb_build_object(
        'global_segment_id', s, 'time_seconds', p_time, 'started_at', p_started, 'matched_by', 'gate'))
      from unnest(p_segments) s), '[]'::jsonb))
$$;

create function pg_temp.uc_state(p_k text, p_segment text) returns text
language sql stable as $$
  select e.state from global_segment_efforts e
   where e.run_id = ('c1a20000-0000-0000-0000-00000000000' || p_k)::uuid
     and e.global_segment_id = ('c1a10000-0000-0000-0000-0000000000d' || p_segment)::uuid
$$;

-- Every write runs in a statement of its own, before the assertion that
-- reads it: a read in the writing statement sees that statement's snapshot,
-- from before the write.
create temp table uc_out (n int primary key, v text);

-- ── The matcher's write ──

-- 2.
select is(
  pg_temp.uc_score('1', array['c1a10000-0000-0000-0000-0000000000d1', 'c1a10000-0000-0000-0000-0000000000d2']::uuid[],
                   200, '2026-10-15T14:05:00Z'),
  'recorded', 'a plain run over a course and a plain segment is recorded'
);

-- 3.
select is(pg_temp.uc_state('1', '1'), 'unclaimed',
  'a run that did not choose the course gets an unclaimed time on it');

-- 4.
select is(pg_temp.uc_state('1', '2'), 'ok',
  'a catalogue segment that is no park course is timed ok as before');

-- 5.
insert into uc_out
select 5, pg_temp.uc_score('2', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 210, '2026-10-16T14:05:00Z');
select is(
  (select v from uc_out where n = 5) || ':' || pg_temp.uc_state('2', '1'),
  'recorded:ok', 'a run that follows the course''s route is timed ok');

-- 6.
insert into uc_out
select 6, pg_temp.uc_score('3', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 220, '2026-10-17T13:05:00Z');
select is(
  (select v from uc_out where n = 6) || ':' || pg_temp.uc_state('3', '1'),
  'recorded:ok', 'a going attendee''s time in the group run''s window is timed ok');

-- 7.
insert into uc_out
select 7, pg_temp.uc_score('4', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 230, '2026-10-19T13:05:00Z');
select is(
  (select v from uc_out where n = 7) || ':' || pg_temp.uc_state('4', '1'),
  'recorded:unclaimed', 'the same attendee''s time outside the window is unclaimed');

-- 8.
insert into uc_out
select 8, pg_temp.uc_score('5', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 240, '2026-10-20T14:05:00Z');
select is(
  (select v from uc_out where n = 8) || ':' || pg_temp.uc_state('5', '1'),
  'recorded:unclaimed', 'another runner''s plain run is unclaimed too');

-- 9.
insert into uc_out
select 9, pg_temp.uc_score('7', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 295, '2026-10-22T14:05:00Z');
select is(
  (select v from uc_out where n = 9) || ':' || pg_temp.uc_state('7', '1') || ':'
    || (select time_seconds::text from global_segment_efforts
         where run_id = 'c1a20000-0000-0000-0000-000000000007'
           and global_segment_id = 'c1a10000-0000-0000-0000-0000000000d1'),
  'recorded:ok:295', 'a re-score keeps an ok time from before the rule ok');

-- 10.
insert into uc_out
select 10, pg_temp.uc_score('1', array['c1a10000-0000-0000-0000-0000000000d1', 'c1a10000-0000-0000-0000-0000000000d2']::uuid[],
                            205, '2026-10-15T14:05:00Z');
select is(
  (select v from uc_out where n = 10) || ':' || pg_temp.uc_state('1', '1') || ':'
    || (select time_seconds::text from global_segment_efforts
         where run_id = 'c1a20000-0000-0000-0000-000000000001'
           and global_segment_id = 'c1a10000-0000-0000-0000-0000000000d1'),
  'recorded:unclaimed:205', 'a re-score keeps unclaimed and takes the new time');

-- 11.
insert into uc_out
select 11, pg_temp.uc_score('4', '{}'::uuid[], 0, '2026-10-19T13:05:00Z');
select is(
  (select v from uc_out where n = 11) || ':'
    || (select count(*)::text from global_segment_efforts
         where run_id = 'c1a20000-0000-0000-0000-000000000004'),
  'recorded:0', 'a re-score that no longer times the course removes the unclaimed time');

-- 12.
select is(
  (select count(*)::int
     from private.segment_effort_state_log l
     join global_segment_efforts e on e.id = l.effort_id
    where e.run_id::text like 'c1a20000-%'),
  0, 'an unclaimed time is no decision: the state log holds nothing for it');

-- ── Boards ──

-- 13.
select is(
  private.effort_counts_on_boards('c1a20000-0000-0000-0000-000000000001', 'unclaimed'),
  false, 'effort_counts_on_boards refuses unclaimed');

-- 14.
select is(
  private.effort_counts_on_boards('c1a20000-0000-0000-0000-000000000002', 'ok'),
  true, 'and still counts ok on the same kind of run');

-- 15.
select results_eq(
  $$ select right(e.run_id::text, 1)
       from global_segment_efforts e
      where e.global_segment_id = 'c1a10000-0000-0000-0000-0000000000d1'
        and private.effort_counts_on_boards(e.run_id, e.state)
      order by 1 $$,
  $$ values ('2'), ('3'), ('7') $$,
  'only the chosen runs and the earlier ok time count on the course''s boards');

-- ── Attempts ──

-- 16.
insert into uc_out
select 16, record_park_course_attempts('c1a20000-0000-0000-0000-000000000001', 'v1', 4,
    '[{"park_course_id":"c1a10000-0000-0000-0000-0000000000c1","outcome":"stopped_short","progress_m":100,"course_m":450,"missed_checkpoint":null,"checkpoint_count":0}]'::jsonb);
select is(
  (select v from uc_out where n = 16) || ':'
    || (select count(*)::text from park_course_attempts
         where run_id = 'c1a20000-0000-0000-0000-000000000001'),
  'recorded:0', 'a run that did not choose the course keeps no attempt on it');

-- 17.
select is(
  (select courses_scored_at is not null from run_track_extents
    where run_id = 'c1a20000-0000-0000-0000-000000000001'),
  true, 'and the pass is still stamped as finished');

-- 18.
insert into uc_out
select 18, record_park_course_attempts('c1a20000-0000-0000-0000-000000000002', 'v1', 4,
    '[{"park_course_id":"c1a10000-0000-0000-0000-0000000000c1","outcome":"stopped_short","progress_m":100,"course_m":450,"missed_checkpoint":null,"checkpoint_count":0}]'::jsonb);
select is(
  (select v from uc_out where n = 18) || ':'
    || (select count(*)::text from park_course_attempts
         where run_id = 'c1a20000-0000-0000-0000-000000000002'),
  'recorded:1', 'a run that follows the course''s route keeps its attempt');

-- ── Add to board ──

-- 19.
select ok(
  not has_function_privilege('anon', 'public.claim_park_course_effort(uuid)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.claim_park_course_effort(uuid)', 'EXECUTE'),
  'claim_park_course_effort is for signed-in callers only');

create temp table uc_ids as
  select right(e.run_id::text, 1) as k, right(e.global_segment_id::text, 1) as s, e.id
    from global_segment_efforts e
   where e.run_id::text like 'c1a20000-%';
grant select on uc_ids to authenticated;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-000030950001","role":"authenticated"}';

-- 20.
select throws_ok(
  $$ select claim_park_course_effort((select id from uc_ids where k = '5' and s = '1')) $$,
  'P0002', null, 'the owner of another run cannot claim someone else''s time');

-- 21.
select throws_ok(
  $$ select claim_park_course_effort((select id from uc_ids where k = '2' and s = '1')) $$,
  'P0002', null, 'a time that is already ok cannot be claimed');

-- 22.
select throws_ok(
  $$ select claim_park_course_effort('c1a2ffff-0000-0000-0000-000000000000') $$,
  'P0002', null, 'an unknown id is refused the same way');

-- 23.
select is(
  claim_park_course_effort((select id from uc_ids where k = '1' and s = '1')),
  'ok', 'the owner adds their own unclaimed time to the board');

reset role;
set local "request.jwt.claims" = '{}';

-- 24.
select is(pg_temp.uc_state('5', '1'), 'unclaimed', 'the refused claim left the other runner''s time unclaimed');

-- ── Moderation leaves an unclaimed time alone ──

-- 25.
select throws_ok(
  $$ select private.set_segment_effort_state((select id from uc_ids where k = '5' and s = '1'),
                                             'excluded', 'Not a time to decide.') $$,
  '55000', null, 'the effort-state writer refuses an unclaimed time');

-- 26.
select throws_ok(
  $$ select private.set_segment_effort_state((select id from uc_ids where k = '5' and s = '1'),
                                             'under_review', 'Not a time to decide.') $$,
  '55000', null, 'a hold on an unclaimed time is refused too');

-- 27.
select throws_ok(
  $$ select private.set_segment_effort_state((select id from uc_ids where k = '5' and s = '1'),
                                             'ok', 'Not a way onto the board.') $$,
  '55000', null, 'and so is moving it to ok, which only its owner''s claim does');

insert into app_admins (user_id) values ('00000000-0000-0000-0000-000030950004');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-000030950004","role":"authenticated"}';

-- 28.
select throws_ok(
  $$ select admin_set_segment_effort_state((select id from uc_ids where k = '5' and s = '1'),
                                           'excluded', 'Not a time to decide.') $$,
  '55000', null, 'an admin is refused the same way');

reset role;
set local "request.jwt.claims" = '{}';

-- 29.
select is(
  (select e.state || ':' || coalesce(e.state_reason, 'no reason')
     from global_segment_efforts e
    where e.id = (select id from uc_ids where k = '5' and s = '1')),
  'unclaimed:no reason', 'the refused decisions left the time unclaimed, with no reason');

-- 30.
select is(
  (select count(*)::int from private.segment_effort_state_log l
    where l.effort_id = (select id from uc_ids where k = '5' and s = '1')),
  0, 'and wrote no row to the state log');

-- 31.
select is(
  pg_temp.uc_state('1', '1') || ':' || pg_temp.uc_state('1', '2') || ':' || pg_temp.uc_state('2', '1'),
  'ok:ok:ok', 'the claim moved that one time to ok and nothing else of the owner''s');

-- 32.
select is(
  private.effort_counts_on_boards('c1a20000-0000-0000-0000-000000000001', pg_temp.uc_state('1', '1')),
  true, 'the claimed time counts on the boards');

-- 33.
select is(
  (select count(*)::int from private.segment_effort_state_log l
    where l.effort_id = (select id from uc_ids where k = '1' and s = '1')),
  0, 'a claim is no decision: it writes no state log row');

-- 34.
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-000030950002' and badge_key = 'park_courses'),
  0, 'an unclaimed time earned no park_courses badge');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-000030950002","role":"authenticated"}';

-- 35.
select throws_ok(
  $$ select claim_park_course_effort((select id from uc_ids where k = '5' and s = '3')) $$,
  '55000', null, 'a time on a closed course cannot be added to its frozen board');

-- 36.
select is(
  claim_park_course_effort((select id from uc_ids where k = '5' and s = '1')),
  'ok', 'the other runner adds their own time');

reset role;
set local "request.jwt.claims" = '{}';

-- 37.
select is(
  (select tier from achievements
    where user_id = '00000000-0000-0000-0000-000030950002' and badge_key = 'park_courses'),
  'bronze', 'a claimed time is awarded as a new ok time is');

-- ── The run remembers an added time (decisions § 3404) ──

-- 38.
select results_eq(
  $$ select right(c.run_id::text, 1), c.claimed_at is not null
       from park_course_claims c
      where c.run_id::text like 'c1a20000-%'
      order by 1 $$,
  $$ values ('1', true), ('5', true) $$,
  'each claim is kept with when it was made, and nothing else wrote one');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-000030950001","role":"authenticated"}';

-- 39.
select is(
  (select t.state || ':' || t.added_by_runner::text
     from run_park_course_times('c1a20000-0000-0000-0000-000000000001') t),
  'ok:true', 'the owner''s read says the claimed time was added by the runner');

-- 40.
select is(
  (select t.state || ':' || t.added_by_runner::text
     from run_park_course_times('c1a20000-0000-0000-0000-000000000002') t),
  'ok:false', 'and that the time on the course the run follows was not');

-- 41.
select is(
  (select string_agg(right(c.run_id::text, 1), ',') from park_course_claims c),
  '1', 'an owner reads their own claims only');

-- 42.
select throws_ok(
  $$ insert into park_course_claims (run_id, park_course_id, user_id, claimed_at)
     values ('c1a20000-0000-0000-0000-000000000002', 'c1a10000-0000-0000-0000-0000000000c1',
             '00000000-0000-0000-0000-000030950001', now()) $$,
  '42501', null, 'a client writes no claim of its own');

reset role;
set local "request.jwt.claims" = '{}';

-- 43. The line moves and the course is no longer timed, then it is again.
insert into uc_out select 45, pg_temp.uc_score('1', '{}'::uuid[], 0, '2026-10-15T14:05:00Z');
select is(
  coalesce(pg_temp.uc_state('1', '1'), 'none') || ':'
    || (select count(*)::text from park_course_claims
         where run_id = 'c1a20000-0000-0000-0000-000000000001' and claimed_at is not null),
  'none:1', 'a re-score that no longer times the course removes the time and keeps the claim');

-- 44.
insert into uc_out
select 46, pg_temp.uc_score('1', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 207, '2026-10-15T14:05:00Z');
select is(pg_temp.uc_state('1', '1'), 'ok', 'and one that times it again puts it back on the board');

-- 45. Y's time from before the rule has no claim on record.
insert into uc_out select 47, pg_temp.uc_score('7', '{}'::uuid[], 0, '2026-10-22T14:05:00Z');
insert into uc_out
select 471, pg_temp.uc_score('7', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 296, '2026-10-22T14:05:00Z');
select is(
  pg_temp.uc_state('7', '1') || ':'
    || (select (claimed_at is null)::text from park_course_claims
         where run_id = 'c1a20000-0000-0000-0000-000000000007'),
  'ok:true', 'an ok time with no claim on record comes back ok too, with no date');

-- 46.
insert into uc_out select 48, pg_temp.uc_score('2', '{}'::uuid[], 0, '2026-10-16T14:05:00Z');
select is(
  (select count(*)::int from park_course_claims
    where run_id in ('c1a20000-0000-0000-0000-000000000002', 'c1a20000-0000-0000-0000-000000000004')),
  0, 'removing a chosen course''s time, or an unclaimed one, writes no claim');

-- 47.
update runs set route_id = 'c1a10000-0000-0000-0000-0000000000f1'
 where id = 'c1a20000-0000-0000-0000-000000000001';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-000030950001","role":"authenticated"}';
select is(
  (select t.added_by_runner from run_park_course_times('c1a20000-0000-0000-0000-000000000001') t),
  false, 'a claimed time on the route the run follows by now is the chosen course''s own');
reset role;
set local "request.jwt.claims" = '{}';

-- ── A group run started early ──
-- r8 started at 12:00 for the 13:00 meeting; its window opens at 12:30.

-- 48.
insert into uc_out
select 50, pg_temp.uc_score('8', array['c1a10000-0000-0000-0000-0000000000d1']::uuid[], 225, '2026-10-17T13:05:00Z');
select is(pg_temp.uc_state('8', '1'), 'ok', 'a time inside the window counts on a run started before it');

create function pg_temp.uc_attempt(p_started text) returns text language sql as $$
  select record_park_course_attempts('c1a20000-0000-0000-0000-000000000008', 'v1', 4,
    jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'park_course_id', 'c1a10000-0000-0000-0000-0000000000c1', 'outcome', 'stopped_short', 'progress_m', 100,
      'course_m', 450, 'checkpoint_count', 0, 'started_at', p_started))))
$$;

-- 49.
insert into uc_out select 51, pg_temp.uc_attempt('2026-10-17T13:05:00Z');
select is(
  (select count(*)::int from park_course_attempts where run_id = 'c1a20000-0000-0000-0000-000000000008'),
  1, 'and so does an attempt that set out inside it');

-- 50.
insert into uc_out select 52, pg_temp.uc_attempt('2026-10-17T12:10:00Z');
select is(
  (select count(*)::int from park_course_attempts where run_id = 'c1a20000-0000-0000-0000-000000000008'),
  0, 'one that set out before the window does not');

-- 51.
insert into uc_out select 53, pg_temp.uc_attempt(null);
select is(
  (select v from uc_out where n = 53) || ':'
    || (select count(*)::text from park_course_attempts where run_id = 'c1a20000-0000-0000-0000-000000000008'),
  'recorded:0', 'an attempt with no start of its own is read by the run''s');

-- ── A run deleted with an unclaimed time ──

-- 52.
select lives_ok(
  $$ delete from runs where id = 'c1a20000-0000-0000-0000-000000000006' $$,
  'a run holding an unclaimed time can be deleted');

-- 53.
select is(
  (select count(*)::int from private.segment_effort_decision_tombstones
    where user_id = '00000000-0000-0000-0000-000030950003'),
  0, 'and leaves no decision tombstone');

-- 54.
delete from runs where id = 'c1a20000-0000-0000-0000-000000000005';
select is(
  (select count(*)::int from park_course_claims where run_id = 'c1a20000-0000-0000-0000-000000000005'),
  0, 'a run''s claims go with it');

select * from finish();
rollback;
