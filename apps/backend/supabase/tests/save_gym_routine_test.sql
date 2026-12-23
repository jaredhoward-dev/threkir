-- Pins migration 20280330100000 (decisions § 3161): the web editor's save of
-- an existing gym routine.
--
--   1. A save naming the stored version writes the head, exercises and sets,
--      keeps the ids it names with the columns the form has no field for,
--      inserts new rows and deletes the ones left out.
--   2. A save naming an older version answers `changed` and writes nothing; a
--      deleted routine answers `gone`; a refused row rolls the whole save back.
--   3. Only the author: another user's public routine, and a club template for
--      a club admin who did not write it, read as gone. anon cannot call it.
--   4. A workout logged from the routine is byte for byte what it was, and a
--      copy someone adopted keeps the content it was copied with.
--      Ids of another routine's rows in a payload never reach those rows.
--   5. A routine a connected app made and the runner then edited is no longer
--      one the connector may delete.
begin;
select plan(27);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f200000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@sgr.local', '', now(), now()),
  ('3f200000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@sgr.local', '', now(), now());
select tests.confirm_consent();

insert into gym_routines (id, author_id, title, notes, exercise_count, is_public_template, last_modified_at)
values ('3f200000-0000-4000-8000-000000000001', '3f200000-0000-4000-8000-0000000000a1', 'Before', 'Old note', 2, true,
        '2026-12-01T10:00:00.123456Z');
insert into gym_routine_exercises (id, routine_id, exercise_name, position, notes) values
  ('3f200000-0000-4000-8000-0000000000e1', '3f200000-0000-4000-8000-000000000001', 'Squat', 0, 'Below parallel'),
  ('3f200000-0000-4000-8000-0000000000e2', '3f200000-0000-4000-8000-000000000001', 'Row', 1, null),
  ('3f200000-0000-4000-8000-0000000000e3', '3f200000-0000-4000-8000-000000000001', 'Bench', 2, 'Elbows in');
insert into gym_routine_sets (id, routine_exercise_id, set_index, target_reps_min, target_weight_kg, tempo) values
  ('3f200000-0000-4000-8000-0000000000f1', '3f200000-0000-4000-8000-0000000000e1', 0, 5, 100, '30X1'),
  ('3f200000-0000-4000-8000-0000000000f2', '3f200000-0000-4000-8000-0000000000e1', 1, 5, 100, null),
  ('3f200000-0000-4000-8000-0000000000f3', '3f200000-0000-4000-8000-0000000000e2', 0, 8, 60, null);

insert into gym_workouts (id, user_id, started_at, title, duration_s, metadata) values
  ('3f200000-0000-4000-8000-0000000000d1', '3f200000-0000-4000-8000-0000000000a1', now() - interval '2 days', 'Before', 1800,
   '{"routine_id": "3f200000-0000-4000-8000-000000000001", "gym_adherence": "completed",
     "gym_step_results": [{"exercise_key": "row", "step_index": 2, "set_index": 0, "status": "hit",
                           "target_reps_min": 8, "target_weight_kg": 60, "actual_reps": 8, "actual_weight_kg": 60}]}');
insert into gym_sets (workout_id, set_index, exercise_name, reps, weight_kg) values
  ('3f200000-0000-4000-8000-0000000000d1', 0, 'Squat', 5, 100),
  ('3f200000-0000-4000-8000-0000000000d1', 1, 'Row', 8, 60);

create temporary table logged on commit drop as
  select to_jsonb(w) as workout,
         (select jsonb_agg(to_jsonb(s) order by s.set_index) from gym_sets s where s.workout_id = w.id) as sets
    from gym_workouts w where w.id = '3f200000-0000-4000-8000-0000000000d1';

create temporary table ids (k text primary key, v uuid) on commit drop;
grant all on ids to authenticated;
create temporary table body (v jsonb) on commit drop;
grant select on body to authenticated;
insert into body values ($j${
  "title": " After ", "notes": " ",
  "exercises": [
    {"id": null, "exercise_name": "Plank", "superset_group": null, "superset_order": null, "modality": "time",
     "progression": "none", "progression_params": {},
     "sets": [{"id": null, "set_type": "working", "target_duration_s": 45, "rest_s": 30}]},
    {"id": "3f200000-0000-4000-8000-0000000000e1", "exercise_name": " Squat ", "superset_group": 1, "superset_order": 0,
     "modality": "weight_reps", "progression": "linear", "progression_params": {"incrementKg": 2.5},
     "sets": [{"id": "3f200000-0000-4000-8000-0000000000f1", "set_type": "warmup", "target_reps_min": 3, "target_reps_max": 6,
               "target_weight_kg": 102.5, "target_rpe": 8, "rest_s": 120}]},
    {"id": "3f200000-0000-4000-8000-0000000000e3", "exercise_name": "Dip", "superset_group": 1, "superset_order": 1,
     "modality": "bodyweight_reps", "progression": "none", "progression_params": {},
     "sets": [{"id": null, "set_type": "working", "target_reps_min": 10}]}]
}$j$);

