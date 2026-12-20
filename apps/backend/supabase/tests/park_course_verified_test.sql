-- The verified tier on park course boards (issue #1455, decisions § 2639,
-- migrations 20280111100000 and 20280111100100).
--
-- One park course in America/New_York, October 2026, all runs on foot:
--   W  watch run, scored, never rewritten          290 s   verified
--   A  app run, scored, never rewritten            300 s   verified
--   S  Strava import, `recorded`, scored           310 s   on the board, not verified
--   N  app run, never scored by segment-match      320 s   on the board, not verified
--   R  app run, scored, then rewritten by owner    330 s   on the board, not verified
--   L  app run, effort no server pass matched      340 s   on the board, not verified
-- V reads the boards and has no effort. P (owner L) is a fresh app run whose
-- owner tries to write a far-course effort before record_segment_match runs,
-- and is refused: the server pass is the only writer (decisions § 2987).

begin;

select plan(14);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000f1001', 'authenticated', 'authenticated', 'ver-w@pcv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1002', 'authenticated', 'authenticated', 'ver-a@pcv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1003', 'authenticated', 'authenticated', 'ver-s@pcv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1004', 'authenticated', 'authenticated', 'ver-n@pcv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1005', 'authenticated', 'authenticated', 'ver-r@pcv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1006', 'authenticated', 'authenticated', 'ver-l@pcv.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1007', 'authenticated', 'authenticated', 'ver-v@pcv.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000f1001', 'Ver Watch'),
  ('00000000-0000-0000-0000-0000000f1002', 'Ver App'),
  ('00000000-0000-0000-0000-0000000f1003', 'Ver Strava'),
  ('00000000-0000-0000-0000-0000000f1004', 'Ver Unscored'),
  ('00000000-0000-0000-0000-0000000f1005', 'Ver Rewritten'),
  ('00000000-0000-0000-0000-0000000f1006', 'Ver Late'),
  ('00000000-0000-0000-0000-0000000f1007', 'Ver Viewer');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('f1f1f1f1-0000-0000-0000-0000000000e1', 'Verified Loop',
        '[{"lat":37.2,"lng":-77.2},{"lat":37.204,"lng":-77.2}]', 450, true),
       ('f1f1f1f1-0000-0000-0000-0000000000e2', 'Verified Spur',
        '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('f1f1f1f1-0000-0000-0000-0000000000a1', 'verified-state-park', 'Verified State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

-- The loop's route, which run P follows: the pass writes a time that counts
-- only for a course the run chose (20280225100000).
insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values ('f1f1f1f1-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000f1006', 'Verified Loop',
        '[{"lat":37.2,"lng":-77.2},{"lat":37.204,"lng":-77.2}]', 450, true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, route_id)
values ('f1f1f1f1-0000-0000-0000-0000000000c1', 'f1f1f1f1-0000-0000-0000-0000000000a1',
        'f1f1f1f1-0000-0000-0000-0000000000e1', 'verified-loop', 'loop', 'osm',
        'f1f1f1f1-0000-0000-0000-0000000000d1'),
       ('f1f1f1f1-0000-0000-0000-0000000000c2', 'f1f1f1f1-0000-0000-0000-0000000000a1',
        'f1f1f1f1-0000-0000-0000-0000000000e2', 'verified-spur', 'out_and_back', 'osm', null);
update park_courses set short_name = 'Short ' || slug
 where park_id = 'f1f1f1f1-0000-0000-0000-0000000000a1';

create temp table pcv_efforts (run_id uuid, user_id uuid, source text, provenance text, t integer, at timestamptz);
insert into pcv_efforts values
  ('f2f2f2f2-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000f1001', 'watch',  null,       290, '2026-10-15T14:00:00Z'),
  ('f2f2f2f2-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000f1002', 'app',    null,       300, '2026-10-16T14:00:00Z'),
  ('f2f2f2f2-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000f1003', 'strava', 'recorded', 310, '2026-10-17T14:00:00Z'),
  ('f2f2f2f2-0000-0000-0000-000000000004', '00000000-0000-0000-0000-0000000f1004', 'app',    null,       320, '2026-10-18T14:00:00Z'),
  ('f2f2f2f2-0000-0000-0000-000000000005', '00000000-0000-0000-0000-0000000f1005', 'app',    null,       330, '2026-10-19T14:00:00Z'),
  ('f2f2f2f2-0000-0000-0000-000000000006', '00000000-0000-0000-0000-0000000f1006', 'app',    null,       340, '2026-10-20T14:00:00Z');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public)
