-- Pins 20280601100100 (decisions § 3273): a draft save that reaches the server
-- after the finish is refused, and every write a session makes on its way to
-- the finish still lands.

begin;
select plan(17);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('6d000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'draft@gym.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('6d000000-0000-0000-0000-0000000000a1', 'Draft');
select tests.confirm_consent();

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"6d000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

-- Starting a session: the first save is the insert that carries the marker.
select lives_ok(
  $$ insert into gym_workouts (id, user_id, title, started_at, duration_s, metadata)
     values ('6d000000-0000-0000-0000-00000000f001', '6d000000-0000-0000-0000-0000000000a1',
             'Leg day', '2028-06-01 07:00+00', 10,
             '{"routine_id":"r1","gym_session_draft":{"saved_at":"2028-06-01T07:00:10Z","steps":[],"results":[]}}') $$,
  'a session''s first save creates the row as a draft');

-- Saving again, as the web does it and as the phone does it.
select lives_ok(
  $$ update gym_workouts
        set duration_s = 20,
            metadata = '{"routine_id":"r1","gym_session_draft":{"saved_at":"2028-06-01T07:00:20Z","steps":[],"results":[{"step_index":0,"status":"skipped"}]}}'
      where id = '6d000000-0000-0000-0000-00000000f001' $$,
  'a later draft save by id lands');
select lives_ok(
  $$ insert into gym_workouts (id, user_id, title, started_at, duration_s, metadata)
     values ('6d000000-0000-0000-0000-00000000f001', '6d000000-0000-0000-0000-0000000000a1',
             'Leg day', '2028-06-01 07:00+00', 30,
             '{"routine_id":"r1","gym_session_draft":{"saved_at":"2028-06-01T07:00:30Z","steps":[],"results":[]}}')
     on conflict (id) do update
       set duration_s = excluded.duration_s, metadata = excluded.metadata $$,
  'and so does the phone''s upsert of a draft still in flight');
select is((select metadata #>> '{gym_session_draft,saved_at}' from gym_workouts
            where id = '6d000000-0000-0000-0000-00000000f001'),
  '2028-06-01T07:00:30Z', 'the newest snapshot is the one stored');

-- A write that does not touch the bag leaves a draft a draft.
select lives_ok(
  $$ update gym_workouts set title = 'Leg day (renamed)' where id = '6d000000-0000-0000-0000-00000000f001' $$,
  'a draft can be changed without resending its metadata');

-- Finishing replaces the bag with the execution trio.
select lives_ok(
  $$ update gym_workouts
        set duration_s = 1800,
            metadata = '{"routine_id":"r1","gym_adherence":"completed","gym_step_results":[]}'
      where id = '6d000000-0000-0000-0000-00000000f001' $$,
  'the finish lands and drops the marker');

-- The save that lost the race.
select throws_ok(
  $$ update gym_workouts
        set duration_s = 40,
            metadata = '{"routine_id":"r1","gym_session_draft":{"saved_at":"2028-06-01T07:00:40Z","steps":[],"results":[]}}'
      where id = '6d000000-0000-0000-0000-00000000f001' $$,
  'GYFD1', null, 'a draft save by id after the finish is refused');
select throws_ok(
  $$ insert into gym_workouts (id, user_id, title, started_at, duration_s, metadata)
     values ('6d000000-0000-0000-0000-00000000f001', '6d000000-0000-0000-0000-0000000000a1',
             'Leg day', '2028-06-01 07:00+00', 40,
             '{"routine_id":"r1","gym_session_draft":{"saved_at":"2028-06-01T07:00:40Z","steps":[],"results":[]}}')
     on conflict (id) do update
       set duration_s = excluded.duration_s, metadata = excluded.metadata $$,
  'GYFD1', null, 'and so is the phone''s upsert of an unsent copy of it');
select is((select metadata ->> 'gym_adherence' from gym_workouts
            where id = '6d000000-0000-0000-0000-00000000f001'),
  'completed', 'the finished workout keeps its verdict');
select is((select duration_s from gym_workouts where id = '6d000000-0000-0000-0000-00000000f001'),
  1800, 'and its duration: nothing of the refused save is stored');
select is((select metadata ? 'gym_session_draft' from gym_workouts
            where id = '6d000000-0000-0000-0000-00000000f001'),
  false, 'it is not a draft again');

-- A finished workout is still the runner's to edit, and to finish again.
select lives_ok(
  $$ update gym_workouts
        set notes = 'Felt strong',
            metadata = '{"routine_id":"r1","gym_adherence":"partial","gym_step_results":[]}'
      where id = '6d000000-0000-0000-0000-00000000f001' $$,
  'editing a finished workout, metadata included, still lands');

-- "Save as is" strips the marker and claims no verdict; the same rule holds after it.
select lives_ok(
  $$ insert into gym_workouts (id, user_id, title, started_at, metadata)
     values ('6d000000-0000-0000-0000-00000000f002', '6d000000-0000-0000-0000-0000000000a1',
             'Push day', '2028-06-02 07:00+00',
             '{"routine_id":"r2","gym_session_draft":{"saved_at":"2028-06-02T07:00:10Z","results":[]}}') $$,
  'a second session starts');
select lives_ok(
  $$ update gym_workouts set metadata = '{"routine_id":"r2"}'
      where id = '6d000000-0000-0000-0000-00000000f002' $$,
  'save as is drops the marker');
select throws_ok(
  $$ update gym_workouts
        set metadata = '{"routine_id":"r2","gym_session_draft":{"saved_at":"2028-06-02T07:00:20Z","results":[]}}'
      where id = '6d000000-0000-0000-0000-00000000f002' $$,
  'GYFD1', null, 'a draft save behind a save as is is refused too');

-- A workout logged by hand was never a draft and cannot become one.
select lives_ok(
  $$ insert into gym_workouts (id, user_id, title, started_at)
     values ('6d000000-0000-0000-0000-00000000f003', '6d000000-0000-0000-0000-0000000000a1',
             'By hand', '2028-06-03 07:00+00') $$,
  'a workout logged by hand is created with no marker');
select throws_ok(
  $$ update gym_workouts set metadata = '{"gym_session_draft":{"saved_at":"x","results":[]}}'
      where id = '6d000000-0000-0000-0000-00000000f003' $$,
  'GYFD1', null, 'and an update cannot turn it into a session in flight');

reset role;
select * from finish();
rollback;
