-- An owner rewrite of a scored track puts the run's times under review
-- (issue #1455 Phase 3, decisions § 2631, migrations 20280108180000..03,
-- 20280109210000..02).
--
-- One catalogue segment (S1) and a second one (S2), one runner, runs each
-- with its track object at version v1 / eTag e1 and scored on S1 by
-- record_segment_match unless noted:
--   A  on foot, scored: the owner uploads different bytes  -> under review
--   B  a ride, scored: no board place, the owner rewrites -> under review,
--      and retyping it to a run then re-scoring leaves it held
--   F  on foot, imported `manual`: the owner rewrites     -> under review,
--      and re-scoring then clearing the key leaves it held
--   G  on foot, scored, a hold the review missed           -> the re-score
--      holds it
--   H  on foot, scored, rewritten: a later server write adds a course
--                                                          -> stored held
--   N  on foot, scored: the owner clears track_url, then rewrites
--                                                          -> under review
--   C  on foot, never scored, the owner rewrites           -> stays ok
--   D  on foot, scored: the owner re-uploads the same bytes (new version,
--      same eTag, as mobile sync does)                      -> stays ok
--   E  on foot, scored: the service role rewrites it (HR erase, Strava
--      re-sync)                                             -> stays ok
-- No owner trim or privacy-zone path rewrites the stored track (privacy
-- zones are clipped on read by clip-public-track), so D and E are the
-- legitimate rewrites.

begin;

select plan(29);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000e7001', 'authenticated', 'authenticated', 'rewrite@trr.local', '', now(), now());

insert into user_profiles (id, display_name)
values ('00000000-0000-0000-0000-0000000e7001', 'Rewrite Runner');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('e7e7e7e7-0000-0000-0000-0000000000e1', 'Rewrite Loop',
   '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true),
  ('e7e7e7e7-0000-0000-0000-0000000000e2', 'Rewrite Spur',
   '[{"lat":37.31,"lng":-77.3},{"lat":37.314,"lng":-77.3}]', 450, true);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, metadata, is_public)
select ('e7e7e7e7-0000-0000-0000-00000000a00' || k)::uuid,
       '00000000-0000-0000-0000-0000000e7001',
       '2026-10-15T14:00:00Z'::timestamptz + make_interval(days => ascii(k) - ascii('a') + 1),
       5000, 1200, 'app', t,
       '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00' || k || '.json.gz',
       jsonb_build_object('activity_type', t), true
  from (values ('a', 'run'), ('b', 'cycle'), ('c', 'run'), ('d', 'run'), ('e', 'run')) v(k, t);

insert into storage.objects (bucket_id, name, version, metadata)
select 'runs',
       '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00' || k || '.json.gz',
       'v1', '{"eTag":"\"e1\""}'::jsonb
  from unnest(array['a', 'b', 'c', 'd', 'e']) k;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, metadata, is_public)
select ('e7e7e7e7-0000-0000-0000-00000000a0f' || k)::uuid,
       '00000000-0000-0000-0000-0000000e7001',
       at, 5000, 1200, src, 'run',
       '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a0f' || k || '.json.gz',
       md, true
  from (values
    ('1', '2026-10-25T14:00:00Z'::timestamptz, 'strava', '{"activity_type":"run","import_provenance":"manual"}'::jsonb),
    ('2', '2026-10-26T14:00:00Z'::timestamptz, 'app', '{"activity_type":"run"}'::jsonb),
    ('3', '2026-10-27T14:00:00Z'::timestamptz, 'app', '{"activity_type":"run"}'::jsonb),
    ('4', '2026-10-28T14:00:00Z'::timestamptz, 'app', '{"activity_type":"run"}'::jsonb)
  ) v(k, at, src, md);

insert into storage.objects (bucket_id, name, version, metadata)
select 'runs',
       '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a0f' || k || '.json.gz',
       'v1', '{"eTag":"\"e1\""}'::jsonb
  from unnest(array['1', '2', '3', '4']) k;

-- F (a0f1), G (a0f2), H (a0f3), N (a0f4) score on S1.
select record_segment_match(('e7e7e7e7-0000-0000-0000-00000000a0f' || k)::uuid, 'v1',
         37.2, -77.4, 37.4, -77.2,
         array['e7e7e7e7-0000-0000-0000-0000000000e1']::uuid[],
         '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e1","time_seconds":200,"started_at":"2026-10-25T14:05:00Z"}]'::jsonb)
  from unnest(array['1', '2', '3', '4']) k;