select run_id, user_id, at, 5000, 1200, source, 'run',
       case when provenance is null then '{}'::jsonb
            else jsonb_build_object('import_provenance', provenance) end,
       true
from pcv_efforts;

-- What record_segment_match writes: every effort but L's carries the stamp.
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, server_matched_at)
select 'f1f1f1f1-0000-0000-0000-0000000000e1', run_id, user_id, t, at, now() from pcv_efforts
where run_id <> 'f2f2f2f2-0000-0000-0000-000000000006';

-- L's effort no server pass matched (a row the retired web fallback wrote on
-- a course the matcher never considered).
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select 'f1f1f1f1-0000-0000-0000-0000000000e1', run_id, user_id, t, at
from pcv_efforts where run_id = 'f2f2f2f2-0000-0000-0000-000000000006';

-- What a segment-match pass leaves behind, for every run but N's.
insert into run_track_extents (run_id, track_version, min_lat, min_lng, max_lat, max_lng, scored_at)
select run_id, 'v1', 37.2, -77.2, 37.204, -77.2, now() from pcv_efforts
where run_id <> 'f2f2f2f2-0000-0000-0000-000000000004'
on conflict (run_id) do update set scored_at = excluded.scored_at;

insert into private.run_track_scored_hash (run_id, scored_version, scored_etag)
select run_id, 'v1', 'etag-v1' from pcv_efforts
where run_id <> 'f2f2f2f2-0000-0000-0000-000000000004'
on conflict (run_id) do nothing;

-- P: a fresh app run with its stored track, not yet scored.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, track_url, route_id)
values ('f2f2f2f2-0000-0000-0000-000000000007', '00000000-0000-0000-0000-0000000f1006',
        '2026-10-21T14:00:00Z', 5000, 1200, 'app', 'run', '{}', true,
        '00000000-0000-0000-0000-0000000f1006/f2f2f2f2-0000-0000-0000-000000000007.json.gz',
        'f1f1f1f1-0000-0000-0000-0000000000d1');
insert into storage.objects (bucket_id, name, version, metadata)
values ('runs', '00000000-0000-0000-0000-0000000f1006/f2f2f2f2-0000-0000-0000-000000000007.json.gz',
        'p1', '{"eTag":"etag-p1"}');

-- R's owner rewrote the scored track; the effort's state is left `ok` so the
-- stamp alone is what is measured.
update private.run_track_scored_hash
   set rewritten_after_scoring_at = now()
 where run_id = 'f2f2f2f2-0000-0000-0000-000000000005';

-- ── The rule ──

-- 1. Live and clean is verified; an import, an unscored run, a rewritten
--    track and a row the pass never saw are not.
select results_eq(
  $$ select private.effort_is_verified(e.id)
       from global_segment_efforts e
       join pcv_efforts p on p.run_id = e.run_id
      where e.global_segment_id = 'f1f1f1f1-0000-0000-0000-0000000000e1'
      order by p.t $$,
  $$ values (true), (true), (false), (false), (false), (false) $$,
  'effort_is_verified: watch and app runs verify; recorded import, unscored, rewritten and unmatched rows do not'
);

-- 2. A non-ok effort is never verified, even on a clean run.
update global_segment_efforts set state = 'under_review', state_reason = 'test'
 where run_id = 'f2f2f2f2-0000-0000-0000-000000000002';
select is(
  private.effort_is_verified(
    (select id from global_segment_efforts where run_id = 'f2f2f2f2-0000-0000-0000-000000000002')),
  false,
  'effort_is_verified: an under-review effort is not verified'
);
update global_segment_efforts set state = 'ok', state_reason = null
 where run_id = 'f2f2f2f2-0000-0000-0000-000000000002';

-- 3. A missing effort is false, not null.
select is(private.effort_is_verified('00000000-0000-0000-0000-00000000dead'), false,
  'effort_is_verified: an unknown effort is false');

-- 4. No client role may call the rule directly.
select ok(
  not has_function_privilege('authenticated', 'private.effort_is_verified(uuid)', 'execute')
  and not has_function_privilege('anon', 'private.effort_is_verified(uuid)', 'execute'),
  'effort_is_verified is not executable by anon or authenticated'
);

-- ── The board, read by V ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1007"}';

