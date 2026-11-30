-- The effort state survives a re-score, and a state change after insert moves
-- the live boards and awards a restore (issue #1455, decisions § 2626,
-- migration 20280108163636).
--
-- One park course (segment S1) and one plain catalogue segment (S2), October
-- 2026, America/New_York:
--   R  one run over both: an excluded effort on S1, an ok effort on S2
--   B  an ok effort on S1, later excluded by the service role
--   C  an excluded effort on S1, later restored to ok

begin;

select plan(10);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000d0001', 'authenticated', 'authenticated', 'rescore-r@pcer.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000d0002', 'authenticated', 'authenticated', 'rescore-b@pcer.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000d0003', 'authenticated', 'authenticated', 'rescore-c@pcer.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000d0001', 'Rescore Runner'),
  ('00000000-0000-0000-0000-0000000d0002', 'Rescore Later Excluded'),
  ('00000000-0000-0000-0000-0000000d0003', 'Rescore Restored');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('d1d1d1d1-0000-0000-0000-0000000000e1', 'Rescore Loop',
   '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true),
  ('d1d1d1d1-0000-0000-0000-0000000000e2', 'Rescore Spur',
   '[{"lat":37.31,"lng":-77.3},{"lat":37.314,"lng":-77.3}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('d1d1d1d1-0000-0000-0000-0000000000a1', 'rescore-state-park', 'Rescore State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('d1d1d1d1-0000-0000-0000-0000000000c1', 'd1d1d1d1-0000-0000-0000-0000000000a1',
        'd1d1d1d1-0000-0000-0000-0000000000e1', 'rescore-loop', 'loop', 'osm');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, is_public)
values
  ('d2d2d2d2-0000-0000-0000-00000000d001', '00000000-0000-0000-0000-0000000d0001', '2026-10-15T14:00:00Z', 5000, 1200, 'app', 'run',
   '00000000-0000-0000-0000-0000000d0001/d2d2d2d2-0000-0000-0000-00000000d001.json.gz', true),
  ('d2d2d2d2-0000-0000-0000-00000000d002', '00000000-0000-0000-0000-0000000d0002', '2026-10-16T14:00:00Z', 5000, 1200, 'app', 'run',
   null, true),
  ('d2d2d2d2-0000-0000-0000-00000000d003', '00000000-0000-0000-0000-0000000d0003', '2026-10-17T14:00:00Z', 5000, 1200, 'app', 'run',
   null, true);
insert into storage.objects (bucket_id, name, version) values
  ('runs', '00000000-0000-0000-0000-0000000d0001/d2d2d2d2-0000-0000-0000-00000000d001.json.gz', 'v1');

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at,
                                    state, state_reason)
values
  ('d1d1d1d1-0000-0000-0000-0000000000e1', 'd2d2d2d2-0000-0000-0000-00000000d001',
   '00000000-0000-0000-0000-0000000d0001', 200, '2026-10-15T14:05:00Z',
   'excluded', 'This time is off the board while the track is checked.'),
  ('d1d1d1d1-0000-0000-0000-0000000000e1', 'd2d2d2d2-0000-0000-0000-00000000d003',
   '00000000-0000-0000-0000-0000000d0003', 260, '2026-10-17T14:05:00Z',
   'excluded', 'This time is off the board while the track is checked.');
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
values
  ('d1d1d1d1-0000-0000-0000-0000000000e2', 'd2d2d2d2-0000-0000-0000-00000000d001',
   '00000000-0000-0000-0000-0000000d0001', 150, '2026-10-15T14:10:00Z');

insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
values ('d3d3d3d3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000d0002',
        'Any park course, rescore', 'park_courses', 'individual', 1,
        '2026-10-01T00:00:00Z', '2026-11-01T00:00:00Z', true);
insert into challenge_participants (challenge_id, user_id)
values ('d3d3d3d3-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000d0002');

-- B's ok effort goes in after the challenge, through the insert award path.
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
values ('d1d1d1d1-0000-0000-0000-0000000000e1', 'd2d2d2d2-0000-0000-0000-00000000d002',
        '00000000-0000-0000-0000-0000000d0002', 240, '2026-10-16T14:05:00Z');

-- ── A re-score keeps a decided effort ──

