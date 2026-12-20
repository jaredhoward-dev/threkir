-- Who counts as the owner of a track write, and the review going through the
-- one writer of a decision (issue #1455, decisions § 2630 and § 2631,
-- migration 20280108200000).
--
-- One runner R, scored runs on a plain catalogue segment X:
--   s  storage-api signed upload: super user, no sub, owner_id = R,
--      storage.operation upload_signed                    -> under review
--   v  service-role upsert (job worker, Strava sync): owner_id kept as R by
--      the upsert, storage.operation upload               -> stays ok
--   d  the owner deletes the object and uploads new bytes  -> under review
--   n  the owner deletes it and inserts one with no eTag   -> under review
--   h  scored before the hash table existed (no hash row)  -> under review
-- and run b on a one-course park's segment P, whose effort earned
-- park_courses bronze: an owner rewrite holds it, revokes the badge and
-- sends one off-board notice; an admin exclude after a leftover award takes
-- that award back and sends no second notice.

begin;

select plan(18);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000e7101', 'authenticated', 'authenticated', 'owner@trro.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000e7102', 'authenticated', 'authenticated', 'admin@trro.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000e7101', 'Owner Runner'),
  ('00000000-0000-0000-0000-0000000e7102', 'Review Admin');

select tests.confirm_consent();

insert into app_admins (user_id) values ('00000000-0000-0000-0000-0000000e7102');

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('e7e7e7e7-0000-0000-0000-0000000001e1', 'Owner Loop',
   '[{"lat":37.6,"lng":-77.6},{"lat":37.604,"lng":-77.6}]', 450, true),
  ('e7e7e7e7-0000-0000-0000-0000000001e2', 'Owner Park Loop',
   '[{"lat":37.61,"lng":-77.6},{"lat":37.614,"lng":-77.6}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('e7e7e7e7-0000-0000-0000-0000000001a1', 'owner-review-park', 'Owner Review Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

-- Run b follows the park course's route, so its time counts (20280225100000).
insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values ('e7e7e7e7-0000-0000-0000-0000000001f1', '00000000-0000-0000-0000-0000000e7101', 'Owner Park Loop',
        '[{"lat":37.61,"lng":-77.6},{"lat":37.614,"lng":-77.6}]', 450, true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, route_id)
values ('e7e7e7e7-0000-0000-0000-0000000001c1', 'e7e7e7e7-0000-0000-0000-0000000001a1',
        'e7e7e7e7-0000-0000-0000-0000000001e2', 'owner-park-loop', 'loop', 'osm',
        'e7e7e7e7-0000-0000-0000-0000000001f1');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, metadata, is_public, route_id)
select ('e7e7e7e7-0000-0000-0000-00000001a00' || k)::uuid,
       '00000000-0000-0000-0000-0000000e7101',
       '2026-10-10T14:00:00Z'::timestamptz + (n || ' days')::interval,
       5000, 1200, 'app', 'run',
       '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a00' || k || '.json.gz',
       '{"activity_type":"run"}'::jsonb, true,
       case when k = 'b' then 'e7e7e7e7-0000-0000-0000-0000000001f1'::uuid end
  from (values ('5', 1), ('6', 2), ('d', 3), ('7', 4), ('8', 5), ('b', 6)) v(k, n);

insert into storage.objects (bucket_id, name, version, metadata, owner_id)
select 'runs',
       '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a00' || k || '.json.gz',
       'v1', '{"eTag":"\"e1\""}'::jsonb, '00000000-0000-0000-0000-0000000e7101'
  from unnest(array['5', '6', 'd', '7', '8', 'b']) k;

-- Runs 5 (s), 6 (v), d, 7 (n), 8 (h) score on X; b scores on the park's P.
select record_segment_match(('e7e7e7e7-0000-0000-0000-00000001a00' || k)::uuid, 'v1',
         37.5, -77.7, 37.7, -77.5,
         array['e7e7e7e7-0000-0000-0000-0000000001e1']::uuid[],
         '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000001e1","time_seconds":200,"started_at":"2026-10-10T14:05:00Z"}]'::jsonb)
  from unnest(array['5', '6', 'd', '7', '8']) k;
