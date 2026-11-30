-- "Flag this time" on a park course board entry (issue #1455 Phase 2,
-- decisions § 2634, migration 20280109230000).
--
-- Runner R has one ok effort E on a park course, and a second one, E2, on a
-- private run. Other runners (F1-F6) flag them. Anonymous callers and R themself are refused; F1's second flag is
-- refused; a note is required. The third distinct flag (the threshold) puts E
-- under review with a null decider and a notice to R; after that the time is
-- off the board and a fourth flag answers "not found". Nobody but the flagger
-- reads a flag: not R, not the public. After a restore the old pending flags
-- do not hold E again; three new distinct flags do. E2's run is not visible
-- to the flagger, so it answers "not found" too.
--
-- Only vetted flaggers count (decisions § 2634 as amended, migration
-- 20280110140002): F1-F6 and D each have 5 public runs, auto_hide_target's
-- rule. On a third effort E3, three unvetted runners (U1-U3) flag and E3
-- stays on the board; D flags and then deletes their account, and two
-- vetted flags beside D's orphaned one leave it on the board while a third
-- vetted flag holds it.

begin;

select plan(44);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000f1a00', 'authenticated', 'authenticated', 'flagx-runner@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a01', 'authenticated', 'authenticated', 'flagx-one@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a02', 'authenticated', 'authenticated', 'flagx-two@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a03', 'authenticated', 'authenticated', 'flagx-three@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a04', 'authenticated', 'authenticated', 'flagx-four@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a05', 'authenticated', 'authenticated', 'flagx-five@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a06', 'authenticated', 'authenticated', 'flagx-six@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a07', 'authenticated', 'authenticated', 'flagx-new-one@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a08', 'authenticated', 'authenticated', 'flagx-new-two@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a09', 'authenticated', 'authenticated', 'flagx-new-three@sef.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000f1a0a', 'authenticated', 'authenticated', 'flagx-leaver@sef.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000f1a00', 'Flagx Runner'),
  ('00000000-0000-0000-0000-0000000f1a01', 'Flagx One'),
  ('00000000-0000-0000-0000-0000000f1a02', 'Flagx Two'),
  ('00000000-0000-0000-0000-0000000f1a03', 'Flagx Three'),
  ('00000000-0000-0000-0000-0000000f1a04', 'Flagx Four'),
  ('00000000-0000-0000-0000-0000000f1a05', 'Flagx Five'),
  ('00000000-0000-0000-0000-0000000f1a06', 'Flagx Six'),
  ('00000000-0000-0000-0000-0000000f1a07', 'Flagx New One'),
  ('00000000-0000-0000-0000-0000000f1a08', 'Flagx New Two'),
  ('00000000-0000-0000-0000-0000000f1a09', 'Flagx New Three'),
  ('00000000-0000-0000-0000-0000000f1a0a', 'Flagx Leaver');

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
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
       ('f1a2f1a2-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000f1a00', '2026-10-16T14:00:00Z',
        5000, 1200, 'app', 'run', false, '{"activity_type":"run"}'),
       ('f1a2f1a2-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000000f1a00', '2026-10-17T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}');

-- F1-F6 and D are vetted flaggers (5 public runs each, auto_hide_target's
-- rule); U1-U3 have none.
insert into runs (user_id, started_at, distance_m, duration_s, source, is_public, metadata)
select v.uid, now(), 1000, 300, 'app', true, '{"activity_type":"run"}'::jsonb
from (values
  ('00000000-0000-0000-0000-0000000f1a01'::uuid),
  ('00000000-0000-0000-0000-0000000f1a02'::uuid),
  ('00000000-0000-0000-0000-0000000f1a03'::uuid),
  ('00000000-0000-0000-0000-0000000f1a04'::uuid),
  ('00000000-0000-0000-0000-0000000f1a05'::uuid),
  ('00000000-0000-0000-0000-0000000f1a06'::uuid),
  ('00000000-0000-0000-0000-0000000f1a0a'::uuid)
) as v(uid), generate_series(1, 5);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values ('f1a3f1a3-0000-0000-0000-0000000000f1', 'f1a1f1a1-0000-0000-0000-0000000000e1',
        'f1a2f1a2-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000f1a00', 300, '2026-10-15T14:05:00Z'),
       ('f1a3f1a3-0000-0000-0000-0000000000f2', 'f1a1f1a1-0000-0000-0000-0000000000e1',
        'f1a2f1a2-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000f1a00', 290, '2026-10-16T14:05:00Z'),
       ('f1a3f1a3-0000-0000-0000-0000000000f3', 'f1a1f1a1-0000-0000-0000-0000000000e1',
        'f1a2f1a2-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000000f1a00', 310, '2026-10-17T14:05:00Z');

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
  'P0002', 'flag_segment_effort: time not found',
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

-- ── A restore: only flags filed since count ──

-- The first three flags were filed before the restore.
update reports set created_at = created_at - interval '1 hour'
 where target_kind = 'segment_effort' and target_id = 'f1a3f1a3-0000-0000-0000-0000000000f1';

-- 22.
select is(
  private.set_segment_effort_state('f1a3f1a3-0000-0000-0000-0000000000f1', 'ok', 'Checked: the time is real.'),
  'ok',
  'an admin-path restore returns the time to the board'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a04","role":"authenticated"}';

-- 23.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'Still looks too fast.') $$,
  'flag_segment_effort: a new runner flags the restored time'
);

