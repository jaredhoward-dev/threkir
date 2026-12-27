-- Pins migration 20280629110000 (decisions § 3420): an edit to a logged gym
-- workout is stored only over the version it was made on.
--
--   1. Another user's workout, public or not, reads as gone; anon cannot call.
--   2. A save naming an older version, no version, or other sets than the
--      stored ones writes nothing and answers with what is stored.
--   3. A save over the version named changes the columns in the patch alone,
--      replaces the sets in order, moves the version forward and keeps the
--      totals right; a patch alone leaves the sets as they are.
--   4. A set the table refuses rolls the whole edit back.
--   5. A draft is still refused over a finished workout.
--   6. Sets saved over a version with none go in once, which is how a restore
--      gives a workout back the sets it lacks (decisions § 3464).
begin;
select plan(24);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f420000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@sgw.local', '', now(), now()),
  ('3f420000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@sgw.local', '', now(), now());
select tests.confirm_consent();

insert into gym_workouts (id, user_id, started_at, title, duration_s, notes, is_public, metadata, last_modified_at)
values ('3f420000-0000-4000-8000-000000000001', '3f420000-0000-4000-8000-0000000000a1', now() - interval '1 day',
        'Legs', 1800, 'Felt good', true, '{"routine_id": "r"}', '2026-12-01T10:00:00.123456Z');
insert into gym_sets (workout_id, set_index, exercise_name, reps, weight_kg, rpe) values
  ('3f420000-0000-4000-8000-000000000001', 0, 'Squat', 5, 100, 8),
  ('3f420000-0000-4000-8000-000000000001', 1, 'Row', 8, 61.23, null);

create temporary table given (k text primary key, v jsonb) on commit drop;
grant select on given to authenticated;
insert into given values
  ('read', '[{"exercise_name": "Squat", "reps": 5, "weight_kg": 100, "rpe": 8, "set_type": "working"},
             {"exercise_name": "Row", "reps": 8, "weight_kg": 61.2349}]'),
  ('next', '[{"exercise_name": " Squat ", "reps": 5, "weight_kg": 105, "rpe": 9, "set_type": "failure"},
             {"exercise_name": "Plank", "duration_s": 45},
             {"exercise_name": "Row", "reps": 8, "weight_kg": 60}]');
create temporary table answer (k text primary key, v jsonb) on commit drop;
grant all on answer to authenticated;

-- ── Someone else ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f420000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is(
  save_gym_workout_edit('3f420000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', null, '{"title": "Mine"}', null),
  '{"status": "gone"}'::jsonb, 'another user''s public workout reads as gone');

-- ── Refused edits write nothing ──
set local "request.jwt.claims" = '{"sub":"3f420000-0000-4000-8000-0000000000a1","role":"authenticated"}';
insert into answer select 'older', save_gym_workout_edit(
  '3f420000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123455Z', (select v from given where k = 'read'),
  '{"title": "Late"}', (select v from given where k = 'next'));
