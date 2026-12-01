-- "Ask for a review" on a runner's own off-board park course time (issue
-- #1455, decisions § 2635, migration 20280110120000).
--
-- Runner R owns three efforts on one park course: EX (excluded), UR (under
-- review) and OK (ok). R appeals EX and UR; a second appeal on EX
-- returns the pending one (decisions § 2669); an appeal on OK, a note
-- over 500 characters, another runner O's appeal on EX and an anonymous one
-- are refused. The appeal is a pending segment_effort report with the
-- 'appeal' reason; it changes no state; an admin sees it in the queue,
-- linked to the effort. An appeal is not a flag: on a restored time, the
-- owner's appeal plus two flags filed since the restore leave it ok, and a
-- third distinct flag holds it. The flaggers are vetted (5 public runs each,
-- the rule flag_segment_effort shares with auto_hide_target, 20280110140002).

begin;

select plan(24);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000ae900', 'authenticated', 'authenticated', 'appealx-runner@sea.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ae901', 'authenticated', 'authenticated', 'appealx-other@sea.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ae902', 'authenticated', 'authenticated', 'appealx-admin@sea.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000ae903', 'authenticated', 'authenticated', 'appealx-third@sea.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000ae900', 'Appealx Runner'),
  ('00000000-0000-0000-0000-0000000ae901', 'Appealx Other'),
  ('00000000-0000-0000-0000-0000000ae902', 'Appealx Admin'),
  ('00000000-0000-0000-0000-0000000ae903', 'Appealx Third');

insert into app_admins (user_id) values ('00000000-0000-0000-0000-0000000ae902');

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('ae9aae9a-0000-0000-0000-0000000000e1', 'Appealx Loop',
        '[{"lat":37.7,"lng":-77.7},{"lat":37.704,"lng":-77.7}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('ae9aae9a-0000-0000-0000-0000000000a1', 'appealx-state-park', 'Appealx State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('ae9aae9a-0000-0000-0000-0000000000c1', 'ae9aae9a-0000-0000-0000-0000000000a1',
        'ae9aae9a-0000-0000-0000-0000000000e1', 'appealx-loop', 'loop', 'osm');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values ('ae9bae9b-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ae900', '2026-10-15T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
       ('ae9bae9b-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000ae900', '2026-10-16T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}'),
       ('ae9bae9b-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000000ae900', '2026-10-17T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}');

-- O, the admin and the third runner are vetted flaggers.
insert into runs (user_id, started_at, distance_m, duration_s, source, is_public, metadata)
select v.uid, now(), 1000, 300, 'app', true, '{"activity_type":"run"}'::jsonb
from (values
  ('00000000-0000-0000-0000-0000000ae901'::uuid),
  ('00000000-0000-0000-0000-0000000ae902'::uuid),
  ('00000000-0000-0000-0000-0000000ae903'::uuid)
) as v(uid), generate_series(1, 5);

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
values ('ae9cae9c-0000-0000-0000-0000000000e1', 'ae9aae9a-0000-0000-0000-0000000000e1',
        'ae9bae9b-0000-0000-0000-00000000a001', '00000000-0000-0000-0000-0000000ae900', 300, '2026-10-15T14:05:00Z',
        'excluded', 'This time is off the board: it looks like it was recorded on a bike.'),
       ('ae9cae9c-0000-0000-0000-0000000000e2', 'ae9aae9a-0000-0000-0000-0000000000e1',
        'ae9bae9b-0000-0000-0000-00000000a002', '00000000-0000-0000-0000-0000000ae900', 310, '2026-10-16T14:05:00Z',
        'under_review', 'This time is off the board while it is checked.'),
       ('ae9cae9c-0000-0000-0000-0000000000e3', 'ae9aae9a-0000-0000-0000-0000000000e1',
        'ae9bae9b-0000-0000-0000-00000000a003', '00000000-0000-0000-0000-0000000ae900', 320, '2026-10-17T14:05:00Z',
        'ok', null);

-- ── Anonymous ──

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';

-- 1.
select throws_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e1', 'I ran it.') $$,
  '42501', null,
  'appeal_segment_effort: an anonymous caller is refused'
);

reset role;

-- ── Another runner ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae901","role":"authenticated"}';

-- 2.
select throws_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e1', 'Their time is fine.') $$,
  'P0002', 'appeal_segment_effort: time not found',
  'appeal_segment_effort: a runner cannot appeal someone else''s time'
);