select record_segment_match('e7e7e7e7-0000-0000-0000-00000001a00b', 'v1',
         37.5, -77.7, 37.7, -77.5,
         array['e7e7e7e7-0000-0000-0000-0000000001e2']::uuid[],
         '[{"global_segment_id":"e7e7e7e7-0000-0000-0000-0000000001e2","time_seconds":210,"started_at":"2026-10-16T14:05:00Z"}]'::jsonb);

-- h was scored before the hash table existed.
delete from private.run_track_scored_hash where run_id = 'e7e7e7e7-0000-0000-0000-00000001a008';

-- 1. b's effort earned park_courses bronze on insert.
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000e7101' and badge_key = 'park_courses' and tier = 'bronze'),
  1,
  'fixture: the park course effort earns park_courses bronze'
);

-- ── The writes ──

-- s: storage-api's signed upload, as its super user, owner from the token.
set local "request.jwt.claims" = '{"role":"service_role"}';
set local "storage.operation" = 'storage.object.upload_signed';
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e2\""}'::jsonb,
       owner_id = '00000000-0000-0000-0000-0000000e7101'
 where bucket_id = 'runs'
   and name = '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a005.json.gz';

-- v: a service-role upsert; the upsert leaves owner_id as it was.
set local "storage.operation" = 'storage.object.upload';
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e2\""}'::jsonb
 where bucket_id = 'runs'
   and name = '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a006.json.gz';

-- d, n, h, b: the owner's own JWT.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e7101","role":"authenticated"}';
set local "storage.allow_delete_query" = 'true';
delete from storage.objects
 where bucket_id = 'runs'
   and name in ('00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a00d.json.gz',
                '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a007.json.gz');
insert into storage.objects (bucket_id, name, version, metadata, owner_id)
values
  ('runs', '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a00d.json.gz',
   'v2', '{"eTag":"\"e2\""}'::jsonb, '00000000-0000-0000-0000-0000000e7101'),
  ('runs', '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a007.json.gz',
   'v2', '{}'::jsonb, '00000000-0000-0000-0000-0000000e7101');
update storage.objects set version = 'v2', metadata = '{"eTag":"\"e2\""}'::jsonb
 where bucket_id = 'runs'
   and name in ('00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a008.json.gz',
                '00000000-0000-0000-0000-0000000e7101/e7e7e7e7-0000-0000-0000-00000001a00b.json.gz');
set local "request.jwt.claims" = '';
set local "storage.operation" = '';

-- 2. s: a signed upload is the owner's write.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a005'),
  'under_review',
  'signed upload (auth.uid() null, owner_id the runner): the effort goes under review'
);

-- 3. s: logged as a system decision.
select results_eq(
  $$ select l.old_state, l.new_state, l.decided_by::text
       from private.segment_effort_state_log l
       join global_segment_efforts e on e.id = l.effort_id
      where e.run_id = 'e7e7e7e7-0000-0000-0000-00000001a005' $$,
  $$ values ('ok'::text, 'under_review'::text, null::text) $$,
  'signed upload: the log records ok -> under_review with a null decider'
);

-- 4. v: the service role's upsert is not reviewed.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a006'),
  'ok',
  'service-role upsert keeping the runner''s owner_id: the effort stays ok'
);

-- 5. d: delete then re-upload.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a00d'),
  'under_review',
  'owner delete and re-upload of different bytes: the effort goes under review'
);

-- 6. n: an insert with no eTag counts as a change.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a007'),
  'under_review',
  'owner insert with no eTag: the effort goes under review'
);

-- 7. h: no hash row, compared against the replaced scored object.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a008'),
  'under_review',
  'run scored before the hash table (no hash row): an owner rewrite goes under review'
);

