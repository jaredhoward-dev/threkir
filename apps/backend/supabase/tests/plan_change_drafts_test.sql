-- Plan changes from a connected app: draft, check, save, undo (migration
-- 20280309100000, decisions § 3113, issue #1672). The grades themselves are in
-- plan_change_grade_vectors_test.sql.
begin;
select plan(72);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@plandraft.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@plandraft.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000c3', 'authenticated', 'authenticated', 'coach@plandraft.local', '', now(), now());
select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_training_write', true)
  on conflict (name) do update set enabled = true;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now()),
  ('3f000000-0000-4000-8000-00000000005b', '3f000000-0000-4000-8000-0000000000b2', now(), now());
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values ('3f000000-0000-4000-8000-0000000000c3', '3f000000-0000-4000-8000-0000000000a1', 'active', 'plandraft-tok', now());

-- Four weeks at 40 km, half of it from a source the connector hides.
insert into runs (user_id, started_at, duration_s, distance_m, source, activity_type)
select '3f000000-0000-4000-8000-0000000000a1', now() - make_interval(days => 7 * w + d), 7200, 20000,
       case d when 1 then 'app' else 'garmin' end, 'run'
  from generate_series(0, 3) w, unnest(array[1, 3]) d;

-- A's plan began yesterday, so today is day 2 of week 1: yesterday's tempo
-- was missed. A coach's plan follows it; B has a plan; A has a paused one.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, assigned_by_coach_id) values
  ('3f000000-0000-4000-8000-000000000001', '3f000000-0000-4000-8000-0000000000a1', 'Own', 'distance_10k', 10000, current_date - 1, current_date + 12, 4, 'active', null),
  ('3f000000-0000-4000-8000-000000000002', '3f000000-0000-4000-8000-0000000000a1', 'Coached', 'distance_10k', 10000, current_date + 13, current_date + 19, 4, 'active', '3f000000-0000-4000-8000-0000000000c3'),
  ('3f000000-0000-4000-8000-000000000003', '3f000000-0000-4000-8000-0000000000a1', 'Paused', 'distance_10k', 10000, current_date - 1, current_date + 5, 4, 'paused', null),
  ('3f000000-0000-4000-8000-000000000004', '3f000000-0000-4000-8000-0000000000b2', 'B plan', 'distance_10k', 10000, current_date - 1, current_date + 5, 4, 'active', null);
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('3f000000-0000-4000-8000-000000000011', '3f000000-0000-4000-8000-000000000001', 0, 'build', 40000),
  ('3f000000-0000-4000-8000-000000000012', '3f000000-0000-4000-8000-000000000001', 1, 'build', 40000),
  ('3f000000-0000-4000-8000-000000000013', '3f000000-0000-4000-8000-000000000002', 0, 'build', 40000),
  ('3f000000-0000-4000-8000-000000000014', '3f000000-0000-4000-8000-000000000003', 0, 'build', 40000),
  ('3f000000-0000-4000-8000-000000000015', '3f000000-0000-4000-8000-000000000004', 0, 'build', 40000);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, target_pace_sec_per_km, structure, notes) values
  ('3f000000-0000-4000-8000-000000000021', '3f000000-0000-4000-8000-000000000011', current_date - 1, 'tempo', 10000, 300, null, 'Steady effort'),
  ('3f000000-0000-4000-8000-000000000022', '3f000000-0000-4000-8000-000000000011', current_date,     'easy',   8000, null, null, null),
  ('3f000000-0000-4000-8000-000000000023', '3f000000-0000-4000-8000-000000000011', current_date + 1, 'rest',   null, null, null, null),
  ('3f000000-0000-4000-8000-000000000024', '3f000000-0000-4000-8000-000000000011', current_date + 3, 'easy',   8000, null, null, null),
  ('3f000000-0000-4000-8000-000000000025', '3f000000-0000-4000-8000-000000000011', current_date + 5, 'long',  14000, null, null, 'Keep HR under 150 the whole way'),
  ('3f000000-0000-4000-8000-000000000031', '3f000000-0000-4000-8000-000000000012', current_date + 6, 'easy',  10000, null, null, null),
  ('3f000000-0000-4000-8000-000000000032', '3f000000-0000-4000-8000-000000000012', current_date + 8, 'interval', 10000, 270, '{"repeats": {"count": 5, "distance_m": 1000, "recovery_pace": "jog"}}', null),
  ('3f000000-0000-4000-8000-000000000033', '3f000000-0000-4000-8000-000000000012', current_date + 12, 'race', 10000, null, null, null),
  ('3f000000-0000-4000-8000-000000000041', '3f000000-0000-4000-8000-000000000013', current_date + 13, 'easy', 10000, null, null, null),
  ('3f000000-0000-4000-8000-000000000042', '3f000000-0000-4000-8000-000000000013', current_date + 15, 'easy', 15000, null, null, null),
  ('3f000000-0000-4000-8000-000000000043', '3f000000-0000-4000-8000-000000000013', current_date + 18, 'long', 15000, null, null, null),
  ('3f000000-0000-4000-8000-000000000051', '3f000000-0000-4000-8000-000000000014', current_date, 'easy', 8000, null, null, null),
  ('3f000000-0000-4000-8000-000000000061', '3f000000-0000-4000-8000-000000000015', current_date, 'easy', 8000, null, null, null);

