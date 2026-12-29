-- Pins migration 20280315100000 (decisions § 3118): the connector's gym reads,
-- create_gym_routine and its undo.
--
--   1. mcp_gym_workouts answers only the caller's own workouts in the window,
--      with their sets, leaves out follow-along sessions and in-flight
--      drafts, withholds a note that names heart rate, and never metadata.
--   2. mcp_gym_routines answers the caller's personal routines with exercises
--      and sets, marks the ones a connected app made, and leaves out club routines.
--   3. Both answer nothing without a live session.
--   4. A create stores loads in kg from either unit, in their own fields; a
--      repeated request_id returns the first routine and spends nothing; the
--      same id with other content is refused.
--   5. Each payload rule is refused under MCPV1 and writes nothing: no
--      request_id, a load in a name or note, an unknown field, a bad unit,
--      a load on a bodyweight move, load and percent together, no reps.
--   6. The flag off refuses under MCPF1.
--   7. Delete removes only a routine Claude made, not one public, followed
--      by a class or edited since, and keeps the logged workout.
--   8. create_session_plan's lifting refusal names create_gym_routine.
--   9. The flag is in mcp_tool_flags(); anon and authenticated cannot call
--      the functions.
begin;
select plan(47);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f100000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpgym.local', '', now(), now()),
  ('3f100000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpgym.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_gym_write', true), ('mcp_plan_write', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f100000-0000-4000-8000-00000000005a', '3f100000-0000-4000-8000-0000000000a1', now(), now());

insert into gym_workouts (id, user_id, started_at, title, notes, duration_s, metadata) values
  ('3f100000-0000-4000-8000-000000000101', '3f100000-0000-4000-8000-0000000000a1', now() - interval '2 days',
   'Legs', 'Kept heart rate under 150', 3000, '{"routine_id": "3f100000-0000-4000-8000-000000000201"}'),
  ('3f100000-0000-4000-8000-000000000102', '3f100000-0000-4000-8000-0000000000a1', now() - interval '1 day',
   'Yoga', null, 1800, '{"session_plan_id": "3f100000-0000-4000-8000-000000000999"}'),
  ('3f100000-0000-4000-8000-000000000103', '3f100000-0000-4000-8000-0000000000a1', now() - interval '1 hour',
   'In flight', null, null, '{"gym_session_draft": {"saved_at": "2031-01-01T00:00:00Z", "results": []}}'),
  ('3f100000-0000-4000-8000-000000000104', '3f100000-0000-4000-8000-0000000000b2', now() - interval '2 days',
   'Other runner', null, 2000, '{}');
insert into gym_sets (workout_id, set_index, exercise_name, reps, weight_kg, rpe) values
  ('3f100000-0000-4000-8000-000000000101', 0, 'Back squat', 5, 60, 7),
  ('3f100000-0000-4000-8000-000000000101', 1, 'Back squat', 5, 62.5, 8),
  ('3f100000-0000-4000-8000-000000000104', 0, 'Bench press', 5, 80, null);

insert into gym_routines (id, author_id, title, exercise_count) values
  ('3f100000-0000-4000-8000-000000000201', '3f100000-0000-4000-8000-0000000000a1', 'My own routine', 1),
  ('3f100000-0000-4000-8000-000000000202', '3f100000-0000-4000-8000-0000000000b2', 'Not mine', 0);
insert into gym_routine_exercises (id, routine_id, exercise_name, exercise_key, position) values
  ('3f100000-0000-4000-8000-000000000301', '3f100000-0000-4000-8000-000000000201', 'Deadlift', 'deadlift', 0);
insert into gym_routine_sets (routine_exercise_id, set_index, target_reps_min, target_reps_max, target_weight_kg) values
  ('3f100000-0000-4000-8000-000000000301', 0, 5, 5, 100);

create temporary table ids (k text primary key, v uuid) on commit drop;
grant all on ids to mcp_connector;

grant usage on schema extensions to mcp_connector;
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f100000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f100000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Gym workouts ──
select is((select count(*)::integer from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')), 1,
  'only the caller''s own logged gym workout: no follow-along, no draft, no other runner');
select is((select id from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')),
  '3f100000-0000-4000-8000-000000000101'::uuid, 'the logged workout is the one answered');
select is((select jsonb_array_length(sets) from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')), 2,
  'every set comes with it');
select is((select (sets -> 1 ->> 'weight_kg')::numeric from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')),
  62.5, 'loads are in kg as stored');
select is((select notes from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')), null,
  'a note that names heart rate is withheld');
select ok((select notes_withheld from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')),
  'and flagged as withheld');
select is((select from_routine_id from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')),
  '3f100000-0000-4000-8000-000000000201'::uuid, 'the routine it was done from is named');
select is((select logged_by_connected_app from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day')), false,
  'a workout the runner logged is not marked as a connected app''s');
select is((select count(*)::integer from mcp_gym_workouts(now() - interval '1 day', now() + interval '1 day')), 0,
  'the window is honoured');
select ok(not ('metadata' = any ((select p.proargnames from pg_proc p
                                     where p.proname = 'mcp_gym_workouts'
                                       and p.pronamespace = 'public'::regnamespace)::text[])),
  'metadata is not among the answered columns');

-- ── 2. Routines ──
select is((select count(*)::integer from mcp_gym_routines()), 1, 'only the caller''s own routines');
select is((select exercises -> 0 -> 'sets' -> 0 ->> 'weight_kg' from mcp_gym_routines()), '100.00',
  'with exercises and planned sets');
select ok((select not made_by_connected_app from mcp_gym_routines()), 'a routine the runner made is not marked as a connected app''s');

-- ── 4. Create ──
select lives_ok($$ insert into ids select 'lb', id from mcp_create_gym_routine('{
  "request_id": "pgtap-gym-0001", "title": "Strength A", "unit": "lb",
  "exercises": [
    {"name": "Back squat", "sets": [{"reps": 5, "load": 135, "rest_s": 120}, {"reps": 5, "reps_max": 8, "load": 135}]},
    {"name": "Plank", "modality": "time", "sets": [{"duration_s": 60}]},
    {"name": "Push-up", "modality": "bodyweight_reps", "sets": [{"set_type": "amrap"}]}
  ]}') $$, 'a routine with loads in pounds is created');
reset role;
select is((select s.target_weight_kg from gym_routine_sets s
             join gym_routine_exercises e on e.id = s.routine_exercise_id
            where e.routine_id = (select v from ids where k = 'lb') and s.set_index = 0 and e.position = 0),
  61.23::numeric(7,2), '135 lb is stored as 61.23 kg');
select is((select e.exercise_name from gym_routine_exercises e
            where e.routine_id = (select v from ids where k = 'lb') and e.position = 0),
  'Back squat', 'the name holds the exercise alone');
select is((select s.target_reps_max from gym_routine_sets s
             join gym_routine_exercises e on e.id = s.routine_exercise_id
            where e.routine_id = (select v from ids where k = 'lb') and e.position = 0 and s.set_index = 1),
  8, 'a rep range keeps its top');
select is((select exercise_count from gym_routines where id = (select v from ids where k = 'lb')), 3,
  'the exercise count is stamped');
set local role mcp_connector;
select lives_ok($$ insert into ids select 'kg', id from mcp_create_gym_routine('{
  "request_id": "pgtap-gym-0002", "title": "Strength B", "unit": "kg",
  "exercises": [{"name": "Deadlift", "sets": [{"reps": 3, "load": 100.5}, {"reps": 3, "percent_1rm": 85}]}]}') $$,
  'a routine in kg with a percent-of-max set is created');
reset role;
select is((select max(s.target_weight_kg) from gym_routine_sets s
             join gym_routine_exercises e on e.id = s.routine_exercise_id
            where e.routine_id = (select v from ids where k = 'kg')), 100.50::numeric(7,2), 'kg is stored as given');
set local role mcp_connector;
select ok((select made_by_connected_app from mcp_gym_routines() where id = (select v from ids where k = 'lb')),
  'a routine a connected app made is marked');
select is((select count(*)::integer from mcp_gym_routines() where made_by_claude is distinct from made_by_connected_app), 0,
  'and the old column says the same for the function still deployed');
select is((select id from mcp_create_gym_routine('{
  "request_id": "pgtap-gym-0002", "title": "Strength B", "unit": "kg",
  "exercises": [{"name": "Deadlift", "sets": [{"reps": 3, "load": 100.5}, {"reps": 3, "percent_1rm": 85}]}]}')),
  (select v from ids where k = 'kg'), 'a repeated request_id returns the first routine');
reset role;
select is((select count(*)::integer from gym_routines where author_id = '3f100000-0000-4000-8000-0000000000a1'), 3,
  'and creates nothing new');
set local role mcp_connector;
select throws_ok($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0002", "title": "Other", "unit": "kg",
  "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'MCPV1', 'this request_id already created a different routine; send a new request_id for a new routine',
  'the same request_id with other content is refused');

-- ── 5. Payload rules ──
select throws_like($$ select mcp_create_gym_routine('{"title": "T", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'request_id is required%', 'a create without request_id is refused');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0010", "title": "T", "unit": "kg",
  "exercises": [{"name": "Squat 60 kg", "sets": [{"reps": 5}]}]}') $$,
  'exercise 1: the name or notes carry a load in their text%', 'a load in an exercise name is refused');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0011", "title": "T", "unit": "kg",
  "exercises": [{"name": "Deadlift", "notes": "work up to 80% of 1RM", "sets": [{"reps": 5}]}]}') $$,
  'exercise 1: the name or notes carry a load in their text%', 'a load in an exercise note is refused');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0012", "title": "Bench @ 135 lb", "unit": "lb",
  "exercises": [{"name": "Bench press", "sets": [{"reps": 5}]}]}') $$,
  'routine: the title and notes must not carry a load%', 'a load in the title is refused');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0013", "title": "T", "unit": "kg",
  "exercises": [{"name": "Row", "sets": [{"reps": 8, "weight_kg": 40}]}]}') $$,
  'exercise 1, set 1: unknown field "weight_kg"%', 'an unknown field is refused by name, never dropped');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0014", "title": "T", "unit": "stone",
  "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'routine: unit must be "kg" or "lb"%', 'a unit other than kg or lb is refused');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0015", "title": "T", "unit": "kg",
  "exercises": [{"name": "Pull-up", "modality": "bodyweight_reps", "sets": [{"reps": 8, "load": 10}]}]}') $$,
  'exercise 1, set 1: a bodyweight_reps exercise takes no load%', 'a load on a bodyweight move is refused');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0016", "title": "T", "unit": "kg",
  "exercises": [{"name": "Squat", "sets": [{"reps": 5, "load": 60, "percent_1rm": 70}]}]}') $$,
  'exercise 1, set 1: give load or percent_1rm, not both', 'load and percent together are refused');
select throws_like($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0017", "title": "T", "unit": "kg",
  "exercises": [{"name": "Squat", "sets": [{"load": 60}]}]}') $$,
  'exercise 1, set 1: reps is required%', 'a loaded set with no reps is refused');