select is((select v ->> 'status' from answer where k = 'older'), 'changed', 'an older version is refused');
select is((select v #>> '{workout,title}' from answer where k = 'older'), 'Legs', 'with the workout as it stands');
select is((select (v #>> '{workout,last_modified_at}')::timestamptz from answer where k = 'older'),
  '2026-12-01T10:00:00.123456Z'::timestamptz, 'its version to the microsecond');
select is((select jsonb_path_query_array(v, '$.sets[*].exercise_name') from answer where k = 'older'),
  '["Squat", "Row"]'::jsonb, 'and its sets in order');
select is(
  save_gym_workout_edit('3f420000-0000-4000-8000-000000000001', null, null, '{"title": "Late"}', null) ->> 'status',
  'changed', 'no version named only reads');
select is(
  save_gym_workout_edit('3f420000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', '[]',
    '{"title": "Late"}', (select v from given where k = 'next')) ->> 'status',
  'changed', 'nor over sets the edit never saw');
select is(
  save_gym_workout_edit('3f420000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z',
    (select jsonb_set(v, '{0,reps}', '4') from given where k = 'read'),
    '{"title": "Late"}', (select v from given where k = 'next')) ->> 'status',
  'changed', 'one set with other numbers is enough');
select throws_ok(
  $$ select save_gym_workout_edit('3f420000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z',
       (select v from given where k = 'read'), '{"title": "Late"}', '[{"exercise_name": "Row", "reps": -1}]') $$,
  '23514', null, 'a set the table refuses');
select throws_ok(
  $$ select save_gym_workout_edit('3f420000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', null, null, '{}') $$,
  '22023', null, 'a set list that is not one');
select is((select title from gym_workouts where id = '3f420000-0000-4000-8000-000000000001'), 'Legs', 'none of them changed the row');
select is((select count(*)::integer from gym_sets where workout_id = '3f420000-0000-4000-8000-000000000001'), 2, 'or its sets');

-- ── Saved ──
insert into answer select 'saved', save_gym_workout_edit(
  '3f420000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', (select v from given where k = 'read'),
  '{"title": "Leg day", "notes": null, "user_id": "3f420000-0000-4000-8000-0000000000b2"}', (select v from given where k = 'next'));
select is((select v ->> 'status' from answer where k = 'saved'), 'saved', 'the version read, sets rounded as stored, is the version saved over');
select results_eq(
  $$ select title, duration_s, notes, is_public, metadata, user_id from gym_workouts where id = '3f420000-0000-4000-8000-000000000001' $$,
  $$ values ('Leg day'::text, 1800, null::text, true, '{"routine_id": "r"}'::jsonb, '3f420000-0000-4000-8000-0000000000a1'::uuid) $$,
  'only the columns in the patch change');
select results_eq(
  $$ select set_index, exercise_name, reps, weight_kg, rpe, set_type, duration_s from gym_sets
      where workout_id = '3f420000-0000-4000-8000-000000000001' order by set_index $$,
  $$ values (0, 'Squat'::text, 5, 105.00::numeric, 9.0::numeric, 'failure'::text, null::integer),
            (1, 'Plank', null, null, null, 'working', 45),
            (2, 'Row', 8, 60.00, null, 'working', null) $$,
  'and the sets are the new list, in its order');
select is((select (v #>> '{workout,set_count}')::integer from answer where k = 'saved'), 3, 'the answer carries the new totals');
select is(
  (select (v #>> '{workout,last_modified_at}')::timestamptz from answer where k = 'saved'),
  (select last_modified_at from gym_workouts where id = '3f420000-0000-4000-8000-000000000001'), 'and the new version');
select ok((select last_modified_at > '2026-12-01T10:00:00.123456Z' from gym_workouts
            where id = '3f420000-0000-4000-8000-000000000001'), 'which moved forward');

-- ── A patch alone, and a draft over a finished workout ──
insert into answer select 'patch', save_gym_workout_edit(
  '3f420000-0000-4000-8000-000000000001',
  (select last_modified_at from gym_workouts where id = '3f420000-0000-4000-8000-000000000001'),
  null, '{"is_public": false}', null);
select is((select jsonb_array_length(v -> 'sets') from answer where k = 'patch' and v ->> 'status' = 'saved'), 3,
  'an edit that names no sets leaves them');
select throws_ok(
  $$ select save_gym_workout_edit('3f420000-0000-4000-8000-000000000001',
       (select last_modified_at from gym_workouts where id = '3f420000-0000-4000-8000-000000000001'),
       null, '{"metadata": {"gym_session_draft": {"results": []}}}', null) $$,
  'GYFD1', null, 'a draft is still refused over a finished workout');

-- ── Sets for a workout that has none ──
insert into gym_workouts (id, user_id, started_at, last_modified_at)
values ('3f420000-0000-4000-8000-000000000002', '3f420000-0000-4000-8000-0000000000a1', now() - interval '2 days',
        '2026-12-01T10:00:00.123456Z');
select is(
  save_gym_workout_edit('3f420000-0000-4000-8000-000000000002', '2026-12-01T10:00:00.123456Z', '[]', '{}',
    (select v from given where k = 'next')) ->> 'status',
  'saved', 'a workout with no sets takes the ones a backup has');
select is(
  save_gym_workout_edit('3f420000-0000-4000-8000-000000000002', '2026-12-01T10:00:00.123456Z', '[]', '{}',
    (select v from given where k = 'next')) ->> 'status',
  'changed', 'and not a second time');
select is((select count(*)::integer from gym_sets where workout_id = '3f420000-0000-4000-8000-000000000002'), 3, 'so each is there once');

reset role;
set local role anon;
select throws_ok(
  $$ select save_gym_workout_edit('3f420000-0000-4000-8000-000000000001', null, null, null, null) $$,
  '42501', null, 'anon cannot call it');
reset role;

select * from finish();
rollback;
