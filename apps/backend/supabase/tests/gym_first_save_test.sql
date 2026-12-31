-- Pins migration 20280805110000 (decisions § 3627).
--
--   1. A first save stores the workout and its sets once, whatever is sent
--      again under its id, and says which of the saves sent made it.
--   2. It never writes over what another device wrote, takes someone else's
--      workout, or brings back a deleted one.
--   3. A session discarded while its first save is out stays discarded, with
--      Recently deleted off too.
begin;
select plan(29);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('36270000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@gymfirst.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('recently_deleted', true)
  on conflict (name) do update set enabled = true;
insert into gym_workouts (id, user_id, title) values (pg_temp.u('70'), pg_temp.u('b2'), 'Theirs');

create function pg_temp.make(p_id text, p_save text, p_reps int[]) returns jsonb
language sql volatile as $$
  select create_gym_workout(
    jsonb_build_object('id', pg_temp.u(p_id), 'title', 'Legs ' || p_save, 'started_at', '2026-12-01T10:00:00Z',
      'last_modified_at', '2026-12-01T10:00:00.123Z', 'user_id', pg_temp.u('b2')),
    (select coalesce(jsonb_agg(jsonb_build_object('exercise_name', ' Squat ', 'reps', r, 'weight_kg', 60.004) order by i), '[]')
       from unnest(p_reps) with ordinality x(r, i)),
    pg_temp.u(p_save))
$$;
-- What a client asks afterwards: which of the first saves it sent is stored.
create function pg_temp.landed(p_id text, variadic p_saves text[]) returns jsonb
language sql volatile as $$
  select save_gym_workout_edit(pg_temp.u(p_id), null, null, '{}', null, null,
    (select array_agg(pg_temp.u(s)) from unnest(p_saves) s)) -> 'landed'
$$;
create function pg_temp.reps(p_id text) returns int[] language sql volatile as $$
  select array_agg(reps order by set_index) from gym_sets where workout_id = pg_temp.u(p_id)
$$;

set local role authenticated;
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('a1'), 'role', 'authenticated')::text, true);

-- ── 1. Once ──
create temp table made as select pg_temp.make('60', 'c1', array[5, 3]) v;
select is((select v ->> 'status' from made), 'saved', 'a first save is stored');
select is((select v -> 'workout' ->> 'user_id' from made), pg_temp.u('a1')::text, 'as the caller''s, whoever the row says');
select is(pg_temp.landed('60', 'c1'), jsonb_build_array(pg_temp.u('c1')), 'and it is noted');
select results_eq(
  $$ select set_index, exercise_name, reps, weight_kg::numeric, set_type::text from gym_sets where workout_id = pg_temp.u('60') order by set_index $$,
  $$ values (0, 'Squat', 5, 60.00::numeric, 'working'), (1, 'Squat', 3, 60.00::numeric, 'working') $$, 'in order, rounded and trimmed as the table keeps them');
select is(pg_temp.make('60', 'c1', array[5, 3]) ->> 'status', 'changed', 'the same request again writes nothing');
select is(pg_temp.make('60', 'c2', array[5, 3, 1]) ->> 'status', 'changed', 'nor does a later first save');
select is(pg_temp.reps('60'), array[5, 3], 'one group of sets');
select is((select count(*) from gym_workouts where user_id = pg_temp.u('a1')), 1::bigint, 'and one workout');

-- ── 2. Never over anything ──
select save_gym_workout_edit(pg_temp.u('60'), (select last_modified_at from gym_workouts where id = pg_temp.u('60')), null,
  '{"title": "Web"}', '[{"exercise_name": "Row", "reps": 8}]', pg_temp.u('d1'));
select is(pg_temp.make('60', 'c3', array[9]) -> 'workout' ->> 'title', 'Web', 'after another device wrote, what it wrote is answered');
select is(pg_temp.landed('60', 'c1', 'c2', 'c3'), jsonb_build_array(pg_temp.u('c1')), 'and the first save that made it is still the one named');
select is(pg_temp.reps('60'), array[8], 'which stays');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('61'), pg_temp.u('a1'), 'Old app');
select pg_temp.make('61', 'c4', array[5]);
select is(pg_temp.landed('61', 'c4'), '[]'::jsonb, 'one an older app made names no save');
select is(pg_temp.make('70', 'c5', array[5]), '{"status": "gone"}'::jsonb, 'someone else''s id answers nothing about it');
select is(move_to_trash('gym_workout', pg_temp.u('60')), 'moved', 'the workout is deleted');
select is(pg_temp.make('60', 'c1', array[5, 3]), '{"status": "gone"}'::jsonb, 'a late first save does not bring it back');
select is(restore_deleted_item('gym_workout', pg_temp.u('60')), 'restored', 'it is restored');
select is(pg_temp.landed('60', 'c1', 'c6'), jsonb_build_array(pg_temp.u('c1')), 'and still knows the save that made it');

select throws_ok($$ select create_gym_workout('{"title": "x"}', '[]', pg_temp.u('c7')) $$, '22023', null, 'a workout needs its id');
select throws_ok($$ select create_gym_workout(jsonb_build_object('id', pg_temp.u('62'), 'started_at', now()), '[]', null) $$, '22023', null, 'and the save its own');
select throws_ok($$ select pg_temp.make('62', 'c7', array[-1]) $$, '23514', null, 'a set the table refuses');
select is((select count(*) from gym_workouts where id = pg_temp.u('62')), 0::bigint, 'takes the workout with it');

-- ── 3. Discarded ──
reset role;
update private.feature_flags set enabled = false where name = 'recently_deleted';
set local role authenticated;
select is(discard_gym_session(pg_temp.u('63')), 'not_found', 'a session is discarded before its first save, with the trash off');
select is(pg_temp.make('63', 'c8', array[5]), '{"status": "gone"}'::jsonb, 'which is then not stored');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('63'), pg_temp.u('a1'), 'Old app');
select is((select count(*) from gym_workouts where id = pg_temp.u('63')), 0::bigint, 'nor sent by an app that inserts it');
select pg_temp.make('64', 'c9', array[5]);
select is(discard_gym_session(pg_temp.u('64')), 'deleted', 'one already stored is deleted');
select is(pg_temp.make('64', 'ca', array[5]), '{"status": "gone"}'::jsonb, 'and a second first save of it is refused too');
select is(discard_gym_session(pg_temp.u('70')), 'not_found', 'someone else''s is not there to discard');
reset role;
select ok(exists (select 1 from gym_workouts where id = pg_temp.u('70')), 'and stays');
set local role anon;
select throws_ok($$ select discard_gym_session(pg_temp.u('64')) $$, '42501', null, 'nobody signed out may call it');
reset role;

select * from finish();
rollback;