-- ── Someone else ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000b2","role":"authenticated"}';
insert into ids select 'copy', clone_gym_routine_template('3f200000-0000-4000-8000-000000000001');
select results_eq(
  $$ select status, last_modified_at from save_gym_routine('3f200000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', (select v from body)) $$,
  $$ values ('gone'::text, null::timestamptz) $$, 'another user''s public routine reads as gone');

-- ── Refused saves write nothing ──
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select results_eq(
  $$ select status, last_modified_at from save_gym_routine('3f200000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123455Z', (select v from body)) $$,
  $$ values ('changed'::text, '2026-12-01T10:00:00.123456Z'::timestamptz) $$, 'an older version is answered with the stored one');
select is((select title from gym_routines where id = '3f200000-0000-4000-8000-000000000001'), 'Before', 'and nothing is written');
select throws_ok(
  $$ select save_gym_routine('3f200000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', '{"title": "Emptied", "exercises": []}') $$,
  '22023', null, 'a payload with no exercises is refused, not read as delete them all');
select throws_ok(
  $$ select save_gym_routine('3f200000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z',
       (select jsonb_set(v, '{exercises,2,sets,0,target_reps_max}', '1') from body)) $$,
  '23514', null, 'a set the table refuses fails the save');
select is((select string_agg(exercise_name, ',' order by position) from gym_routine_exercises
            where routine_id = '3f200000-0000-4000-8000-000000000001'), 'Squat,Row,Bench',
  'and the exercises written before it are rolled back');

-- ── The save ──
select results_eq(
  $$ select status, last_modified_at from save_gym_routine('3f200000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', (select v from body)) $$,
  $$ values ('saved'::text, greatest(now(), '2026-12-01T10:00:00.124456Z'::timestamptz)) $$, 'the stored version saves and returns the new one');
select ok((select title = 'After' and notes is null and exercise_count = 3 and is_public_template
             from gym_routines where id = '3f200000-0000-4000-8000-000000000001'), 'the head is written, trimmed, and stays shared');
select is((select string_agg(exercise_name || ':' || coalesce(superset_group || '.' || superset_order, '-') || ':' || modality, ',' order by position)
             from gym_routine_exercises where routine_id = '3f200000-0000-4000-8000-000000000001'),
  'Plank:-:time,Squat:1.0:weight_reps,Dip:1.1:bodyweight_reps', 'the exercises are the payload''s, in its order');
select ok((select position = 1 and progression = 'linear' and progression_params = '{"incrementKg": 2.5}' and notes = 'Below parallel'
             from gym_routine_exercises where id = '3f200000-0000-4000-8000-0000000000e1'),
  'an exercise that stays keeps its id and the note the form cannot show');
select ok((select exercise_key = 'dip' and notes is null from gym_routine_exercises
            where id = '3f200000-0000-4000-8000-0000000000e3'), 'one renamed into another lift is re-keyed and drops the old lift''s note');
select ok((select set_type = 'warmup' and target_reps_min = 3 and target_reps_max = 6 and target_weight_kg = 102.5
                  and target_rpe = 8 and rest_s = 120 and tempo = '30X1'
             from gym_routine_sets where id = '3f200000-0000-4000-8000-0000000000f1'), 'a set keeps its id and tempo and takes its new targets');
select is((select count(*)::int from gym_routine_sets where id in
            ('3f200000-0000-4000-8000-0000000000f2', '3f200000-0000-4000-8000-0000000000f3')), 0, 'the sets left out are gone');
select ok((select s.target_duration_s = 45 and s.rest_s = 30 from gym_routine_sets s
             join gym_routine_exercises e on e.id = s.routine_exercise_id
            where e.routine_id = '3f200000-0000-4000-8000-000000000001' and e.exercise_name = 'Plank'), 'a new exercise brings its timed set');

-- ── What the edit must not reach ──
reset role;
select ok((select l.workout = to_jsonb(w) from logged l, gym_workouts w where w.id = '3f200000-0000-4000-8000-0000000000d1'),
  'the logged workout, its totals and its plan-versus-actual are unchanged');
select ok((select l.sets = (select jsonb_agg(to_jsonb(s) order by s.set_index) from gym_sets s
                             where s.workout_id = '3f200000-0000-4000-8000-0000000000d1') from logged l),
  'and so is every logged set');
select is((select string_agg(e.exercise_name, ',' order by e.position) from gym_routine_exercises e
            where e.routine_id = (select v from ids where k = 'copy')), 'Squat,Row,Bench', 'an adopted copy keeps what it was copied with');