-- Scored passes for A, B, D, E; C's effort was written without a pass.
select record_segment_match(('e7e7e7e7-0000-0000-0000-00000000a00' || k)::uuid, 'v1',
         37.2, -77.4, 37.4, -77.2,
         array['e7e7e7e7-0000-0000-0000-0000000000e1']::uuid[],
         '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e1","time_seconds":200,"started_at":"2026-10-15T14:05:00Z"}]'::jsonb)
  from unnest(array['a', 'b', 'd', 'e']) k;
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
values ('e7e7e7e7-0000-0000-0000-0000000000e1', 'e7e7e7e7-0000-0000-0000-00000000a00c',
        '00000000-0000-0000-0000-0000000e7001', 210, '2026-10-17T14:05:00Z');

-- 1. Scoring kept the scored bytes' eTag.
select is(
  (select scored_version || ' ' || scored_etag from private.run_track_scored_hash
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'),
  'v1 "e1"',
  'record_segment_match: the pass keeps the scored version and eTag'
);

-- ── The rewrites ──

-- Owner writes (A, B, C, D, F, H), the way storage-api's upsert runs under the JWT.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e7001","role":"authenticated"}';
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e2\""}'::jsonb
 where bucket_id = 'runs'
   and name in ('00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00a.json.gz',
                '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00b.json.gz',
                '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00c.json.gz',
                '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a0f1.json.gz',
                '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a0f3.json.gz');
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e1\""}'::jsonb
 where bucket_id = 'runs'
   and name = '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00d.json.gz';
set local "request.jwt.claims" = '';

-- Service-role write (E).
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e2\""}'::jsonb
 where bucket_id = 'runs'
   and name = '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00e.json.gz';

-- 2. A: the effort with a board place is under review.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'),
  'under_review',
  'owner rewrite of a scored track: the effort with a board place goes under review'
);

-- 3. With a reason naming the track change.
select matches(
  (select state_reason from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'),
  'track was changed',
  'owner rewrite: the reason names the track change'
);

-- 4. The private log records it as a system decision.
select results_eq(
  $$ select l.old_state, l.new_state, l.decided_by::text
       from private.segment_effort_state_log l
       join global_segment_efforts e on e.id = l.effort_id
      where e.run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a' $$,
  $$ values ('ok'::text, 'under_review'::text, null::text) $$,
  'owner rewrite: the state log records ok -> under_review with a null (system) decider'
);

-- 5. The run is marked as rewritten after scoring.
select isnt(
  (select rewritten_after_scoring_at from private.run_track_scored_hash
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'),
  null,
  'owner rewrite: the run is marked rewritten after scoring'
);

-- 6. B: no board place at the moment of the rewrite, held all the same.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00b'),
  'under_review',
  'owner rewrite of a scored ride with no board place: the effort goes under review too'
);

-- 7. C: never scored, stays ok.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00c'),
  'ok',
  'owner rewrite of an unscored run: the effort stays ok'
);

-- 8. D: same bytes, stays ok.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00d'),
  'ok',
  'owner re-upload of the same bytes (same eTag): the effort stays ok'
);

-- 9. E: service role, stays ok.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00e'),
  'ok',
  'service-role rewrite (HR erase, import re-sync): the effort stays ok'
);

-- 10. Nothing but A and B among the first five runs was logged.
select is(
  (select count(*)::int from private.segment_effort_state_log l
     join global_segment_efforts e on e.id = l.effort_id
    where e.user_id = '00000000-0000-0000-0000-0000000e7001'
      and e.run_id in ('e7e7e7e7-0000-0000-0000-00000000a00a', 'e7e7e7e7-0000-0000-0000-00000000a00b',
                       'e7e7e7e7-0000-0000-0000-00000000a00c', 'e7e7e7e7-0000-0000-0000-00000000a00d',
                       'e7e7e7e7-0000-0000-0000-00000000a00e')),
  2,
  'only the two reviewed efforts have a state log row'
);

-- ── The re-score of the rewritten track still runs ──

select record_segment_match('e7e7e7e7-0000-0000-0000-00000000a00a', 'v2', 37.2, -77.4, 37.4, -77.2,
  array['e7e7e7e7-0000-0000-0000-0000000000e1', 'e7e7e7e7-0000-0000-0000-0000000000e2']::uuid[],
  '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e1","time_seconds":150,"started_at":"2026-10-15T14:05:00Z"},
    {"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e2","time_seconds":140,"started_at":"2026-10-15T14:10:00Z"}]'::jsonb);