-- 8. b: held.
select is(
  (select state from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a00b'),
  'under_review',
  'owner rewrite of a park course run: the effort goes under review'
);

-- 9. b: the badge it alone earned is revoked.
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000e7101' and badge_key = 'park_courses'),
  0,
  'owner rewrite of a park course run: park_courses bronze is revoked'
);

-- 10. b: one off-board notice.
select is(
  (select count(*)::int from notifications
    where user_id = '00000000-0000-0000-0000-0000000e7101' and kind = 'effort_off_board'
      and run_id = 'e7e7e7e7-0000-0000-0000-00000001a00b'),
  1,
  'owner rewrite of a park course run: the runner gets one effort_off_board notice'
);

-- ── An admin excludes the held effort; a leftover award is taken back ──

insert into achievements (user_id, badge_key, tier, source_kind)
values ('00000000-0000-0000-0000-0000000e7101', 'park_courses', 'bronze', 'segment');

-- The admin cannot read another runner's held effort, so its id is carried in.
select set_config('trro.effort_b',
  (select id::text from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a00b'), true);
select set_config('trro.effort_s',
  (select id::text from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a005'), true);
select set_config('trro.effort_v',
  (select id::text from global_segment_efforts where run_id = 'e7e7e7e7-0000-0000-0000-00000001a006'), true);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e7102","role":"authenticated"}';

-- 11.
select is(
  admin_set_segment_effort_state(
    current_setting('trro.effort_b')::uuid,
    'excluded', 'The rewritten track does not match the recording.'),
  'excluded',
  'admin exclude of a held effort: the state moves to excluded'
);

-- 12. A reason that is only whitespace (newline and tab included) is refused.
select throws_ok(
  format('select admin_set_segment_effort_state(%L, %L, %L)',
    current_setting('trro.effort_s'),
    'excluded', E' \n\t \r\n '),
  '22023', null,
  'set_segment_effort_state: a whitespace-only reason is refused'
);

-- 13. The limit is 500 characters, not bytes.
select is(
  admin_set_segment_effort_state(
    current_setting('trro.effort_s')::uuid,
    'excluded', repeat('é', 500)),
  'excluded',
  'set_segment_effort_state: a 500-character multibyte reason is accepted'
);

reset role;
set local "request.jwt.claims" = '';

-- 14. The exclude revoked the award still present.
select is(
  (select count(*)::int from achievements
    where user_id = '00000000-0000-0000-0000-0000000e7101' and badge_key = 'park_courses'),
  0,
  'admin exclude after a hold: an award the effort alone earned that is still present is revoked'
);

-- 15. No second notice.
select is(
  (select count(*)::int from notifications
    where user_id = '00000000-0000-0000-0000-0000000e7101' and kind = 'effort_off_board'
      and run_id = 'e7e7e7e7-0000-0000-0000-00000001a00b'),
  1,
  'admin exclude after a hold: no second effort_off_board notice'
);

-- 16. The log: the system hold, then the admin, with no probe rows.
select results_eq(
  $$ select l.old_state, l.new_state, l.decided_by::text
       from private.segment_effort_state_log l
       join global_segment_efforts e on e.id = l.effort_id
      where e.run_id = 'e7e7e7e7-0000-0000-0000-00000001a00b'
      order by l.id $$,
  $$ values ('ok'::text, 'under_review'::text, null::text),
            ('under_review', 'excluded', '00000000-0000-0000-0000-0000000e7102') $$,
  'hold then exclude: the log holds the system hold and the admin decision only'
);

-- ── A runner cannot reach the private writer or the hash table ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e7101","role":"authenticated"}';

-- 17.
select throws_ok(
  format('select private.set_segment_effort_state(%L, %L, %L)',
    current_setting('trro.effort_v'),
    'ok', 'Restoring my own time.'),
  '42501', null,
  'a runner cannot execute private.set_segment_effort_state'
);

-- 18.
select throws_ok(
  $$ select * from private.run_track_scored_hash $$,
  '42501', null,
  'a runner cannot select private.run_track_scored_hash'
);

reset role;

select * from finish();
rollback;
