-- A person decides a runner's appeal, the runner is told, and the card reads
-- where it stands (issue #1455, decisions § 2669, migration 20280115100000).
--
-- Runner R owns EX (excluded) and UR (under review) on one park course. R
-- appeals both, EX with no note. Another runner and R are refused the admin
-- decision. The queue's generic resolve closes no appeal, and a direct
-- state change is refused while one is pending. The admin restores EX: it is ok, the appeal is closed as
-- reviewed with the reason, and R gets 'effort_back_on_board'. The admin
-- keeps UR: it is excluded with the admin's reason, the appeal is closed as
-- dismissed, R gets 'effort_off_board', the card reads 'reviewed', and a new
-- appeal is refused until the time sees another decision, after which R may
-- ask again. Nobody but R reads the appeal state.

begin;

select plan(22);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000ad900', 'authenticated', 'authenticated', 'appeald-runner@sea.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ad901', 'authenticated', 'authenticated', 'appeald-other@sea.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ad902', 'authenticated', 'authenticated', 'appeald-admin@sea.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000ad900', 'Appeald Runner'),
  ('00000000-0000-0000-0000-0000000ad901', 'Appeald Other'),
  ('00000000-0000-0000-0000-0000000ad902', 'Appeald Admin');

insert into app_admins (user_id) values ('00000000-0000-0000-0000-0000000ad902');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('ad9aad9a-0000-0000-0000-0000000000e1', 'Appeald Loop',
        '[{"lat":37.6,"lng":-77.6},{"lat":37.604,"lng":-77.6}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('ad9aad9a-0000-0000-0000-0000000000a1', 'appeald-state-park', 'Appeald State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('ad9aad9a-0000-0000-0000-0000000000c1', 'ad9aad9a-0000-0000-0000-0000000000a1',
        'ad9aad9a-0000-0000-0000-0000000000e1', 'appeald-loop', 'loop', 'osm');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values ('ad9bad9b-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ad900', '2026-10-15T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
       ('ad9bad9b-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000ad900', '2026-10-16T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}');

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
values ('ad9cad9c-0000-0000-0000-0000000000e1', 'ad9aad9a-0000-0000-0000-0000000000e1',
        'ad9bad9b-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ad900', 300, '2026-10-15T14:05:00Z',
        'excluded', 'It looks like it was recorded on a bike.'),
       ('ad9cad9c-0000-0000-0000-0000000000e2', 'ad9aad9a-0000-0000-0000-0000000000e1',
        'ad9bad9b-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000ad900', 310, '2026-10-16T14:05:00Z',
        'under_review', 'This time is off the board while it is checked.');

-- ── The runner appeals both ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ad900","role":"authenticated"}';

-- 1.
select lives_ok(
  $$ select appeal_segment_effort('ad9cad9c-0000-0000-0000-0000000000e1', '   ') $$,
  'appeal_segment_effort: an appeal with no note is filed'
);

-- 2.
select is(
  (select notes from reports where target_id = 'ad9cad9c-0000-0000-0000-0000000000e1' and reason = 'appeal'),
  null,
  'a blank note is stored as no note'
);

-- 3.
select lives_ok(
  $$ select appeal_segment_effort('ad9cad9c-0000-0000-0000-0000000000e2', 'Normal effort.') $$,
  'appeal_segment_effort: the under-review time is appealed'
);

-- 4. The card reads both appeals as pending.
select results_eq(
  $$ select effort_id::text, appeal_status
       from run_park_course_times('ad9bad9b-0000-0000-0000-00000000a001')
     union all
     select effort_id::text, appeal_status
       from run_park_course_times('ad9bad9b-0000-0000-0000-00000000a002') $$,
  $$ values ('ad9cad9c-0000-0000-0000-0000000000e1'::text, 'pending'::text),
            ('ad9cad9c-0000-0000-0000-0000000000e2'::text, 'pending'::text) $$,
  'run_park_course_times: the owner reads each appeal as pending'
);

-- 5. The runner cannot decide their own appeal.
select throws_ok(
  $$ select admin_decide_segment_effort_appeal('ad9cad9c-0000-0000-0000-0000000000e1', true, 'Mine is fine.') $$,
  '42501', 'admin_decide_segment_effort_appeal: not authorized',
  'admin_decide_segment_effort_appeal: a non-admin is refused'
);

reset role;

-- ── Another runner sees nothing ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ad901","role":"authenticated"}';

-- 6.
select is(
  private.segment_effort_appeal_status('ad9cad9c-0000-0000-0000-0000000000e1'),
  null,
  'segment_effort_appeal_status: another runner reads no appeal state'
);

-- 7.
select is_empty(
  $$ select 1 from reports where reason = 'appeal'
       and target_id in ('ad9cad9c-0000-0000-0000-0000000000e1', 'ad9cad9c-0000-0000-0000-0000000000e2') $$,
  'reports: another runner reads no appeal row'
);

reset role;

-- ── The admin decides ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ad902","role":"authenticated"}';

-- 8a. The queue's generic resolve leaves the appeal to its decision.
select is(
  resolve_target_reports('segment_effort', 'ad9cad9c-0000-0000-0000-0000000000e1', 'dismissed', 'Looked fine.'),
  0,
  'resolve_target_reports: the generic resolve closes no appeal'
);

-- 8b. Read as the owner: an admin is not the reporter, so RLS hides the
--     report row from them and this would read NULL whatever its status.
reset role;
select is(
  (select status from reports where target_id = 'ad9cad9c-0000-0000-0000-0000000000e1' and reason = 'appeal'),
  'pending',
  'the appeal is still pending after a generic resolve'
);
set local role authenticated;

-- 8c. A direct state change cannot bypass the pending appeal either.
select throws_ok(
  $$ select admin_set_segment_effort_state('ad9cad9c-0000-0000-0000-0000000000e1', 'ok', 'Restored.') $$,
  '22023', 'admin_set_segment_effort_state: the runner''s appeal is pending; answer it instead',
  'admin_set_segment_effort_state: refused while the runner''s appeal is pending'
);

-- 8d. ... and leaves the time as it was (read as the owner: an excluded time
--     is hidden from every reader but its runner).
reset role;
select is(
  (select state from global_segment_efforts where id = 'ad9cad9c-0000-0000-0000-0000000000e1'),
  'excluded',
  'the refused state change left EX excluded'
);
set local role authenticated;

-- 8.
select results_eq(
  $$ select notes from admin_segment_effort_appeal('ad9cad9c-0000-0000-0000-0000000000e2') $$,
  $$ values ('Normal effort.'::text) $$,
  'admin_segment_effort_appeal: the admin reads the pending appeal and its note'
);

-- 9.
select throws_ok(
  $$ select admin_decide_segment_effort_appeal('ad9cad9c-0000-0000-0000-0000000000e1', true, '  ') $$,
  '22023', 'admin_decide_segment_effort_appeal: a reason of 1 to 500 characters is required',
  'admin_decide_segment_effort_appeal: a blank reason is refused'
);

-- 10.
select is(
  admin_decide_segment_effort_appeal('ad9cad9c-0000-0000-0000-0000000000e1', true, 'Checked: on foot.'),
  'ok',
  'admin_decide_segment_effort_appeal: restore puts EX back on the board'
);

-- 11.
select is(
  admin_decide_segment_effort_appeal('ad9cad9c-0000-0000-0000-0000000000e2', false, 'Faster than the course allows on foot.'),
  'excluded',
  'admin_decide_segment_effort_appeal: keep leaves UR off the board as excluded'
);

-- 12. A decided appeal cannot be decided again.
select throws_ok(
  $$ select admin_decide_segment_effort_appeal('ad9cad9c-0000-0000-0000-0000000000e2', true, 'Again.') $$,
  'P0002', 'admin_decide_segment_effort_appeal: no pending appeal on this time',
  'admin_decide_segment_effort_appeal: a closed appeal is not decided twice'
);

reset role;

-- 13.
select results_eq(
  $$ select r.target_id::text, r.status, r.resolution, r.reviewed_by::text, e.state, e.state_reason
       from reports r join global_segment_efforts e on e.id = r.target_id
      where r.reason = 'appeal'
        and r.target_id in ('ad9cad9c-0000-0000-0000-0000000000e1', 'ad9cad9c-0000-0000-0000-0000000000e2')
      order by r.target_id $$,
  $$ values ('ad9cad9c-0000-0000-0000-0000000000e1'::text, 'reviewed'::text, 'Checked: on foot.'::text,
             '00000000-0000-0000-0000-0000000ad902'::text, 'ok'::text, null::text),
            ('ad9cad9c-0000-0000-0000-0000000000e2'::text, 'dismissed'::text, 'Faster than the course allows on foot.'::text,
             '00000000-0000-0000-0000-0000000ad902'::text, 'excluded'::text, 'Faster than the course allows on foot.'::text) $$,
  'each appeal is closed with the decision and its reason, and the time follows it'
);

-- 14. The runner is told both ways, through the existing notices.
select results_eq(
  $$ select run_id::text, kind from notifications
      where user_id = '00000000-0000-0000-0000-0000000ad900'
        and kind in ('effort_off_board', 'effort_back_on_board')
      order by run_id $$,
  $$ values ('ad9bad9b-0000-0000-0000-00000000a001'::text, 'effort_back_on_board'::text),
            ('ad9bad9b-0000-0000-0000-00000000a002'::text, 'effort_off_board'::text) $$,
  'the runner gets back-on-board for the restore and off-board for the keep'
);

-- ── The runner after the keep ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ad900","role":"authenticated"}';

-- 15.
select is(
  (select appeal_status from run_park_course_times('ad9bad9b-0000-0000-0000-00000000a002')),
  'reviewed',
  'run_park_course_times: the kept time reads as reviewed'
);

-- 16.
select throws_ok(
  $$ select appeal_segment_effort('ad9cad9c-0000-0000-0000-0000000000e2', 'Please look again.') $$,
  '22023', 'appeal_segment_effort: this time was already reviewed',
  'appeal_segment_effort: a reviewed time with no decision since is not appealed again'
);

reset role;

-- A later decision on the time (a hold) reopens the right to ask. Log rows
-- are dated by now(), shared by this transaction, so date this one later.
update private.segment_effort_state_log
   set decided_at = now() + interval '1 minute'
 where effort_id = 'ad9cad9c-0000-0000-0000-0000000000e2';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ad900","role":"authenticated"}';

-- 17.
select lives_ok(
  $$ select appeal_segment_effort('ad9cad9c-0000-0000-0000-0000000000e2', 'Please look again.') $$,
  'appeal_segment_effort: a decision after the review lets the runner ask again'
);

-- 18.
select is(
  (select count(*)::int from reports
    where target_id = 'ad9cad9c-0000-0000-0000-0000000000e2' and reason = 'appeal' and status = 'pending'),
  1,
  'the new appeal is a pending report beside the dismissed one'
);

reset role;

select * from finish();
rollback;