-- 11. The reviewed effort keeps its state and takes the new time.
select is(
  (select state || ':' || time_seconds from global_segment_efforts
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'
      and global_segment_id = 'e7e7e7e7-0000-0000-0000-0000000000e1'),
  'under_review:150',
  're-score of the rewritten track: the effort stays under review with the new time'
);

-- 12. A course the rewritten track newly matches arrives under review.
select is(
  (select state from global_segment_efforts
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'
      and global_segment_id = 'e7e7e7e7-0000-0000-0000-0000000000e2'),
  'under_review',
  're-score of the rewritten track: a newly matched effort is inserted under review'
);

-- 13. The scored hash follows the new pass.
select is(
  (select scored_version || ' ' || scored_etag from private.run_track_scored_hash
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'),
  'v2 "e2"',
  're-score: the scored version and eTag move to the bytes it read'
);

-- ── A run that did not count at the rewrite stays held ──

-- B: a ride when rewritten, retyped to a run, then re-scored faster.
update runs set activity_type = 'run', metadata = metadata || '{"activity_type":"run"}'::jsonb
 where id = 'e7e7e7e7-0000-0000-0000-00000000a00b';
select record_segment_match('e7e7e7e7-0000-0000-0000-00000000a00b', 'v2', 37.2, -77.4, 37.4, -77.2,
  array['e7e7e7e7-0000-0000-0000-0000000000e1']::uuid[],
  '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e1","time_seconds":120,"started_at":"2026-10-16T14:05:00Z"}]'::jsonb);

-- 14.
select is(
  (select state || ':' || time_seconds from global_segment_efforts
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00b'),
  'under_review:120',
  'ride rewritten, retyped to a run, re-scored: the effort stays under review with the new time'
);

-- 15. F: imported `manual`, so no board place when the owner rewrote it.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f1'),
  'under_review',
  'owner rewrite of a scored manual import: the effort goes under review'
);

-- F is re-scored faster, then the server clears its provenance.
select record_segment_match('e7e7e7e7-0000-0000-0000-00000000a0f1', 'v2', 37.2, -77.4, 37.4, -77.2,
  array['e7e7e7e7-0000-0000-0000-0000000000e1']::uuid[],
  '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e1","time_seconds":120,"started_at":"2026-10-25T14:05:00Z"}]'::jsonb);
update runs set metadata = metadata - 'import_provenance'
 where id = 'e7e7e7e7-0000-0000-0000-00000000a0f1';

-- 16.
select is(
  (select state || ':' || time_seconds from global_segment_efforts
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f1'),
  'under_review:120',
  'manual import rewritten, re-scored, key cleared: the effort stays under review with the new time'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e7001","role":"authenticated"}';

-- 17. The board for S1 ranks neither rewritten 120 s time.
select is(
  (select count(*)::int from global_segment_leaderboard('e7e7e7e7-0000-0000-0000-0000000000e1')
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00b'),
  0,
  'ride rewritten, retyped, re-scored: the S1 board holds no row for that run'
);

-- 18.
select is(
  (select count(*)::int from global_segment_leaderboard('e7e7e7e7-0000-0000-0000-0000000000e1')
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f1'),
  0,
  'manual import rewritten, re-scored, key cleared: the S1 board holds no row for that run'
);

-- 19. Positive control: the same board does rank the runner's recorded 200 s.
select is(
  (select string_agg(time_seconds::text, ',') from global_segment_leaderboard('e7e7e7e7-0000-0000-0000-0000000000e1')
    where user_id = '00000000-0000-0000-0000-0000000e7001'),
  '200',
  'the S1 board ranks the runner by a recorded 200 s time'
);

reset role;
set local "request.jwt.claims" = '';

-- ── The re-score holds an effort the review missed ──

-- G's effort stayed ok though the run is marked rewritten (a pass that
-- committed alongside the upload).
update private.run_track_scored_hash set rewritten_after_scoring_at = now()
 where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f2';
select record_segment_match('e7e7e7e7-0000-0000-0000-00000000a0f2', 'v1', 37.2, -77.4, 37.4, -77.2,
  array['e7e7e7e7-0000-0000-0000-0000000000e1']::uuid[],
  '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e1","time_seconds":190,"started_at":"2026-10-26T14:05:00Z"}]'::jsonb);

-- 20.
select is(
  (select state || ':' || time_seconds from global_segment_efforts
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f2'),
  'under_review:190',
  're-score of a rewritten run: an ok effort nobody decided on goes under review'
);

-- 21.
select results_eq(
  $$ select l.old_state, l.new_state, l.decided_by::text
       from private.segment_effort_state_log l
       join global_segment_efforts e on e.id = l.effort_id
      where e.run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f2' $$,
  $$ values ('ok'::text, 'under_review'::text, null::text) $$,
  're-score hold: logged as a system decision'
);

-- 22. A restored effort is not held again by a later re-score.
-- In a DO block: the function returns the new state, and a bare select would
-- print a row reading `ok`, which pg_prove parses as an extra passing test.
do $$
begin
  perform private.set_segment_effort_state(
    (select id from global_segment_efforts
      where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'
        and global_segment_id = 'e7e7e7e7-0000-0000-0000-0000000000e1'),
    'ok', 'Checked against the recording.');
end
$$;
select record_segment_match('e7e7e7e7-0000-0000-0000-00000000a00a', 'v2', 37.2, -77.4, 37.4, -77.2,
  array['e7e7e7e7-0000-0000-0000-0000000000e1']::uuid[],
  '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000000e1","time_seconds":150,"started_at":"2026-10-15T14:05:00Z"}]'::jsonb);
select is(
  (select state from global_segment_efforts
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'
      and global_segment_id = 'e7e7e7e7-0000-0000-0000-0000000000e1'),
  'ok',
  're-score after a restore: the restored effort stays ok'
);

-- ── The review does not depend on runs.track_url ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e7001","role":"authenticated"}';
update runs set track_url = null where id = 'e7e7e7e7-0000-0000-0000-00000000a0f4';
reset role;
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e2\""}'::jsonb
 where bucket_id = 'runs'
   and name = '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a0f4.json.gz';
set local "request.jwt.claims" = '';

-- 23.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f4'),
  'under_review',
  'owner clears track_url, then rewrites the scored track: the effort goes under review'
);

-- 24.
select isnt(
  (select rewritten_after_scoring_at from private.run_track_scored_hash
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f4'),
  null,
  'owner clears track_url, then rewrites: the run is marked rewritten after scoring'
);

-- ── A new effort written on a rewritten run ──
-- Only the server writes efforts (decisions § 2987); the hold applies to
-- whatever writes one.

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';

-- 25.
select lives_ok(
  $$ insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
     values ('e7e7e7e7-0000-0000-0000-0000000000e2', 'e7e7e7e7-0000-0000-0000-00000000a0f3',
             '00000000-0000-0000-0000-0000000e7001', 200, '2026-10-27T14:10:00Z') $$,
  'a server write of a new effort on a rewritten run is accepted'
);

reset role;
set local "request.jwt.claims" = '';

-- 26.
select is(
  (select state from global_segment_efforts
    where run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f3'
      and global_segment_id = 'e7e7e7e7-0000-0000-0000-0000000000e2'),
  'under_review',
  'a new effort on a rewritten run is stored under review'
);

-- 27.
select results_eq(
  $$ select l.old_state, l.new_state, l.decided_by::text
       from private.segment_effort_state_log l
       join global_segment_efforts e on e.id = l.effort_id
      where e.run_id = 'e7e7e7e7-0000-0000-0000-00000000a0f3'
        and e.global_segment_id = 'e7e7e7e7-0000-0000-0000-0000000000e2' $$,
  $$ values ('ok'::text, 'under_review'::text, null::text) $$,
  'a new effort on a rewritten run: the hold is logged as a system decision'
);

-- ── Notices: only a time that was on a board is said to leave one ──

-- 28. The ride and the manual import were never on a board.
select is(
  (select count(*)::int from notifications
    where user_id = '00000000-0000-0000-0000-0000000e7001' and kind = 'effort_off_board'
      and run_id in ('e7e7e7e7-0000-0000-0000-00000000a00b', 'e7e7e7e7-0000-0000-0000-00000000a0f1')),
  0,
  'a held effort on a run with no board place sends no effort_off_board notice'
);

-- 29. Positive control: A's time was on the board, and its runner was told.
select is(
  (select count(*)::int from notifications
    where user_id = '00000000-0000-0000-0000-0000000e7001' and kind = 'effort_off_board'
      and run_id = 'e7e7e7e7-0000-0000-0000-00000000a00a'),
  1,
  'a held effort that had a board place sends one effort_off_board notice'
);

select * from finish();
rollback;