update plan_workouts set race_name = 'Heart rate 10K' where id = '3f000000-0000-4000-8000-000000000033';

create temporary table t (k text primary key, r jsonb) on commit drop;
grant all on t to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;
create temporary table was on commit drop as select * from plan_workouts;
create temporary table was_image on commit drop as select w.id, private.plan_workout_image(w) as image from plan_workouts w;

set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';

-- ── 1. A draft moves nothing; a save does, and undo puts it back ──
set local role mcp_connector;
insert into t select 'safe', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'date', current_date + 2)));
select is((select r ->> 'verdict' from t where k = 'safe'), 'ok', 'an easy session moved to a free day is graded ok');
select is((select (r ->> 'hidden_activities')::int from t where k = 'safe'), 4, 'the reply counts the activities Claude cannot see');
select ok((select r::text !~ '"(weekly_m|active_weeks|sec_per_km|ratio)"' from t where k = 'safe'), 'and says nothing about how far they were');
reset role;
select is((select count(*)::int from (select * from plan_workouts except select * from was) d), 0, 'a draft changes no row');
set local role mcp_connector;
insert into t select 'saved', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'safe'));
reset role;
select is((select scheduled_date from plan_workouts where id = '3f000000-0000-4000-8000-000000000024'), current_date + 2, 'saving an ok draft needs no confirmation');
select ok((select client_id = 'claude-a' and undone_at is null and jsonb_array_length(changes) = 1 and user_id = '3f000000-0000-4000-8000-0000000000a1' from plan_changes where id = (select (r ->> 'draft_id')::uuid from t where k = 'safe')), 'the change is recorded under the draft id, with the app that made it');
set local role mcp_connector;
reset role;
create temporary table before_retry on commit drop as select (select count(*) from plan_changes) as changes, (select jsonb_agg(private.plan_workout_image(w) order by w.id) from plan_workouts w) as rows;
set local role mcp_connector;
insert into t select 'saved_again', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'safe'));
select ok((select (r -> 'repeated')::boolean and r ->> 'change_id' = (select (r ->> 'draft_id')::uuid from t where k = 'safe')::text from t where k = 'saved_again'), 'a retried save answers the saved change, repeated');
reset role;
select is((select count(*) from plan_changes), (select changes from before_retry), 'and records no second change');
select is((select jsonb_agg(private.plan_workout_image(w) order by w.id) from plan_workouts w), (select rows from before_retry), 'and moves no workout');
set local role mcp_connector;
insert into t select 'undone', mcp_undo_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'safe'));
reset role;
select is((select count(*)::int from plan_workouts w join was_image o using (id) where private.plan_workout_image(w) is distinct from o.image), 0, 'undo puts the day back');
set local role mcp_connector;
select throws_ok(format('select mcp_undo_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'safe')), 'MCPV1', 'This change was already undone.', 'and only once');

-- ── 1b. A note that mentions heart rate never reaches Claude ──
insert into t select 'hr', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'date', current_date + 5)));
select ok((select r::text !~* 'under 150|keep hr' from t where k = 'hr'), 'drafting the swap does not hand over the other day''s heart-rate note');
select ok((select (e -> 'before' -> 'notes_withheld')::boolean and e -> 'before' -> 'notes' = 'null'::jsonb from t, jsonb_array_elements(r -> 'changes') e where k = 'hr' and e ->> 'workout_id' = '3f000000-0000-4000-8000-000000000025'), 'it says the swapped day holds a withheld note');
select ok((select not r::text ~ 'target_hr|structure|missed_ack|race_taper' from t where k = 'hr'), 'no raw column of the row is in the reply');
insert into t select 'hr_saved', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'hr'), true);
insert into t select 'hr_again', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'hr'), true);
select ok((select bool_and(r::text !~* 'under 150|keep hr') from t where k in ('hr_saved', 'hr_again')), 'nor does saving it, or saving it again');
insert into t select 'hr_undone', mcp_undo_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'hr'));
select ok((select r::text !~* 'under 150|keep hr' from t where k = 'hr_undone'), 'nor does undoing it');
reset role;
select is((select notes from plan_workouts where id = '3f000000-0000-4000-8000-000000000025'), 'Keep HR under 150 the whole way', 'the note itself is kept through the swap and back');
set local role mcp_connector;
insert into t select 'hr_note', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000025', 'notes', 'Easy long run')));
select ok((select r ->> 'verdict' from t where k = 'hr_note') = 'confirm' and (select coalesce(array_agg(distinct e ->> 'code' order by e ->> 'code'), '{}') from t, jsonb_array_elements(r -> 'reasons') e where k = 'hr_note') @> '{withheld_note_replaced}'::text[], 'replacing a note Claude cannot see needs the runner''s yes');
select ok((select r::text !~* 'under 150|keep hr' from t where k = 'hr_note'), 'and still does not show it');
insert into t select 'hr_race', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'skip', 'workout_id', '3f000000-0000-4000-8000-000000000033')));
select ok((select r::text !~* 'heart rate 10k' and r -> 'changes' -> 0 -> 'after' -> 'race_name_withheld' = 'true'::jsonb from t where k = 'hr_race'), 'a race name that mentions heart rate is withheld in the draft, and says so');
insert into t select 'hr_race_saved', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'hr_race'), true);
insert into t select 'hr_race_undone', mcp_undo_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'hr_race'));
select ok((select bool_and(r::text !~* 'heart rate 10k') from t where k in ('hr_race_saved', 'hr_race_undone')), 'and in the save and the undo');

