-- Pins migration 20280131130000_run_park_courses_scored.sql (issue #1584): the
-- server-written fact that a run has been scored against park courses. Who
-- writes run_track_extents.courses_scored_at, what run_park_courses_scored
-- answers for the owner at each step of a pass, and that no client role can
-- read another runner's answer or write the stamp.

begin;
select plan(26);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('c5000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
   'scored-owner@rpcs.local', '', now(), now()),
  ('c5000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated',
   'scored-other@rpcs.local', '', now(), now());
insert into user_profiles (id, display_name)
values
  ('c5000000-0000-0000-0000-0000000000a1', 'Scored Owner'),
  ('c5000000-0000-0000-0000-0000000000b2', 'Scored Other');
select tests.confirm_consent();

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, is_public)
values
  ('c5b00000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-0000000000a1',
   '2026-09-01 09:00:00+00', 5000, 1800, 'app', 'run',
   'c5000000-0000-0000-0000-0000000000a1/c5b00000-0000-0000-0000-000000000001.json.gz', true),
  ('c5b00000-0000-0000-0000-000000000002', 'c5000000-0000-0000-0000-0000000000a1',
   '2026-09-02 09:00:00+00', 5000, 1800, 'app', 'run',
   'c5000000-0000-0000-0000-0000000000a1/c5b00000-0000-0000-0000-000000000002.json.gz', false);
insert into storage.objects (bucket_id, name, version) values
  ('runs', 'c5000000-0000-0000-0000-0000000000a1/c5b00000-0000-0000-0000-000000000001.json.gz', 'v1'),
  ('runs', 'c5000000-0000-0000-0000-0000000000a1/c5b00000-0000-0000-0000-000000000002.json.gz', 'v1');

create function pg_temp.owner_sees(p_run uuid) returns boolean language plpgsql as $$
declare v boolean;
begin
  set local role authenticated;
  perform set_config('request.jwt.claims',
    '{"sub":"c5000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);
  v := public.run_park_courses_scored(p_run);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- ── before any pass ───────────────────────────────────────────────────────

select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), false,
  'a run the server has not scored is not scored');

select is(
  record_park_course_attempts('c5b00000-0000-0000-0000-000000000001', 'v1', 4, '[]'::jsonb),
  'recorded', 'attempts can be recorded with no times pass before them');
select is(
  (select count(*)::int from run_track_extents where run_id = 'c5b00000-0000-0000-0000-000000000001'),
  0, 'recording attempts alone creates no scoring row');
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), false,
  'attempts with no times pass are not a scored run');

-- ── the times commit, the attempts have not ───────────────────────────────

select is(
  record_segment_match('c5b00000-0000-0000-0000-000000000001', 'v1', 37.0, -77.0, 37.01, -76.99,
                       '{}'::uuid[], '[]'::jsonb),
  'recorded', 'the times pass records, matching no course');
select is(
  (select courses_scored_at from run_track_extents where run_id = 'c5b00000-0000-0000-0000-000000000001'),
  null::timestamptz, 'the times pass alone does not stamp courses_scored_at');
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), false,
  'between the times and the attempts the run is not yet scored');

-- ── the attempts commit: scored, matched no course ────────────────────────

select is(
  record_park_course_attempts('c5b00000-0000-0000-0000-000000000001', 'v1', 4, '[]'::jsonb),
  'recorded', 'the attempts write ends the pass');
select ok(
  (select courses_scored_at >= scored_at from run_track_extents
    where run_id = 'c5b00000-0000-0000-0000-000000000001'),
  'the attempts write stamps courses_scored_at at or after scored_at');
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), true,
  'a run scored onto no course and no attempt is scored');

-- ── a stale attempts write stamps nothing ─────────────────────────────────

select is(
  record_segment_match('c5b00000-0000-0000-0000-000000000002', 'v1', 37.0, -77.0, 37.01, -76.99,
                       '{}'::uuid[], '[]'::jsonb),
  'recorded', 'a second run''s times pass records');
select is(
  record_park_course_attempts('c5b00000-0000-0000-0000-000000000002', 'v0', 4, '[]'::jsonb),
  'stale', 'attempts for bytes no longer stored are refused');
select is(
  (select courses_scored_at from run_track_extents where run_id = 'c5b00000-0000-0000-0000-000000000002'),
  null::timestamptz, 'a refused attempts write leaves courses_scored_at unset');

-- ── the attempts write never landed, or the run predates the column ───────

update run_track_extents set scored_at = now() - interval '6 minutes'
 where run_id = 'c5b00000-0000-0000-0000-000000000002';
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000002'), true,
  'times scored over five minutes ago count as scored with no attempts stamp');

-- ── a pass that scored under another activity type (20280623100000) ───────

update runs set activity_type = 'cycle' where id = 'c5b00000-0000-0000-0000-000000000001';
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), true,
  'a pass that named no type is answered as before, whatever the type is now');
select is(
  record_segment_match('c5b00000-0000-0000-0000-000000000001', 'v1', 37.0, -77.0, 37.01, -76.99,
                       '{}'::uuid[], '[]'::jsonb, 'cycle'),
  'recorded', 'a pass under the type the run has records');
select record_park_course_attempts('c5b00000-0000-0000-0000-000000000001', 'v1', 4, '[]'::jsonb);
update run_track_extents set scored_at = scored_at - interval '1 minute'
 where run_id = 'c5b00000-0000-0000-0000-000000000001';
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), true,
  'and the run reads as scored');

update runs set activity_type = 'run' where id = 'c5b00000-0000-0000-0000-000000000001';
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), false,
  'a type changed since the pass is not scored until its own pass');
select is(
  record_segment_match('c5b00000-0000-0000-0000-000000000001', 'v1', 37.0, -77.0, 37.01, -76.99,
                       '{}'::uuid[], '[]'::jsonb, 'cycle'),
  'stale', 'a pass that read the old type is refused once the change is saved');
select ok(
  (select scored_at < now() and scored_activity_type = 'cycle' from run_track_extents
    where run_id = 'c5b00000-0000-0000-0000-000000000001'),
  'and the refused pass stamps nothing');
select is(
  record_segment_match('c5b00000-0000-0000-0000-000000000001', 'v1', 37.0, -77.0, 37.01, -76.99,
                       '{}'::uuid[], '[]'::jsonb, 'run'),
  'recorded', 'the queued pass under the new type records');
select record_park_course_attempts('c5b00000-0000-0000-0000-000000000001', 'v1', 4, '[]'::jsonb);
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), true,
  'and the run is scored again');

-- ── a rewritten track is not scored until its own pass ────────────────────

update storage.objects set version = 'v2'
 where bucket_id = 'runs'
   and name = 'c5000000-0000-0000-0000-0000000000a1/c5b00000-0000-0000-0000-000000000001.json.gz';
select is(pg_temp.owner_sees('c5b00000-0000-0000-0000-000000000001'), false,
  'a track stored after the pass is not scored');

-- ── nobody else, and no client write ──────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c5000000-0000-0000-0000-0000000000b2","role":"authenticated"}';

select is(run_park_courses_scored('c5b00000-0000-0000-0000-000000000002'), false,
  'another runner is told nothing about a run that is not theirs');
select throws_ok(
  $$ update run_track_extents set courses_scored_at = now() $$,
  '42501', null, 'no client role can write the stamp');
select throws_ok(
  $$ update run_track_extents set scored_activity_type = 'run' $$,
  '42501', null, 'no client role can write the type a pass scored under');

reset role;

select * from finish();
rollback;
