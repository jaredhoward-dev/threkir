-- An owner rewrite of a scored track puts the run's board times under review
-- (issue #1455 Phase 3, decisions § 2631, migrations 20280108180000..03).
--
-- One catalogue segment (S1) and a second one (S2), one runner, five runs,
-- each with its track object at version v1 / eTag e1 and scored on S1 by
-- record_segment_match unless noted:
--   A  on foot, scored: the owner uploads different bytes  -> under review
--   B  a ride, scored: no board place, the owner rewrites -> stays ok
--   C  on foot, never scored, the owner rewrites           -> stays ok
--   D  on foot, scored: the owner re-uploads the same bytes (new version,
--      same eTag, as mobile sync does)                      -> stays ok
--   E  on foot, scored: the service role rewrites it (HR erase, Strava
--      re-sync)                                             -> stays ok
-- No owner trim or privacy-zone path rewrites the stored track (privacy
-- zones are clipped on read by clip-public-track), so D and E are the
-- legitimate rewrites.

begin;

select plan(13);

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

-- Owner writes (A, B, C, D), the way storage-api's upsert runs under the JWT.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e7001","role":"authenticated"}';
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e2\""}'::jsonb
 where bucket_id = 'runs'
   and name in ('00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00a.json.gz',
                '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00b.json.gz',
                '00000000-0000-0000-0000-0000000e7001/e7e7e7e7-0000-0000-0000-00000000a00c.json.gz');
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

-- 6. B: no board place, stays ok.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000000a00b'),
  'ok',
  'owner rewrite of a scored run with no board place: the effort stays ok'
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

-- 10. Nothing but A was logged.
select is(
  (select count(*)::int from private.segment_effort_state_log l
     join global_segment_efforts e on e.id = l.effort_id
    where e.user_id = '00000000-0000-0000-0000-0000000e7001'),
  1,
  'only the reviewed effort has a state log row'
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

select * from finish();
rollback;