-- 1. The pass matches neither segment now.
select is(
  record_segment_match('d2d2d2d2-0000-0000-0000-00000000d001', 'v1', 37.2, -77.4, 37.4, -77.2,
    array['d1d1d1d1-0000-0000-0000-0000000000e1', 'd1d1d1d1-0000-0000-0000-0000000000e2']::uuid[],
    '[]'::jsonb),
  'recorded',
  'record_segment_match records a pass that matches nothing'
);

-- 2. The excluded effort survives it.
select is(
  (select state from global_segment_efforts
    where run_id = 'd2d2d2d2-0000-0000-0000-00000000d001'
      and global_segment_id = 'd1d1d1d1-0000-0000-0000-0000000000e1'),
  'excluded',
  'record_segment_match: an excluded effort the pass no longer matches is kept'
);

-- 3. The ok effort on the other candidate is removed as before.
select is(
  (select count(*)::int from global_segment_efforts
    where run_id = 'd2d2d2d2-0000-0000-0000-00000000d001'
      and global_segment_id = 'd1d1d1d1-0000-0000-0000-0000000000e2'),
  0,
  'record_segment_match: an ok effort the pass no longer matches is still deleted'
);

-- 4. A later pass that matches the course again keeps the state and takes the new time.
select is(
  record_segment_match('d2d2d2d2-0000-0000-0000-00000000d001', 'v1', 37.2, -77.4, 37.4, -77.2,
    array['d1d1d1d1-0000-0000-0000-0000000000e1']::uuid[],
    '[{"global_segment_id":"d1d1d1d1-0000-0000-0000-0000000000e1","time_seconds":205,"started_at":"2026-10-15T14:05:00Z"}]'::jsonb),
  'recorded',
  'record_segment_match records the re-match'
);
select is(
  (select state || ':' || time_seconds from global_segment_efforts
    where run_id = 'd2d2d2d2-0000-0000-0000-00000000d001'
      and global_segment_id = 'd1d1d1d1-0000-0000-0000-0000000000e1'),
  'excluded:205',
  'record_segment_match: a re-match keeps excluded and takes the new time'
);

-- ── Excluded after insert: the live boards drop it ──

-- 6. Before: B's course is a completion.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d0002"}';
select is(
  (select count(*)::int
     from global_segment_completions('d1d1d1d1-0000-0000-0000-0000000000e1'::uuid, 2026)
    where user_id = '00000000-0000-0000-0000-0000000d0002'),
  1,
  'completions board: B counts while the effort is ok'
);
set local "request.jwt.claims" = '';

update global_segment_efforts
   set state = 'excluded',
       state_reason = 'This time is off the board while the track is checked.'
 where run_id = 'd2d2d2d2-0000-0000-0000-00000000d002';

-- 7. After: it is not.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d0002"}';
select is(
  (select count(*)::int
     from global_segment_completions('d1d1d1d1-0000-0000-0000-0000000000e1'::uuid, 2026)
    where user_id = '00000000-0000-0000-0000-0000000d0002'),
  0,
  'completions board: excluding the effort after insert removes B'
);
set local "request.jwt.claims" = '';

-- 8. The challenge board counts no course for B any more.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d0002"}';
select results_eq(
  $$ select user_id::text, value::int
     from challenge_leaderboard('d3d3d3d3-0000-0000-0000-0000000000e1', false) $$,
  $$ values ('00000000-0000-0000-0000-0000000d0002', 0) $$,
  'challenge_leaderboard: an effort excluded after insert completes no park course'
);
set local "request.jwt.claims" = '';

-- ── Restored after insert: the award runs ──

-- 9. While excluded, C has no park badge.
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000d0003' and badge_key = 'park_courses'),
  0,
  'achievements: an excluded effort earned no park_courses badge'
);

update global_segment_efforts
   set state = 'ok'
 where run_id = 'd2d2d2d2-0000-0000-0000-00000000d003';

-- 10. Restored, the update trigger awards it.
select is(
  (select tier from achievements
    where user_id = '00000000-0000-0000-0000-0000000d0003' and badge_key = 'park_courses'),
  'bronze',
  'achievements: restoring the effort to ok awards the park_courses bronze'
);

select * from finish();
rollback;