reset role;
select is((select count(*)::integer from gym_routines where author_id = '3f100000-0000-4000-8000-0000000000a1'), 3,
  'no refused create left a routine behind');
set local role mcp_connector;

-- ── 7. Delete ──
select throws_ok($$ select mcp_delete_gym_routine('3f100000-0000-4000-8000-000000000201') $$,
  'MCPN1', null, 'a routine the runner made cannot be deleted by Claude');
select throws_ok($$ select mcp_delete_gym_routine('3f100000-0000-4000-8000-000000000202') $$,
  'MCPN1', null, 'another runner''s routine reads as not found');
reset role;
update gym_routines set is_public_template = true where id = (select v from ids where k = 'kg');
set local role mcp_connector;
select throws_ok($$ select mcp_delete_gym_routine((select v from ids where k = 'kg')) $$,
  'MCPP1', null, 'a routine shared in the public library is not deleted');
reset role;
update gym_routines set is_public_template = false where id = (select v from ids where k = 'kg');
update gym_routine_sets s set target_weight_kg = 110 from gym_routine_exercises e
 where e.id = s.routine_exercise_id and e.routine_id = (select v from ids where k = 'kg') and s.set_index = 0;
set local role mcp_connector;
select throws_ok($$ select mcp_delete_gym_routine((select v from ids where k = 'kg')) $$,
  'MCPP1', 'This routine was edited since a connected app made it, so deleting it would lose the runner''s changes; the runner can delete it in Threkir.',
  'a routine the runner edited since is not deleted');
