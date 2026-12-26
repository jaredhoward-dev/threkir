-- Pins 20280629110000 (decisions § 3420), what follows save_gym_workout_edit.
--
--   1. A workout whose row landed without its sets, deleted elsewhere, gains
--      the phone's sets where it is, once, and its restore brings them back.
--   2. A set the copy already has is not added again; nobody else's copy, nor
--      one no longer there, is touched; anon cannot call.
--   3. A backup puts a workout back though a repeated delete marked its id; a
--      late first save still cannot; one in Recently deleted stays there.
begin;
select plan(20);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('5e000000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@gymdeletes.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('recently_deleted', true)
  on conflict (name) do update set enabled = true;
create temporary table given (sets jsonb) on commit drop;
insert into given values ('[{"exercise_name": " Squat ", "reps": 5, "weight_kg": 100},
                            {"exercise_name": "Squat", "reps": 5, "weight_kg": 100},
                            {"exercise_name": "Plank", "duration_s": 45}]');
grant select on given to authenticated;

set local role authenticated;
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('a1'), 'role', 'authenticated')::text, true);

-- ── 1, 2. Sets the phone alone holds ──
insert into gym_workouts (id, user_id, title) values (pg_temp.u('60'), pg_temp.u('a1'), 'Cut short');
select is(move_to_trash('gym_workout', pg_temp.u('60')), 'moved', 'deleted elsewhere before its sets were saved');
select is(add_sets_to_trashed_gym_workout(pg_temp.u('60'), (select sets from given)), 'kept', 'the phone hands its sets over');
select is(add_sets_to_trashed_gym_workout(pg_temp.u('60'), (select sets from given)), 'kept', 'and again, its answer lost');
select is_empty($$ select 1 from gym_workouts where id = pg_temp.u('60') $$, 'the delete stands');

select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('b2'), 'role', 'authenticated')::text, true);
select is(add_sets_to_trashed_gym_workout(pg_temp.u('60'), (select sets from given)), 'not_found', 'another runner''s copy is not found');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('a1'), 'role', 'authenticated')::text, true);

select is(restore_deleted_item('gym_workout', pg_temp.u('60')), 'restored', 'restored');
select results_eq(
  $$ select set_index, exercise_name, reps, weight_kg::numeric, duration_s, set_type from gym_sets where workout_id = pg_temp.u('60') order by set_index $$,
  $$ values (0, 'Squat', 5, 100::numeric, null::int, 'working'), (1, 'Squat', 5, 100, null, 'working'), (2, 'Plank', null, null, 45, 'working') $$,
  'with every set once, two the same included');
select is((select set_count from gym_workouts where id = pg_temp.u('60')), 3, 'and counted');
select is(add_sets_to_trashed_gym_workout(pg_temp.u('60'), (select sets from given)), 'not_found', 'a workout no longer there is not');
select is(move_to_trash('gym_workout', pg_temp.u('60')), 'moved', 'deleted again');
select is(add_sets_to_trashed_gym_workout(pg_temp.u('60'), '[{"exercise_name": "Row", "reps": 8}]'), 'kept', 'a set it lacks');
select restore_deleted_item('gym_workout', pg_temp.u('60'));
select is((select array_agg(exercise_name order by set_index) from gym_sets where workout_id = pg_temp.u('60')),
  array['Squat', 'Squat', 'Plank', 'Row'], 'goes after its own');

-- ── 3. A backup over the mark ──
select is(move_to_trash('gym_workout', pg_temp.u('61')), 'not_found', 'a repeated delete marks the id');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('61'), pg_temp.u('a1'), 'Late') on conflict (id) do nothing;
select is_empty($$ select 1 from gym_workouts where id = pg_temp.u('61') $$, 'a late first save is refused');
select ok(restore_gym_workout_row(jsonb_build_object('id', pg_temp.u('61'), 'user_id', pg_temp.u('b2'), 'title', 'Backup', 'started_at', now())),
  'the runner''s backup is not');
select results_eq($$ select user_id, title from gym_workouts where id = pg_temp.u('61') $$, $$ values (pg_temp.u('a1'), 'Backup') $$,
  'and it is theirs whatever the archive says');
delete from gym_workouts where id = pg_temp.u('61');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('61'), pg_temp.u('a1'), 'Late') on conflict (id) do nothing;
select is_empty($$ select 1 from gym_workouts where id = pg_temp.u('61') $$, 'the save stays refused after it, in the same transaction too');
select move_to_trash('gym_workout', pg_temp.u('60'));
select ok(not restore_gym_workout_row(jsonb_build_object('id', pg_temp.u('60'), 'title', 'Backup', 'started_at', now())),
  'one in Recently deleted is restored from there');

reset role;
select ok(not has_function_privilege('anon', 'public.add_sets_to_trashed_gym_workout(uuid, jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.restore_gym_workout_row(jsonb)', 'execute'), 'anon can call neither');
select ok(not (select prosecdef from pg_proc where oid = 'public.restore_gym_workout_row(jsonb)'::regprocedure), 'the restore runs as the caller');

select * from finish();
rollback;
