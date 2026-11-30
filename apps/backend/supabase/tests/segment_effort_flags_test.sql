-- "Flag this time" on a park course board entry (issue #1455 Phase 2,
-- decisions § 2634, migration 20280109230000).
--
-- Runner R has one ok effort E on a park course. Four other runners (F1-F4)
-- flag it. Anonymous callers and R themself are refused; F1's second flag is
-- refused; a note is required. The third distinct flag (the threshold) puts E
-- under review with a null decider and a notice to R; after that the time is
-- off the board and a fourth flag answers "not found". Nobody but the flagger
-- reads a flag: not R, not the public.

begin;

select plan(21);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000f1a00', 'authenticated', 'authenticated', 'flagx-runner@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a01', 'authenticated', 'authenticated', 'flagx-one@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a02', 'authenticated', 'authenticated', 'flagx-two@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a03', 'authenticated', 'authenticated', 'flagx-three@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a04', 'authenticated', 'authenticated', 'flagx-four@sef.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000f1a00', 'Flagx Runner'),
  ('00000000-0000-0000-0000-0000000f1a01', 'Flagx One'),
  ('00000000-0000-0000-0000-0000000f1a02', 'Flagx Two'),
  ('00000000-0000-0000-0000-0000000f1a03', 'Flagx Three'),
  ('00000000-0000-0000-0000-0000000f1a04', 'Flagx Four');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('f1a1f1a1-0000-0000-0000-0000000000e1', 'Flagx Loop',
        '[{"lat":37.6,"lng":-77.6},{"lat":37.604,"lng":-77.6}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('f1a1f1a1-0000-0000-0000-0000000000a1', 'flagx-state-park', 'Flagx State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('f1a1f1a1-0000-0000-0000-0000000000c1', 'f1a1f1a1-0000-0000-0000-0000000000a1',
        'f1a1f1a1-0000-0000-0000-0000000000e1', 'flagx-loop', 'loop', 'osm');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values ('f1a2f1a2-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000f1a00', '2026-10-15T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}');

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('f1a3f1a3-0000-0000-0000-0000000000f1', 'f1a1f1a1-0000-0000-0000-0000000000e1',
        'f1a2f1a2-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000f1a00', 300, '2026-10-15T14:05:00Z');

-- ── Anonymous ──

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';

-- 1.
select throws_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'Too fast for this hill.') $$,
  '42501', null,
  'flag_segment_effort: an anonymous caller is refused'
);

reset role;

-- ── The owner ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a00","role":"authenticated"}';

-- 2.
select throws_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'My own time.') $$,
  '22023', 'flag_segment_effort: cannot flag your own time',
  'flag_segment_effort: a runner cannot flag their own time'
);

reset role;

-- ── F1 flags ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a01","role":"authenticated"}';

-- 3.
select throws_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', '   ') $$,
  '22023', 'flag_segment_effort: a note of 1 to 500 characters is required',
  'flag_segment_effort: a blank note is refused'
);

-- 4.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', '  Faster than the course record by minutes.  ') $$,
  'flag_segment_effort: another runner flags an ok board time'
);

-- 5. The flagger reads their own flag back, as a questionable-data report.
select results_eq(
  $$ select target_kind, reason, notes, status from reports
      where target_id = 'f1a3f1a3-0000-0000-0000-0000000000f1' $$,
  $$ values ('segment_effort'::text, 'questionable_data'::text,
             'Faster than the course record by minutes.'::text, 'pending'::text) $$,
  'the flag is a pending segment_effort report with the questionable_data reason and the trimmed note'
);

-- 6.
select throws_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'Again.') $$,
  '23505', 'flag_segment_effort: already flagged',
  'flag_segment_effort: a second pending flag from the same runner is refused'
);

-- 7. The general report path does not take the kind.
select throws_ok(
  $$ select submit_report('segment_effort', 'f1a3f1a3-0000-0000-0000-0000000000f1', 'other', null) $$,
  '22023', null,
  'submit_report: refuses the segment_effort kind'
);

reset role;

-- ── F2 flags: still under the threshold ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a02","role":"authenticated"}';

-- 8.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'GPS jumps across the lake.') $$,
  'flag_segment_effort: a second runner flags the time'
);

reset role;

-- 9.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f1'),
  'ok',
  'two distinct flags leave the time on the board'
);

-- ── F3 flags: the threshold ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a03","role":"authenticated"}';

-- 10.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'Looks like a bike ride.') $$,
  'flag_segment_effort: a third runner flags the time'
);

reset role;

-- 11.
select results_eq(
  $$ select state, state_reason from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f1' $$,
  $$ values ('under_review'::text,
             'This time is off the board while it is checked, because other runners questioned it.'::text) $$,
  'the third distinct flag puts the time under review with the plain reason'
);

-- 12. The decision names no flagger.
select results_eq(
  $$ select new_state, decided_by from private.segment_effort_state_log
      where effort_id = 'f1a3f1a3-0000-0000-0000-0000000000f1' and new_state = 'under_review' $$,
  $$ values ('under_review'::text, null::uuid) $$,
  'the state log records the hold with a null decider'
);

-- 13. The runner is told, by a notice with no actor.
select results_eq(
  $$ select kind, actor_id from notifications
      where user_id = '00000000-0000-0000-0000-0000000f1a00' and kind = 'effort_off_board' $$,
  $$ values ('effort_off_board'::text, null::uuid) $$,
  'the runner gets one effort_off_board notice, naming no actor'
);

-- 14. Three pending flags exist (positive control for the refusals below).
select is(
  (select count(*)::int from reports
    where target_kind = 'segment_effort' and target_id = 'f1a3f1a3-0000-0000-0000-0000000000f1'),
  3,
  'fixture: three pending flags exist on the time'
);

-- ── What the runner and the public read ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a00","role":"authenticated"}';

-- 15.
-- refusal: reports are self-read only, so the flagged runner reads no flag
select is_empty(
  $$ select 1 from reports where target_id = 'f1a3f1a3-0000-0000-0000-0000000000f1' $$,
  'the runner cannot read the flags on their time'
);

-- 16. The runner still sees their own time, with its state.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f1'),
  'under_review',
  'the runner sees their held time and its state'
);

reset role;

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';

-- 17.
-- refusal: anon reads no flag
select is_empty(
  $$ select 1 from reports where target_id = 'f1a3f1a3-0000-0000-0000-0000000000f1' $$,
  'the public cannot read the flags'
);

reset role;

-- F2 reads only their own flag, not F1's or F3's.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a02","role":"authenticated"}';

-- 18.
select is(
  (select count(*)::int from reports where target_id = 'f1a3f1a3-0000-0000-0000-0000000000f1'),
  1,
  'a flagger reads only their own flag, not the other flaggers'''
);

reset role;

-- ── A held time is off the board ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a04","role":"authenticated"}';

-- 19.
select throws_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'Late to the party.') $$,
  '02000', 'flag_segment_effort: time not found',
  'flag_segment_effort: a time no longer on the board answers not found'
);

reset role;

-- ── The constraint ties the kind to the reason ──

-- 20.
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values ('00000000-0000-0000-0000-0000000f1a04', 'segment_effort',
             'f1a3f1a3-0000-0000-0000-0000000000f1', 'spam') $$,
  '23514', null,
  'reports_segment_effort_check: a flagged time carries only questionable_data'
);

-- 21.
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values ('00000000-0000-0000-0000-0000000f1a04', 'user',
             '00000000-0000-0000-0000-0000000f1a00', 'questionable_data') $$,
  '23514', null,
  'reports_segment_effort_check: questionable_data is a flagged time''s reason only'
);

select * from finish();
rollback;