select ok(exists (select 1 from mcp_gym_routines() where id = (select v from ids where k = 'kg')), 'and is still there');
reset role;
update gym_routines set last_modified_at = now() + interval '1 minute' where id = (select v from ids where k = 'lb');
set local role mcp_connector;
select is((select title from mcp_delete_gym_routine((select v from ids where k = 'lb'))), 'Strength A',
  'a routine Claude made is deleted, though it was saved again unchanged');
select ok(not exists (select 1 from mcp_gym_routines() where id = (select v from ids where k = 'lb')), 'and is gone');

-- ── 8. Session plans send lifting here ──
select throws_like($$ select mcp_create_session_plan('{"request_id":"pgtap-gym-0030","title": "T", "blocks": [{"items": [{"movement_name": "Back squat 60 kg", "kind": "reps", "reps": 5}, {"movement_name": "Bench press @ 135 lb", "kind": "reps", "reps": 5}]}]}') $$,
  '%Save it with create_gym_routine instead%', 'the session plan refusal names create_gym_routine');

-- ── 6. Flag off; 3. no live session ──
reset role;
update private.feature_flags set enabled = false where name = 'mcp_gym_write';
set local role mcp_connector;
select throws_ok($$ select mcp_create_gym_routine('{"request_id": "pgtap-gym-0040", "title": "T", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}') $$,
  'MCPF1', 'Creating gym routines from a connected app is not switched on.', 'the flag off refuses');
select is((mcp_tool_flags() ->> 'gym_write')::boolean, false, 'mcp_tool_flags answers gym_write');
set local "request.jwt.claims" = '{"sub":"3f100000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f100000-0000-4000-8000-0000000000ff","client_id":"c1"}';
select is((select count(*)::integer from mcp_gym_workouts(now() - interval '30 days', now() + interval '1 day'))
          + (select count(*)::integer from mcp_gym_routines()), 0, 'without a live session both reads answer nothing');

-- ── 9. Grants ──
reset role;
select ok(not has_function_privilege('authenticated', 'public.mcp_create_gym_routine(jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.mcp_gym_workouts(timestamptz, timestamptz, integer)', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_gym_routines()', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_delete_gym_routine(uuid)', 'execute'),
  'app clients cannot call the connector''s gym functions');

select * from finish();
rollback;
