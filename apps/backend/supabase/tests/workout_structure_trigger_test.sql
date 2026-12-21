-- Migration 20280307100000 (decisions § 3111): every writer of
-- plan_workouts.structure passes private.workout_structure_error, and a row
-- that already held broken steps can still be edited elsewhere.

begin;
select plan(13);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('e1e1e1e1-0000-0000-0000-0000000a0001', 'authenticated', 'authenticated', 'wst-owner@wst.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name)
values ('e1e1e1e1-0000-0000-0000-0000000a0001', 'WST Owner')
on conflict (id) do nothing;
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status)
values ('e2e2e2e2-0000-0000-0000-000000000001', 'e1e1e1e1-0000-0000-0000-0000000a0001', 'Steps', 'distance_10k', 10000,
        '2034-01-01', '2034-01-07', 4, 'active');
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m)
values ('e3e3e3e3-0000-0000-0000-000000000001', 'e2e2e2e2-0000-0000-0000-000000000001', 0, 'base', 20000);

-- An older row, written before the trigger existed.
alter table plan_workouts disable trigger plan_workouts_check_structure;
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, structure, notes)
values ('e4e4e4e4-0000-0000-0000-000000000001', 'e3e3e3e3-0000-0000-0000-000000000001', '2034-01-02', 'interval', 8000,
        '[{"distance_m": 400}]', 'Old');
alter table plan_workouts enable trigger plan_workouts_check_structure;
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, structure)
values ('e4e4e4e4-0000-0000-0000-000000000002', 'e3e3e3e3-0000-0000-0000-000000000001', '2034-01-03', 'tempo', 8000,
        '{"steady": {"distance_m": 5000, "pace_sec_per_km": 300}}');

select has_function('private', 'workout_structure_error', array['jsonb'], 'the validator has the name other functions call');
select is((select provolatile::text from pg_proc where oid = 'private.workout_structure_error(jsonb)'::regprocedure), 'i',
  'the validator is immutable');
select ok(not has_function_privilege('authenticated', 'private.workout_structure_error(jsonb)', 'execute'),
  'a client cannot call the validator directly');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"e1e1e1e1-0000-0000-0000-0000000a0001","role":"authenticated"}', true);

select throws_ok(
  $$ update plan_workouts set structure = '{"repeats": {"count": 9999, "distance_m": 400}}'
      where id = 'e4e4e4e4-0000-0000-0000-000000000002' $$,
  '22023',
  'plan_workouts: the steps of the workout on 2034-01-03 can''t be saved: repeats.count must be a whole number from 1 to 200',
  'a client update with 9,999 reps is refused');
select throws_ok(
  $$ insert into plan_workouts (week_id, scheduled_date, kind, structure)
     values ('e3e3e3e3-0000-0000-0000-000000000001', '2034-01-04', 'tempo', '{"steady": {"distance_m": "8 km"}}') $$,
  '22023',
  'plan_workouts: the steps of the workout on 2034-01-04 can''t be saved: steady.distance_m must be a number from 1 to 1000000',
  'a client insert with text as a distance is refused');
select is((select structure from plan_workouts where id = 'e4e4e4e4-0000-0000-0000-000000000002'),
  '{"steady": {"distance_m": 5000, "pace_sec_per_km": 300}}'::jsonb, 'the refused update changed nothing');
select lives_ok(
  $$ update plan_workouts set structure = '{"repeats": {"count": 6, "duration_s": 180, "recovery_duration_s": 120, "recovery_pace": "jog"}}'
      where id = 'e4e4e4e4-0000-0000-0000-000000000002' $$,
  'a client can save 6 x 3 min');

select lives_ok(
  $$ update plan_workouts set notes = 'New', structure = structure
      where id = 'e4e4e4e4-0000-0000-0000-000000000001' $$,
  'the note of an older row with broken steps can be edited, even when the steps are sent back unchanged');
select is((select notes from plan_workouts where id = 'e4e4e4e4-0000-0000-0000-000000000001'), 'New', 'and the note is saved');
select lives_ok(
  $$ update plan_workouts set structure = null where id = 'e4e4e4e4-0000-0000-0000-000000000001' $$,
  'and its broken steps can be cleared');
select throws_ok(
  $$ update plan_workouts set structure = '[]' where id = 'e4e4e4e4-0000-0000-0000-000000000001' $$,
  '22023',
  'plan_workouts: the steps of the workout on 2034-01-02 can''t be saved: workout steps must be an object',
  'but not replaced with other broken ones');

reset role;
set local role service_role;
select throws_ok(
  $$ update plan_workouts set structure = '5' where id = 'e4e4e4e4-0000-0000-0000-000000000002' $$,
  '22023',
  'plan_workouts: the steps of the workout on 2034-01-03 can''t be saved: workout steps must be an object',
  'service_role passes the same check');
reset role;

select is(
  (select count(*)::int from pg_trigger where tgrelid = 'public.plan_workouts'::regclass
     and tgname = 'plan_workouts_check_structure' and tgenabled = 'O'),
  1, 'the trigger is on for every role');

select * from finish();
rollback;