reset role;

-- ── The owner ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae900","role":"authenticated"}';

-- 3. The note is optional (decisions § 2669) but bounded.
select throws_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e1', repeat('x', 501)) $$,
  '22023', 'appeal_segment_effort: the note is at most 500 characters',
  'appeal_segment_effort: a note over 500 characters is refused'
);

-- 4.
select lives_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e1', '  I ran this on foot; my watch was set to cycling.  ') $$,
  'appeal_segment_effort: the owner appeals their excluded time'
);

-- 5. The owner reads the appeal back as a pending appeal report.
select results_eq(
  $$ select target_kind, reason, notes, status from reports
      where target_id = 'ae9cae9c-0000-0000-0000-0000000000e1' $$,
  $$ values ('segment_effort'::text, 'appeal'::text,
             'I ran this on foot; my watch was set to cycling.'::text, 'pending'::text) $$,
  'the appeal is a pending segment_effort report with the appeal reason and the trimmed note'
);

-- 6. A second call while the appeal waits is the same appeal (§ 2669).
select is(
  appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e1', 'Again, please.'),
  (select id from reports where target_id = 'ae9cae9c-0000-0000-0000-0000000000e1' and reason = 'appeal'),
  'appeal_segment_effort: a second call while pending returns the pending appeal''s id'
);

-- 7.
select lives_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e2', 'This was a normal parkrun-pace effort.') $$,
  'appeal_segment_effort: the owner appeals their under-review time'
);

-- 8.
select throws_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e3', 'Nothing wrong here.') $$,
  '22023', 'appeal_segment_effort: only a time off the board can be appealed',
  'appeal_segment_effort: an ok time cannot be appealed'
);

-- 9. A missing effort answers "not found" too.
select throws_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000ff', 'Gone.') $$,
  'P0002', 'appeal_segment_effort: time not found',
  'appeal_segment_effort: an effort that does not exist is not found'
);

reset role;

-- ── Nothing changed by itself ──

-- 10.
select results_eq(
  $$ select id::text, state from global_segment_efforts
      where global_segment_id = 'ae9aae9a-0000-0000-0000-0000000000e1' order by id $$,
  $$ values ('ae9cae9c-0000-0000-0000-0000000000e1'::text, 'excluded'::text),
            ('ae9cae9c-0000-0000-0000-0000000000e2'::text, 'under_review'::text),
            ('ae9cae9c-0000-0000-0000-0000000000e3'::text, 'ok'::text) $$,
  'an appeal never changes the effort''s state'
);

-- 11. Only the owner's two appeals exist; nothing else was written for them.
select is(
  (select count(*)::int from reports
    where reporter_id = '00000000-0000-0000-0000-0000000ae900' and reason = 'appeal'),
  2,
  'the owner holds exactly two pending appeals'
);

-- 12. The pairing constraint: appeal is a segment_effort reason only.
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values ('00000000-0000-0000-0000-0000000ae900', 'run',
             'ae9bae9b-0000-0000-0000-00000000a001', 'appeal') $$,
  '23514', null,
  'reports_segment_effort_check: appeal is a segment_effort reason only'
);

-- 13. The general report path still refuses the kind.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae900","role":"authenticated"}';
select throws_ok(
  $$ select submit_report('segment_effort', 'ae9cae9c-0000-0000-0000-0000000000e3', 'other', null) $$,
  '22023', null,
  'submit_report: still refuses the segment_effort kind'
);
reset role;

-- ── The admin queue ──

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae902","role":"authenticated"}';

-- 14.
select results_eq(
  $$ select target_kind, (reasons ->> 'appeal')::int, page_id::text from fetch_pending_reports()
      where target_id = 'ae9cae9c-0000-0000-0000-0000000000e1' $$,
  $$ values ('segment_effort'::text, 1, 'ae9cae9c-0000-0000-0000-0000000000e1'::text) $$,
  'the admin queue lists the appeal under its reason, linked to the effort panel'
);