-- 5. Every time keeps its place; the flag rides beside it.
select results_eq(
  $$ select user_id::text, time_seconds, verified
     from global_segment_leaderboard('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid, p_season => 2026) $$,
  $$ values ('00000000-0000-0000-0000-0000000f1001', 290, true),
            ('00000000-0000-0000-0000-0000000f1002', 300, true),
            ('00000000-0000-0000-0000-0000000f1003', 310, false),
            ('00000000-0000-0000-0000-0000000f1004', 320, false),
            ('00000000-0000-0000-0000-0000000f1005', 330, false),
            ('00000000-0000-0000-0000-0000000f1006', 340, false) $$,
  'season board: unverified times still rank, each row says whether it is verified'
);

-- 6. The month board carries the same flag.
select results_eq(
  $$ select (count(*) filter (where verified))::int
     from global_segment_leaderboard('f1f1f1f1-0000-0000-0000-0000000000e1'::uuid,
                                     p_season => 2026, p_month => 10) $$,
  $$ values (2) $$,
  'October board: two verified times'
);

-- ── run_park_course_times reads places, not the flag ──
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1002"}';

-- 7. A's place is 2nd; read through the old alias list it would be the
--    verified flag cast to 1.
select results_eq(
  $$ select season_rank, month_rank
     from run_park_course_times('f2f2f2f2-0000-0000-0000-000000000002') $$,
  $$ values (2, 2) $$,
  'run_park_course_times: the season and month places are ordinals, not the verified flag'
);

-- The same row carries the course's short name (decisions § 3103).
select results_eq(
  $$ select course_short_name = 'Short ' || course_slug
     from run_park_course_times('f2f2f2f2-0000-0000-0000-000000000002') $$,
  $$ values (true) $$,
  'run_park_course_times returns the course''s short name'
);

-- ── The far-course write the matcher never considers ──
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1006"}';

-- 8. Before the server pass, the owner tries to write a fast effort on a
--    course far from the track, claiming the stamp and a backdated created_at.
select throws_ok(
  $$ insert into global_segment_efforts
       (global_segment_id, run_id, user_id, time_seconds, started_at, created_at, server_matched_at)
     values ('f1f1f1f1-0000-0000-0000-0000000000e2', 'f2f2f2f2-0000-0000-0000-000000000007',
             '00000000-0000-0000-0000-0000000f1006', 300, '2026-10-21T14:05:00Z',
             '2000-01-01T00:00:00Z', '2000-01-01T00:00:00Z') $$,
  '42501', null,
  'the owner cannot write a far-course effort on their own run'
);

reset role;
set local "request.jwt.claims" = '{}';

-- 9. Nothing landed.
select is_empty(
  $$ select id from global_segment_efforts
      where run_id = 'f2f2f2f2-0000-0000-0000-000000000007' $$,
  'the refused write left the run with no effort'
);

-- 10. The server pass scores the stored track; only the loop near it is a
--     candidate.
select is(
  record_segment_match('f2f2f2f2-0000-0000-0000-000000000007', 'p1', 37.2, -77.2, 37.204, -77.2,
    array['f1f1f1f1-0000-0000-0000-0000000000e1']::uuid[],
    '[{"global_segment_id":"f1f1f1f1-0000-0000-0000-0000000000e1","time_seconds":335,"started_at":"2026-10-21T14:02:00Z"}]'::jsonb),
  'recorded',
  'record_segment_match records the pass'
);

-- 11. The effort the pass matched is stamped and verified.
select results_eq(
  $$ select server_matched_at is not null, private.effort_is_verified(id)
       from global_segment_efforts
      where run_id = 'f2f2f2f2-0000-0000-0000-000000000007'
        and global_segment_id = 'f1f1f1f1-0000-0000-0000-0000000000e1' $$,
  $$ values (true, true) $$,
  'a server-matched effort is stamped and verified'
);

-- 12. The pass wrote only the candidate it matched: the far course holds no
--     effort for the run.
select results_eq(
  $$ select global_segment_id::text from global_segment_efforts
      where run_id = 'f2f2f2f2-0000-0000-0000-000000000007' $$,
  $$ values ('f1f1f1f1-0000-0000-0000-0000000000e1') $$,
  'the run holds only the effort the server pass matched'
);

-- 13. The stamped row holds the time the pass computed from the track.
select results_eq(
  $$ select time_seconds::int, server_matched_at is not null
       from global_segment_efforts
      where run_id = 'f2f2f2f2-0000-0000-0000-000000000007'
        and global_segment_id = 'f1f1f1f1-0000-0000-0000-0000000000e1' $$,
  $$ values (335, true) $$,
  'the matched effort carries the time the pass computed'
);

select * from finish();
rollback;