-- ── 2. A missed workout moved to today needs a clear yes (G4) ──
insert into t select 'missed', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000021', 'date', current_date + 0)));
select is((select coalesce(array_agg(distinct e ->> 'code' order by e ->> 'code'), '{}') from t, jsonb_array_elements(r -> 'reasons') e where k = 'missed'), '{pushed_into_past}'::text[], 'moving it onto today names today''s workout going into the past');
select throws_like(format('select mcp_save_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'missed')), 'This change has warnings%', 'and is not saved without a yes');
select lives_ok(format('select mcp_save_plan_change(%L, true)', (select (r ->> 'draft_id')::uuid from t where k = 'missed')), 'with a yes it is');
insert into t select 'missed_undo', mcp_undo_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'missed'));
insert into t select 'missed2', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000022', 'date', current_date + 1), jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000021', 'date', current_date + 0)));
select is((select r ->> 'verdict' from t where k = 'missed2'), 'ok', 'moving today''s on first leaves only the rest day in the past');

-- ── 3. Grades and refusals ──
insert into t select 'refused', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000031', 'distance_m', 60000)));
select is((select r ->> 'verdict' from t where k = 'refused'), 'refused', 'a week far past the base is refused');
select ok((select r -> 'draft_id' = 'null'::jsonb from t where k = 'refused'), 'and leaves no draft to save');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000032', 'distance_m', 8000))), 'The workout on % has steps for the old session%', 'steps that would no longer fit are not left behind');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000021', 'notes', null))), 'The workout on % is already past%', 'a past workout is moved before it is changed');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000033', 'date', current_date + 11))), 'This race is the plan''s goal%', 'the goal race does not move here');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000031', 'date', current_date + 12))), 'A race is on %', 'a race keeps its day');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000051', 'date', current_date + 1))), 'This plan is paused%', 'a paused plan is refused');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000061', 'date', current_date + 1))), 'No planned workout of yours has that id.', 'another runner''s workout is not found');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000022', 'date', current_date + 1), jsonb_build_object('op', 'move', 'workout_id', '3f000000-0000-4000-8000-000000000041', 'date', current_date + 14))), 'No planned workout of yours in this plan%', 'one draft changes one plan');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'add', 'date', current_date + 3, 'kind', 'easy', 'distance_m', 5000))), '% already has a workout%', 'a day with a workout takes no second one');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'add', 'date', current_date + 1, 'kind', 'race', 'distance_m', 5000))), 'A race is added in the Threkir app%', 'races are added in the app');
select throws_like(format('select mcp_draft_plan_change(%L)', jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000022', 'avg_bpm', 150))), 'The operation "change" has no field "avg_bpm".', 'an unknown field is refused, not dropped');
select throws_like(format('select mcp_draft_plan_change(%L)', '[]'::jsonb), 'Send between 1 and 20 operations.', 'an empty change is refused');

-- ── 4. Add, change, skip and unskip in one draft, undone exactly ──
insert into t select 'many', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'add', 'date', current_date + 1, 'kind', 'easy', 'distance_m', 3000, 'notes', 'Shake out'), jsonb_build_object('op', 'add', 'date', current_date + 2, 'kind', 'recovery', 'duration_s', 1200), jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'distance_m', 6000, 'pace_sec_per_km', 360), jsonb_build_object('op', 'skip', 'workout_id', '3f000000-0000-4000-8000-000000000022'), jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000032', 'kind', 'easy', 'distance_m', 8000, 'structure', null)));
select is((select r ->> 'verdict' from t where k = 'many'), 'ok', 'a mixed change within the limits is ok');
insert into t select 'many_saved', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'many'));
reset role;
select ok((select kind = 'easy' and target_distance_m = 3000 and notes = 'Shake out' from plan_workouts where id = '3f000000-0000-4000-8000-000000000023'), 'an add on a rest day fills that row');
select ok((select kind = 'recovery' and target_duration_seconds = 1200 from plan_workouts where week_id = '3f000000-0000-4000-8000-000000000011' and scheduled_date = current_date + 2), 'an add on an empty day makes one');
select ok((select skipped_at is not null from plan_workouts where id = '3f000000-0000-4000-8000-000000000022'), 'the skip is stamped');
select ok((select kind = 'easy' and structure is null and target_pace_sec_per_km is null from plan_workouts where id = '3f000000-0000-4000-8000-000000000032'), 'a new kind drops the old pace and steps');
set local role mcp_connector;
insert into t select 'many_undone', mcp_undo_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'many'));
reset role;
select is((select count(*)::int from plan_workouts w join was_image o using (id) where private.plan_workout_image(w) is distinct from o.image), 0, 'undo restores every column a change can touch');
select is((select count(*)::int from plan_workouts), (select count(*)::int from was), 'and removes the added row');