-- 15.
select results_eq(
  $$ select reason, notes from fetch_reports_for_target('segment_effort', 'ae9cae9c-0000-0000-0000-0000000000e2') $$,
  $$ values ('appeal'::text, 'This was a normal parkrun-pace effort.'::text) $$,
  'the admin detail shows the appeal and its note'
);

reset role;
set local "request.jwt.claims" = '';

-- ── An appeal is not a flag ──
-- Effort E4 is excluded; the owner appeals it; an admin-path restore puts it
-- back on the board. Every write below shares this transaction's now(), so
-- the appeal and the flags are all filed at or after the restore: if the
-- appeal counted, two flags would reach the threshold of three.

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public, metadata)
values ('ae9bae9b-0000-0000-0000-00000000a004', '00000000-0000-0000-0000-0000000ae900', '2026-10-18T14:00:00Z',
        5000, 1200, 'app', 'run', true, '{"activity_type":"run"}');

insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
values ('ae9cae9c-0000-0000-0000-0000000000e4', 'ae9aae9a-0000-0000-0000-0000000000e1',
        'ae9bae9b-0000-0000-0000-00000000a004', '00000000-0000-0000-0000-0000000ae900', 330, '2026-10-18T14:05:00Z',
        'excluded', 'This time is off the board: it looks like it was recorded on a bike.');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae900","role":"authenticated"}';

-- 16.
select lives_ok(
  $$ select appeal_segment_effort('ae9cae9c-0000-0000-0000-0000000000e4', 'This was on foot.') $$,
  'appeal_segment_effort: the owner appeals E4 while it is excluded'
);

reset role;

-- 17.
select is(
  private.set_segment_effort_state('ae9cae9c-0000-0000-0000-0000000000e4', 'ok', 'Checked: the time is real.'),
  'ok',
  'an admin-path restore returns E4 to the board'
);

-- 18. The appeal is still pending and falls inside the flag window.
select ok(
  (select r.status = 'pending'
          and r.created_at >= (select max(l.decided_at) from private.segment_effort_state_log l
                                where l.effort_id = 'ae9cae9c-0000-0000-0000-0000000000e4'
                                  and l.new_state = 'ok')
     from reports r
    where r.target_id = 'ae9cae9c-0000-0000-0000-0000000000e4' and r.reason = 'appeal'),
  'the appeal on E4 is pending and filed at or after the restore'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae901","role":"authenticated"}';

-- 19.
select lives_ok(
  $$ select flag_segment_effort('ae9cae9c-0000-0000-0000-0000000000e4', 'Faster than the course record.') $$,
  'flag_segment_effort: a first runner flags the restored E4'
);

reset role;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae902","role":"authenticated"}';

-- 20.
select lives_ok(
  $$ select flag_segment_effort('ae9cae9c-0000-0000-0000-0000000000e4', 'Looks like a ride.') $$,
  'flag_segment_effort: a second runner flags the restored E4'
);

reset role;

-- 21.
select is(
  (select state from global_segment_efforts where id = 'ae9cae9c-0000-0000-0000-0000000000e4'),
  'ok',
  'the owner''s appeal plus two flags does not reach the threshold: E4 stays ok'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000ae903","role":"authenticated"}';

-- 22.
select lives_ok(
  $$ select flag_segment_effort('ae9cae9c-0000-0000-0000-0000000000e4', 'Too fast for this hill.') $$,
  'flag_segment_effort: a third runner flags E4'
);

reset role;

-- 23.
select is(
  (select state from global_segment_efforts where id = 'ae9cae9c-0000-0000-0000-0000000000e4'),
  'under_review',
  'the third distinct flag holds E4 for review'
);

-- 24. The three flags landed beside the appeal, each its own pending report.
select results_eq(
  $$ select reason, count(*)::int from reports
      where target_kind = 'segment_effort'
        and target_id = 'ae9cae9c-0000-0000-0000-0000000000e4'
        and status = 'pending'
      group by reason order by reason $$,
  $$ values ('appeal'::text, 1), ('questionable_data'::text, 3) $$,
  'E4 holds one pending appeal and three pending flags'
);

select * from finish();
rollback;