-- ── A device clock ahead ──
update gym_routines set last_modified_at = '2099-01-01T00:00:00Z' where id = '3f200000-0000-4000-8000-000000000001';
set local role authenticated;
select results_eq(
  $$ select status, last_modified_at from save_gym_routine('3f200000-0000-4000-8000-000000000001', '2099-01-01T00:00:00Z', (select v from body)) $$,
  $$ values ('saved'::text, '2099-01-01T00:00:00.001Z'::timestamptz) $$, 'the version moves forward past a stamp from the future');

-- ── A club template, for an admin who did not write it ──
reset role;
insert into clubs (id, owner_id, name, slug) values
  ('3f200000-0000-4000-8000-0000000000c1', '3f200000-0000-4000-8000-0000000000b2', 'SGR club', 'sgr-club');
insert into club_members (club_id, user_id, role, status) values
  ('3f200000-0000-4000-8000-0000000000c1', '3f200000-0000-4000-8000-0000000000b2', 'owner', 'active')
  on conflict do nothing;
insert into gym_routines (id, author_id, club_id, title, exercise_count, last_modified_at) values
  ('3f200000-0000-4000-8000-000000000002', '3f200000-0000-4000-8000-0000000000a1', '3f200000-0000-4000-8000-0000000000c1',
   'Club template', 0, '2026-12-01T10:00:00Z');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select results_eq(
  $$ select status from save_gym_routine('3f200000-0000-4000-8000-000000000002', '2026-12-01T10:00:00Z', (select v from body)) $$,
  $$ values ('gone'::text) $$, 'a club admin cannot edit a template someone else wrote');

-- ── Made by a connected app, then edited here ──
reset role;
insert into private.feature_flags (name, enabled) values ('mcp_gym_write', true)
  on conflict (name) do update set enabled = true;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f200000-0000-4000-8000-00000000005a', '3f200000-0000-4000-8000-0000000000a1', now(), now());
grant usage on schema extensions to mcp_connector;
grant all on ids to mcp_connector;
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f200000-0000-4000-8000-00000000005a","client_id":"c1"}';
insert into ids select 'made', id from mcp_create_gym_routine('{"request_id": "pgtap-sgr-0001", "title": "Made", "unit": "kg",
  "exercises": [{"name": "Squat", "sets": [{"reps": 5, "load": 60}]}]}');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is((select status from save_gym_routine((select v from ids where k = 'made'),
            (select last_modified_at from gym_routines where id = (select v from ids where k = 'made')), (select v from body))),
  'saved', 'the runner edits a routine a connected app made');
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f200000-0000-4000-8000-00000000005a","client_id":"c1"}';
select throws_like($$ select mcp_delete_gym_routine((select v from ids where k = 'made')) $$,
  'This routine was edited since a connected app made it%', 'and the connector may no longer delete it');

-- ── Ids that belong to another runner's routine ──
reset role;
create temporary table theirs on commit drop as
  select x.id as exercise_id, x.exercise_name, x.position, x.notes, t.id as set_id, t.set_index, t.target_reps_min, t.target_weight_kg
    from gym_routine_exercises x left join gym_routine_sets t on t.routine_exercise_id = x.id
   where x.routine_id = '3f200000-0000-4000-8000-000000000001';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is((select status from save_gym_routine((select v from ids where k = 'copy'),
            (select last_modified_at from gym_routines where id = (select v from ids where k = 'copy')),
            (select jsonb_set(jsonb_set(v, '{exercises,1,exercise_name}', '"Taken"'), '{exercises,1,sets,0,target_weight_kg}', '1') from body))),
  'saved', 'a payload naming another routine''s exercise and set ids saves');
select is((select count(*)::int from gym_routine_exercises
            where routine_id = (select v from ids where k = 'copy') and exercise_name = 'Taken'
              and id <> '3f200000-0000-4000-8000-0000000000e1'), 1, 'as a new exercise of the caller''s own');
reset role;
select set_eq(
  $$ select x.id as exercise_id, x.exercise_name, x.position, x.notes, t.id as set_id, t.set_index, t.target_reps_min, t.target_weight_kg
       from gym_routine_exercises x left join gym_routine_sets t on t.routine_exercise_id = x.id
      where x.routine_id = '3f200000-0000-4000-8000-000000000001' $$,
  'select * from theirs', 'and the other runner''s routine is untouched');

-- ── Deleted, and anon ──
reset role;
delete from gym_routines where id = '3f200000-0000-4000-8000-000000000001';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f200000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select results_eq(
  $$ select status from save_gym_routine('3f200000-0000-4000-8000-000000000001', now(), (select v from body)) $$,
  $$ values ('gone'::text) $$, 'a deleted routine reads as gone');
select is((select count(*)::int from gym_routines where id = '3f200000-0000-4000-8000-000000000001'), 0, 'and is not brought back');
reset role;
select ok(not has_function_privilege('anon', 'public.save_gym_routine(uuid, timestamptz, jsonb)', 'execute'), 'anon cannot call it');

select * from finish();
rollback;