-- ── 5. A draft that no longer fits is refused ──
set local role mcp_connector;
insert into t select 'stale', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'distance_m', 7000)));
reset role;
update plan_workouts set notes = 'edited in the app' where id = '3f000000-0000-4000-8000-000000000024';
set local role mcp_connector;
select throws_like(format('select mcp_save_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'stale')), 'The plan changed after this draft%', 'a plan edited since the draft refuses the save');
insert into t select 'old', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'distance_m', 7000)));
insert into t select 'newer', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'distance_m', 7500)));
select throws_like(format('select mcp_save_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'old')), 'This draft was dropped or replaced%', 'a newer draft replaces an open one');
reset role;
update plan_change_drafts set expires_at = now() - interval '1 second' where id = (select (r ->> 'draft_id')::uuid from t where k = 'newer');
set local role mcp_connector;
select throws_like(format('select mcp_save_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'newer')), 'This draft has expired%', 'an expired draft is refused');
insert into t select 'mine', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'distance_m', 7000)));
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005b","client_id":"claude-a"}';
select throws_ok(format('select mcp_save_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'mine')), 'MCPN1', 'No draft of yours has that id.', 'another runner cannot save it');
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
reset role;
delete from runs where user_id = '3f000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select throws_like(format('select mcp_save_plan_change(%L, true)', (select (r ->> 'draft_id')::uuid from t where k = 'mine')), 'There is a new warning%', 'a warning the runner never saw stops the save');
insert into t select 'unknown', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000024', 'distance_m', 7000)));
select is((select r ->> 'verdict' from t where k = 'unknown'), 'unknown', 'too little history is unknown, not ok');
select throws_like(format('select mcp_save_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'unknown')), 'This change has warnings%', 'and needs a yes');
insert into t select 'unknown_saved', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'unknown'), true);
reset role;
update plan_workouts set notes = 'and again' where id = '3f000000-0000-4000-8000-000000000024';
set local role mcp_connector;
select throws_like(format('select mcp_undo_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'unknown')), 'The workout on % was changed again since%', 'undo is refused once a row changed');
reset role;
update plan_workouts set manually_completed = true where id = '3f000000-0000-4000-8000-000000000024';
set local role mcp_connector;
select throws_like(format('select mcp_undo_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'unknown')), 'The workout on % was done since%', 'or was done');

-- ── 6. A coach's plan goes to the coach (J2) ──
insert into t select 'coach', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000042', 'distance_m', 12000)));
select ok((select (r -> 'has_coach')::boolean and (r -> 'coach_can_be_sent_it')::boolean from t where k = 'coach'), 'the draft says the coach will be sent it');
insert into t select 'coach_sent', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'coach'), true);
select is((select r ->> 'outcome' from t where k = 'coach_sent'), 'sent_to_coach', 'saving proposes it');
reset role;
select ok(exists (select 1 from plan_change_requests where plan_id = '3f000000-0000-4000-8000-000000000002' and coach_id = '3f000000-0000-4000-8000-0000000000c3' and status = 'pending') and exists (select 1 from notifications where user_id = '3f000000-0000-4000-8000-0000000000c3' and kind = 'plan_change_request'), 'as a request, with the notice the app sends');
select is((select target_distance_m from plan_workouts where id = '3f000000-0000-4000-8000-000000000042'), 15000::numeric, 'and the plan waits for the coach');
set local role mcp_connector;
insert into t select 'coach_note', mcp_draft_plan_change(jsonb_build_array(jsonb_build_object('op', 'change', 'workout_id', '3f000000-0000-4000-8000-000000000042', 'notes', 'Flat route')));
select throws_like(format('select mcp_save_plan_change(%L, true)', (select (r ->> 'draft_id')::uuid from t where k = 'coach_note')), 'This plan is from the runner''s coach%', 'what a request cannot hold is not sent');
insert into t select 'coach_self', mcp_save_plan_change((select (r ->> 'draft_id')::uuid from t where k = 'coach_note'), true, true);
reset role;
select ok((select notes = 'Flat route' from plan_workouts where id = '3f000000-0000-4000-8000-000000000042') and exists (select 1 from notifications where user_id = '3f000000-0000-4000-8000-0000000000c3' and kind = 'plan_ai_edit'), 'the runner can apply it themselves, and the coach is told');

-- ── 7. Who may read, write and call ──
set local role mcp_connector;
select throws_ok('select count(*) from plan_changes', '42501', null, 'the connector cannot read the record');
select throws_ok('select count(*) from plan_change_drafts', '42501', null, 'nor the drafts');
reset role;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is((select count(*)::int from plan_changes), 0, 'another runner sees none of it');
select throws_ok('select undo_plan_change(''3f000000-0000-4000-8000-000000000099'')', 'MCPN1', null, 'the app''s undo finds only the caller''s own');
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select ok((select count(*) > 0 from plan_changes), 'the owner reads their own');
select throws_ok('update plan_changes set undone_at = now()', '42501', null, 'and writes none of it');
select lives_ok(format('select undo_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'coach_note')), 'the app can undo what Claude saved');
reset role;
select ok(not has_function_privilege('authenticated', 'public.mcp_draft_plan_change(jsonb, uuid)', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_save_plan_change(uuid, boolean, boolean)', 'execute')
          and not has_function_privilege('mcp_connector', 'public.undo_plan_change(uuid)', 'execute')
          and not has_function_privilege('mcp_connector', 'private.grade_plan_change(jsonb, jsonb, jsonb, date)', 'execute'),
  'each role calls only its own functions');
update private.feature_flags set enabled = false where name = 'mcp_training_write';
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
set local role mcp_connector;
select throws_ok(format('select mcp_undo_plan_change(%L)', (select (r ->> 'draft_id')::uuid from t where k = 'safe')), 'MCPF1', null, 'the flag off refuses the connector');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_training_write';
delete from auth.sessions where id = '3f000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok('select mcp_draft_plan_change(''[]'')', 'MCPF1', null, 'and so does a session that is gone');
reset role;

-- ── 8. Retention and deletion ──
update plan_change_drafts set expires_at = now() - interval '8 days' where status = 'saved';
insert into t select 'purged', to_jsonb(purge_stale_plan_change_drafts());
select ok((select (r #>> '{}')::int > 0 from t where k = 'purged') and exists (select 1 from plan_change_drafts) and exists (select 1 from plan_changes), 'the purge takes drafts a week past expiry and no saved change');
-- The saves above stamped updated_by (on delete set null) with the runner on
-- rows this transaction inserted. Postgres re-checks a foreign key on an
-- update of a row its own transaction inserted even when the key is
-- unchanged, so in one transaction the set-null would meet weeks the cascade
-- already removed. delete-account deletes in its own transaction, where it
-- does not; clearing the stamp here tests that cascade and not the artifact.
-- The audit trigger stamps updated_by with auth.uid(), which reads the
-- claims, and reset role leaves them set: clear them, or the update writes
-- the runner straight back.
set local "request.jwt.claims" = '';
update plan_workouts set updated_by = null where updated_by = '3f000000-0000-4000-8000-0000000000a1';
delete from auth.users where id = '3f000000-0000-4000-8000-0000000000a1';
select ok(not exists (select 1 from plan_changes) and not exists (select 1 from plan_change_drafts), 'deleting the account takes both with it');

select * from finish();
rollback;