reset role;

-- 24. Three old pending flags plus one new one: only the new one counts.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f1'),
  'ok',
  'the pending flags from before the restore do not hold the time again'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a05","role":"authenticated"}';

-- 25.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'The GPS cut the corner.') $$,
  'flag_segment_effort: a second new runner flags the restored time'
);

reset role;

-- 26.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f1'),
  'ok',
  'two flags since the restore leave the time on the board'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a06","role":"authenticated"}';

-- 27.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f1', 'Faster than the record.') $$,
  'flag_segment_effort: a third new runner flags the restored time'
);

reset role;

-- 28.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f1'),
  'under_review',
  'three new distinct flags since the restore hold the time again'
);

-- 29. Each of the three new calls filed its own pending flag.
select results_eq(
  $$ select reporter_id from reports
      where target_kind = 'segment_effort'
        and target_id = 'f1a3f1a3-0000-0000-0000-0000000000f1'
        and status = 'pending'
        and created_at > now() - interval '1 minute'
      order by reporter_id $$,
  $$ values ('00000000-0000-0000-0000-0000000f1a04'::uuid),
            ('00000000-0000-0000-0000-0000000f1a05'::uuid),
            ('00000000-0000-0000-0000-0000000f1a06'::uuid) $$,
  'the three flags since the restore are each a pending report'
);

-- ── A run the caller cannot see ──

-- 30. E2 would count on the boards; only its run's visibility keeps it off.
select ok(
  private.effort_counts_on_boards('f1a2f1a2-0000-0000-0000-00000000a002', 'ok'),
  'fixture: the private run''s time counts on boards for its owner'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a01","role":"authenticated"}';

-- 31.
select throws_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f2', 'Never seen this run.') $$,
  'P0002', 'flag_segment_effort: time not found',
  'flag_segment_effort: a time on a run the caller cannot see answers not found'
);

reset role;

-- ── Only vetted flaggers count ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a07","role":"authenticated"}';

-- 32.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f3', 'Too fast.') $$,
  'flag_segment_effort: an unvetted runner flags E3'
);

reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a08","role":"authenticated"}';

-- 33.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f3', 'GPS jump.') $$,
  'flag_segment_effort: a second unvetted runner flags E3'
);

reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a09","role":"authenticated"}';

-- 34.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f3', 'Looks like a ride.') $$,
  'flag_segment_effort: a third unvetted runner flags E3'
);

reset role;

-- 35. The three unvetted flags were filed (positive control for 36).
select is(
  (select count(*)::int from reports
    where target_kind = 'segment_effort' and target_id = 'f1a3f1a3-0000-0000-0000-0000000000f3'
      and status = 'pending'),
  3,
  'fixture: three pending flags from unvetted runners exist on E3'
);

-- 36.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f3'),
  'ok',
  'three flags from unvetted runners leave the time on the board'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a0a","role":"authenticated"}';

-- 37.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f3', 'Cut the corner.') $$,
  'flag_segment_effort: a vetted runner D flags E3'
);

reset role;

delete from auth.users where id = '00000000-0000-0000-0000-0000000f1a0a';

-- 38. D's flag outlives the account, with a null reporter.
select is(
  (select count(*)::int from reports
    where target_kind = 'segment_effort' and target_id = 'f1a3f1a3-0000-0000-0000-0000000000f3'
      and status = 'pending' and reporter_id is null),
  1,
  'fixture: the deleted runner''s flag is still pending, with no reporter'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a01","role":"authenticated"}';

-- 39.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f3', 'Faster than the record.') $$,
  'flag_segment_effort: vetted F1 flags E3'
);

reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a02","role":"authenticated"}';

-- 40.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f3', 'Too quick for the hills.') $$,
  'flag_segment_effort: vetted F2 flags E3'
);

reset role;

-- 41.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f3'),
  'ok',
  'two vetted flags beside a deleted runners flag leave the time on the board'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000f1a03","role":"authenticated"}';

-- 42.
select lives_ok(
  $$ select flag_segment_effort('f1a3f1a3-0000-0000-0000-0000000000f3', 'Not on foot.') $$,
  'flag_segment_effort: vetted F3 flags E3'
);

reset role;

-- 43.
select is(
  (select state from global_segment_efforts where id = 'f1a3f1a3-0000-0000-0000-0000000000f3'),
  'under_review',
  'three vetted flags hold the time'
);

-- 44. Every flag on E3 is its own pending report: the unvetted three, the
-- deleted runner's (no reporter) and the three vetted ones.
select results_eq(
  $$ select reporter_id from reports
      where target_kind = 'segment_effort'
        and target_id = 'f1a3f1a3-0000-0000-0000-0000000000f3'
        and status = 'pending'
      order by reporter_id nulls last $$,
  $$ values ('00000000-0000-0000-0000-0000000f1a01'::uuid),
            ('00000000-0000-0000-0000-0000000f1a02'::uuid),
            ('00000000-0000-0000-0000-0000000f1a03'::uuid),
            ('00000000-0000-0000-0000-0000000f1a07'::uuid),
            ('00000000-0000-0000-0000-0000000f1a08'::uuid),
            ('00000000-0000-0000-0000-0000000f1a09'::uuid),
            (null::uuid) $$,
  'E3 holds seven pending flags, one per runner, the deleted runner''s with no reporter'
);

select * from finish();
rollback;
