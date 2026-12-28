-- Pins 20280422110000 (issue #1684 P3.5, decisions § 3202): the trash behind
-- "Recently deleted".
--
--   1. The switch off refuses all four functions and changes nothing.
--   2. A delete takes the item and every row under it off its tables; a restore
--      puts back identical rows under the same ids, for all four kinds.
--   3. Classes and connector records that pointed at an item are linked again,
--      and only where the runner may still do that.
--   4. Restoring twice, over an existing id, or over a re-import overwrites
--      nothing.
--   5. Another runner, a signed-out caller and the connector reach none of it.
--   6. Consent withdrawal empties the health values, and no restore returns them.
--   7. Expiry at 28 days and not before; the alert past 29.
--   8. The list of child tables matches the foreign keys in the catalogue.
--   9. Account deletion leaves nothing.
begin;
select plan(90);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@trash.local', '', now(), now()),
  ('5f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@trash.local', '', now(), now()),
  ('5f000000-0000-4000-8000-0000000000c3', 'authenticated', 'authenticated', 'c@trash.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '5f000000-%';

insert into clubs (id, owner_id, name, slug, is_public) values
  ('5f000000-0000-4000-8000-00000000c001', '5f000000-0000-4000-8000-0000000000a1', 'Trash Test Club', 'trash-test-club', true);

insert into food_log (id, user_id, started_at, item_name, meal_slot, calories, protein_g, carbs_g, fat_g, fiber_g, sodium_mg,
                      is_public, external_id, product_ref, is_estimate, logged_by_connector, last_modified_at, created_at)
values ('5f000000-0000-4000-8000-000000000f01', '5f000000-0000-4000-8000-0000000000a1', '2031-02-03 07:15:30.123456+00',
        'Porridge', 'breakfast', 350, 12.5, 55.1, 7, 8.2, 120.5, true, 'mcp:trash-test:0', 'off:123', true, true,
        '2031-02-03 07:16:00.654321+00', '2031-02-03 07:15:31+00');

insert into gym_routines (id, author_id, title, notes, periodisation, exercise_count, external_id, club_id, last_modified_at, created_at) values
  ('5f000000-0000-4000-8000-000000000a01', '5f000000-0000-4000-8000-0000000000a1', 'Strength A', 'Slow down', 'linear', 2, 'ext-a',
   '5f000000-0000-4000-8000-00000000c001', '2031-01-05 10:00:00.000123+00', '2031-01-01 09:00+00');
insert into gym_routine_exercises (id, routine_id, exercise_name, position, superset_group, superset_order, modality, progression, progression_params, notes) values
  ('5f000000-0000-4000-8000-000000000a11', '5f000000-0000-4000-8000-000000000a01', 'Back squat', 0, 1, 0, 'weight_reps', 'linear', '{"step_kg": 2.5}', 'Below parallel'),
  ('5f000000-0000-4000-8000-000000000a12', '5f000000-0000-4000-8000-000000000a01', 'Plank', 1, 1, 1, 'time', 'none', '{}', null);
insert into gym_routine_sets (id, routine_exercise_id, set_index, set_type, target_reps_min, target_reps_max, target_weight_kg, target_rpe, rest_s, tempo, target_duration_s) values
  ('5f000000-0000-4000-8000-000000000a21', '5f000000-0000-4000-8000-000000000a11', 0, 'warmup', 5, 8, 60.50, 7.5, 90, '31X1', null),
  ('5f000000-0000-4000-8000-000000000a22', '5f000000-0000-4000-8000-000000000a11', 1, 'working', 5, 5, 80, 8, 120, null, null),
  ('5f000000-0000-4000-8000-000000000a23', '5f000000-0000-4000-8000-000000000a12', 0, 'working', null, null, null, null, 60, null, 45);

insert into session_plans (id, author_id, club_id, title, discipline, equipment, est_duration_min, is_public, checkin_label, wait_between_steps, created_at, updated_at) values
  ('5f000000-0000-4000-8000-000000000b01', '5f000000-0000-4000-8000-0000000000a1', '5f000000-0000-4000-8000-00000000c001',
   'Morning yoga', 'yoga', 'mat', 20, true, 'How is your back?', false, '2031-01-01 09:00+00', '2031-01-02 09:00:00.5+00');
insert into session_plan_blocks (id, plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s) values
  ('5f000000-0000-4000-8000-000000000b11', '5f000000-0000-4000-8000-000000000b01', 0, 'Warm up', 2, 10, 30);
insert into session_plan_items (id, plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue) values
  ('5f000000-0000-4000-8000-000000000b21', '5f000000-0000-4000-8000-000000000b01', '5f000000-0000-4000-8000-000000000b11', 0, 'Low lunge', 'hold', 30, null, true, null, 'Breathe'),
  ('5f000000-0000-4000-8000-000000000b22', '5f000000-0000-4000-8000-000000000b01', null, 1, 'Cat cow', 'reps', null, 10, false, 'slow', null);

insert into gym_workouts (id, user_id, title, started_at, duration_s, notes, is_public, external_id, metadata, last_modified_at, created_at) values
  ('5f000000-0000-4000-8000-000000000d01', '5f000000-0000-4000-8000-0000000000a1', 'Legs', '2031-02-01 18:00+00', 3000, 'Felt good', true, 'ext-w',
   '{"routine_id": "5f000000-0000-4000-8000-000000000a01", "session_checkin": {"label": "Back?", "score": 4}}',
   '2031-02-01 19:00:00.000001+00', '2031-02-01 19:00+00');
insert into gym_sets (id, workout_id, set_index, exercise_name, reps, weight_kg, rpe, duration_s, set_type) values
  ('5f000000-0000-4000-8000-000000000d11', '5f000000-0000-4000-8000-000000000d01', 0, 'Back squat', 5, 80.25, 8, null, 'working'),
  ('5f000000-0000-4000-8000-000000000d12', '5f000000-0000-4000-8000-000000000d01', 1, 'Plank', null, null, null, 60, 'amrap');

insert into events (id, club_id, title, starts_at, author_id, gym_routine_id, session_plan_id) values
  ('5f000000-0000-4000-8000-00000000e001', '5f000000-0000-4000-8000-00000000c001', 'Strength class', now() + interval '3 days',
   '5f000000-0000-4000-8000-0000000000a1', '5f000000-0000-4000-8000-000000000a01', null),
  ('5f000000-0000-4000-8000-00000000e002', '5f000000-0000-4000-8000-00000000c001', 'Yoga class', now() + interval '3 days',
   '5f000000-0000-4000-8000-0000000000a1', null, '5f000000-0000-4000-8000-000000000b01'),
  ('5f000000-0000-4000-8000-00000000e003', '5f000000-0000-4000-8000-00000000c001', 'Changed class', now() + interval '4 days',
   '5f000000-0000-4000-8000-0000000000a1', '5f000000-0000-4000-8000-000000000a01', null);
insert into private.mcp_gym_routine_requests (user_id, request_id, payload_hash, routine_id, content_hash) values
  ('5f000000-0000-4000-8000-0000000000a1', 'trash-routine', 'h', '5f000000-0000-4000-8000-000000000a01',
   private.gym_routine_content_hash('5f000000-0000-4000-8000-000000000a01'));
insert into private.mcp_session_plan_requests (user_id, request_id, payload_hash, plan_id) values
  ('5f000000-0000-4000-8000-0000000000a1', 'trash-plan', 'h', '5f000000-0000-4000-8000-000000000b01');
insert into private.mcp_gym_workout_requests (user_id, request_id, payload_hash, workout_id, content_hash) values
  ('5f000000-0000-4000-8000-0000000000a1', 'trash-workout', 'h', '5f000000-0000-4000-8000-000000000d01',
   private.gym_workout_content_hash('5f000000-0000-4000-8000-000000000d01'));

-- Every stored row of the four items, as the tables hold it now.
create or replace function pg_temp.stored(p_kind text) returns jsonb language sql security definer as $$
  select case p_kind
    when 'food' then (select jsonb_agg(to_jsonb(f)) from public.food_log f where f.id = '5f000000-0000-4000-8000-000000000f01')
    when 'gym_workout' then (select jsonb_build_array(
      (select jsonb_agg(to_jsonb(w)) from public.gym_workouts w where w.id = '5f000000-0000-4000-8000-000000000d01'),
      (select jsonb_agg(to_jsonb(s) order by s.id) from public.gym_sets s where s.workout_id = '5f000000-0000-4000-8000-000000000d01')))
    when 'gym_routine' then (select jsonb_build_array(
      (select jsonb_agg(to_jsonb(r)) from public.gym_routines r where r.id = '5f000000-0000-4000-8000-000000000a01'),
      (select jsonb_agg(to_jsonb(e) order by e.id) from public.gym_routine_exercises e where e.id::text like '5f000000-%a1_'),
      (select jsonb_agg(to_jsonb(s) order by s.id) from public.gym_routine_sets s where s.id::text like '5f000000-%a2_')))
    when 'session_plan' then (select jsonb_build_array(
      (select jsonb_agg(to_jsonb(p)) from public.session_plans p where p.id = '5f000000-0000-4000-8000-000000000b01'),
      (select jsonb_agg(to_jsonb(b) order by b.id) from public.session_plan_blocks b where b.id::text like '5f000000-%b1_'),
      (select jsonb_agg(to_jsonb(i) order by i.id) from public.session_plan_items i where i.id::text like '5f000000-%b2_')))
  end;
$$;
create temporary table before_delete on commit drop as
  select k as kind, pg_temp.stored(k) as rows from unnest(array['food', 'gym_workout', 'gym_routine', 'session_plan']) k;
grant select on before_delete to authenticated;

-- ── 1. The switch ──
delete from private.feature_flags where name = 'recently_deleted';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select throws_ok($$ select move_to_trash('food', '5f000000-0000-4000-8000-000000000f01') $$, '0A000', null, 'switch off: no move');
select throws_ok($$ select restore_deleted_item('food', '5f000000-0000-4000-8000-000000000f01') $$, '0A000', null, 'switch off: no restore');
select throws_ok($$ select * from list_deleted_items() $$, '0A000', null, 'switch off: no list');
select throws_ok($$ select delete_for_good('food', '5f000000-0000-4000-8000-000000000f01') $$, '0A000', null, 'switch off: no delete for good');
reset role;
select is(pg_temp.stored('food'), (select rows from before_delete where kind = 'food'), 'and the item is untouched');
insert into private.feature_flags (name, enabled) values ('recently_deleted', true);

-- ── 5a. Another runner cannot delete ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is(move_to_trash('food', '5f000000-0000-4000-8000-000000000f01'), 'not_found', 'another runner cannot trash a food entry');
select is(move_to_trash('gym_workout', '5f000000-0000-4000-8000-000000000d01'), 'not_found', 'nor a public workout');
select is(move_to_trash('gym_routine', '5f000000-0000-4000-8000-000000000a01'), 'not_found', 'nor a routine');
select is(move_to_trash('session_plan', '5f000000-0000-4000-8000-000000000b01'), 'not_found', 'nor a public session plan');
reset role;
select is((select jsonb_agg(pg_temp.stored(kind) order by kind) from before_delete), (select jsonb_agg(rows order by kind) from before_delete),
  'and every row is as it was');

-- ── 2. Delete and restore ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select throws_ok($$ select move_to_trash('route', '5f000000-0000-4000-8000-000000000f01') $$, '22023', null, 'an unknown kind is refused');
select throws_ok($$ select move_to_trash('food', null) $$, '22023', null, 'and a missing id');
select is(move_to_trash('food', '5f000000-0000-4000-8000-000000000f01'), 'moved', 'a food entry goes to the trash');
select is(move_to_trash('gym_workout', '5f000000-0000-4000-8000-000000000d01'), 'moved', 'a gym workout does');
select is(move_to_trash('gym_routine', '5f000000-0000-4000-8000-000000000a01'), 'moved', 'a routine does');
select is(move_to_trash('session_plan', '5f000000-0000-4000-8000-000000000b01'), 'moved', 'a session plan does');
select is(move_to_trash('food', '5f000000-0000-4000-8000-000000000f01'), 'not_found', 'an item already gone is not found');
reset role;
select ok(pg_temp.stored('food') is null, 'the food entry is off its table');
select is(pg_temp.stored('gym_workout'), '[null, null]'::jsonb, 'the workout and its sets are');
select is(pg_temp.stored('gym_routine'), '[null, null, null]'::jsonb, 'the routine, its exercises and sets are');
select is(pg_temp.stored('session_plan'), '[null, null, null]'::jsonb, 'the plan, its blocks and items are');
select is((select count(*)::int from events where id::text like '5f000000-%' and (gym_routine_id is not null or session_plan_id is not null)), 0,
  'the classes lose what was attached');

set local role authenticated;
select is(
  (select jsonb_object_agg(item_kind, jsonb_build_array(name, item_date)) from list_deleted_items()),
  jsonb_build_object(
    'food', jsonb_build_array('Porridge', '2031-02-03 07:15:30.123456+00'::timestamptz),
    'gym_workout', jsonb_build_array('Legs', '2031-02-01 18:00+00'::timestamptz),
    'gym_routine', jsonb_build_array('Strength A', null),
    'session_plan', jsonb_build_array('Morning yoga', null)),
  'the list names each item and its date');
select is((select count(distance_m)::int + count(duration_s)::int from list_deleted_items()), 0, 'nothing but a run has a distance or a duration');
select is((select array_agg(distinct expires_at - deleted_at) from list_deleted_items()), array[interval '28 days'], 'each expires 28 days on');
select is((select count(*)::int from list_deleted_items(null, 1)), 1, 'the list takes a limit');
select is((select count(*)::int from list_deleted_items(now() - interval '1 day')), 0, 'and a page to start before');

-- ── 5b. Nobody else sees, restores or deletes ──
select throws_ok($$ select content from deleted_items $$, '42501', null, 'the runner cannot read the stored rows');
select throws_ok($$ update deleted_items set deleted_at = now() $$, '42501', null, 'or change them');
select throws_ok($$ insert into deleted_items (user_id, item_kind, item_id, content)
  values ('5f000000-0000-4000-8000-0000000000a1', 'food', gen_random_uuid(), '{}') $$, '42501', null, 'or plant one');
select throws_ok($$ delete from deleted_items $$, '42501', null, 'or delete past the function');
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is((select count(*)::int from list_deleted_items()), 0, 'another runner sees none of it');
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-000000000f01'), 'not_found', 'cannot restore it');
select is(delete_for_good('food', '5f000000-0000-4000-8000-000000000f01'), false, 'and cannot delete it for good');
set local role anon;
select throws_ok($$ select * from list_deleted_items() $$, '42501', null, 'a signed-out caller is refused');
reset role;
set local "request.jwt.claims" = '{}';
select is((select count(*)::int from deleted_items where user_id = '5f000000-0000-4000-8000-0000000000a1'), 4, 'all four are still in the trash');
select ok(
  not has_function_privilege('mcp_connector', 'public.move_to_trash(text, uuid, timestamptz)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.restore_deleted_item(text, uuid)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.list_deleted_items(timestamptz, integer)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.delete_for_good(text, uuid)', 'execute')
  and not has_table_privilege('mcp_connector', 'public.deleted_items', 'select'),
  'the connector role reaches neither the table nor the functions');

-- One class gets a plan of its own while the routine is in the trash.
insert into session_plans (id, author_id, title) values
  ('5f000000-0000-4000-8000-000000000b09', '5f000000-0000-4000-8000-0000000000a1', 'Stand-in');
update events set session_plan_id = '5f000000-0000-4000-8000-000000000b09' where id = '5f000000-0000-4000-8000-00000000e003';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-000000000f01'), 'restored', 'the food entry comes back');
select is(restore_deleted_item('gym_workout', '5f000000-0000-4000-8000-000000000d01'), 'restored', 'the workout does');
select is(restore_deleted_item('gym_routine', '5f000000-0000-4000-8000-000000000a01'), 'restored', 'the routine does');
select is(restore_deleted_item('session_plan', '5f000000-0000-4000-8000-000000000b01'), 'restored', 'the session plan does');
reset role;
select is(pg_temp.stored('food'), (select rows from before_delete where kind = 'food'), 'identical food entry');
select is(pg_temp.stored('gym_workout'), (select rows from before_delete where kind = 'gym_workout'), 'identical workout and sets, totals included');
select is(pg_temp.stored('gym_routine'), (select rows from before_delete where kind = 'gym_routine'), 'identical routine, exercises and sets');
select is(pg_temp.stored('session_plan'), (select rows from before_delete where kind = 'session_plan'), 'identical plan, blocks and items');

-- ── 3. What pointed at them ──
select is((select gym_routine_id from events where id = '5f000000-0000-4000-8000-00000000e001'),
  '5f000000-0000-4000-8000-000000000a01'::uuid, 'the class follows the routine again');
select is((select session_plan_id from events where id = '5f000000-0000-4000-8000-00000000e002'),
  '5f000000-0000-4000-8000-000000000b01'::uuid, 'and the other the plan');
select ok((select gym_routine_id is null and session_plan_id = '5f000000-0000-4000-8000-000000000b09' from events where id = '5f000000-0000-4000-8000-00000000e003'),
  'a class given something else since keeps it');
select is((select routine_id from private.mcp_gym_routine_requests where request_id = 'trash-routine'),
  '5f000000-0000-4000-8000-000000000a01'::uuid, 'the routine is a connected app''s again');
select is((select plan_id from private.mcp_session_plan_requests where request_id = 'trash-plan'),
  '5f000000-0000-4000-8000-000000000b01'::uuid, 'and so is the plan');
select is((select workout_id from private.mcp_gym_workout_requests where request_id = 'trash-workout'),
  '5f000000-0000-4000-8000-000000000d01'::uuid, 'and the workout');

-- ── 4. Twice, and over something else ──
set local role authenticated;
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-000000000f01'), 'already_restored', 'a restore sent again says so');
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-0000000000ff'), 'not_found', 'an id never trashed is not found');
select is(move_to_trash('food', '5f000000-0000-4000-8000-000000000f01'), 'moved', 'the entry is deleted again');
insert into food_log (id, user_id, item_name, meal_slot) values
  ('5f000000-0000-4000-8000-000000000f01', '5f000000-0000-4000-8000-0000000000a1', 'Saved again', 'lunch');
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-000000000f01'), 'conflict', 'a restore over an existing id is refused');
select is((select item_name from food_log where id = '5f000000-0000-4000-8000-000000000f01'), 'Saved again', 'the row there is kept');
select is((select name from list_deleted_items()), 'Porridge', 'and the item stays in the trash');
select is(move_to_trash('food', '5f000000-0000-4000-8000-000000000f01'), 'moved', 'trashing the same id again');
select is((select array_agg(name) from list_deleted_items()), array['Saved again'], 'keeps the copy deleted last');
select is(delete_for_good('food', '5f000000-0000-4000-8000-000000000f01'), true, 'delete for good takes it');
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-000000000f01'), 'not_found', 'and it cannot come back');

select is(move_to_trash('gym_workout', '5f000000-0000-4000-8000-000000000d01'), 'moved', 'the workout is deleted again');
insert into gym_workouts (id, user_id, title, external_id) values
  ('5f000000-0000-4000-8000-000000000d02', '5f000000-0000-4000-8000-0000000000a1', 'Imported again', 'ext-w');
select is(restore_deleted_item('gym_workout', '5f000000-0000-4000-8000-000000000d01'), 'conflict', 'a restore over a re-import is refused');
reset role;
select ok(
  not exists (select 1 from gym_workouts where id = '5f000000-0000-4000-8000-000000000d01')
  and exists (select 1 from deleted_items where item_id = '5f000000-0000-4000-8000-000000000d01'),
  'whole or not at all: nothing half restored, and still in the trash');
delete from gym_workouts where id = '5f000000-0000-4000-8000-000000000d02';

insert into exercises (id, author_id, name) values
  ('5f000000-0000-4000-8000-000000000c91', '5f000000-0000-4000-8000-0000000000a1', 'Trash sled drag'),
  ('5f000000-0000-4000-8000-000000000c92', '5f000000-0000-4000-8000-0000000000a1', 'Trash sled push');
insert into gym_workouts (id, user_id, title) values
  ('5f000000-0000-4000-8000-000000000d03', '5f000000-0000-4000-8000-0000000000a1', 'Sleds');
insert into gym_sets (workout_id, set_index, exercise_name, exercise_id, reps) values
  ('5f000000-0000-4000-8000-000000000d03', 0, 'Trash sled drag', '5f000000-0000-4000-8000-000000000c91', 5),
  ('5f000000-0000-4000-8000-000000000d03', 1, 'Trash sled push', '5f000000-0000-4000-8000-000000000c92', 5);
set local role authenticated;
select move_to_trash('gym_workout', '5f000000-0000-4000-8000-000000000d03');
delete from exercises where id = '5f000000-0000-4000-8000-000000000c91';
select is(restore_deleted_item('gym_workout', '5f000000-0000-4000-8000-000000000d03'), 'restored',
  'a workout comes back after its own exercise was deleted');
select is((select array_agg(exercise_name || ' ' || coalesce(right(exercise_id::text, 3), 'none') order by set_index)
             from gym_sets where workout_id = '5f000000-0000-4000-8000-000000000d03'),
  array['Trash sled drag none', 'Trash sled push c92'], 'by name where the exercise is gone, linked where it is not');
reset role;
delete from gym_workouts where id = '5f000000-0000-4000-8000-000000000d03';

-- ── 3b. A club the runner no longer runs, and a disputed name ──
set local role authenticated;
select is(move_to_trash('session_plan', '5f000000-0000-4000-8000-000000000b01'), 'moved', 'the club plan is deleted');
reset role;
set local "request.jwt.claims" = '{}';
alter table club_members disable trigger user;
update club_members set role = 'member' where club_id = '5f000000-0000-4000-8000-00000000c001' and user_id = '5f000000-0000-4000-8000-0000000000a1';
alter table club_members enable trigger user;
insert into gym_routines (id, author_id, title, is_public_template) values
  ('5f000000-0000-4000-8000-000000000a02', '5f000000-0000-4000-8000-0000000000a1', 'Library routine', true);
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(restore_deleted_item('session_plan', '5f000000-0000-4000-8000-000000000b01'), 'restored', 'someone who left the club''s admins restores it');
select ok((select club_id is null from session_plans where id = '5f000000-0000-4000-8000-000000000b01'), 'as a personal plan');
select ok((select session_plan_id is null from events where id = '5f000000-0000-4000-8000-00000000e002'), 'and the club''s class is left alone');
select is(move_to_trash('gym_routine', '5f000000-0000-4000-8000-000000000a02'), 'moved', 'a library routine is deleted');
reset role;
insert into organiser_dispute_actions (target_kind, target_id, organiser_club_name, action)
values ('gym_routine', '5f000000-0000-4000-8000-000000000a02', 'Trash Test Club', 'takedown');
set local role authenticated;
select is(restore_deleted_item('gym_routine', '5f000000-0000-4000-8000-000000000a02'), 'restored', 'and restored after a takedown');
select is((select is_public_template from gym_routines where id = '5f000000-0000-4000-8000-000000000a02'), false, 'unshared');

-- ── 6. Consent withdrawn ──
insert into food_log (id, user_id, item_name, meal_slot) values
  ('5f000000-0000-4000-8000-000000000f03', '5f000000-0000-4000-8000-0000000000a1', 'Soup', 'dinner');
select is(move_to_trash('food', '5f000000-0000-4000-8000-000000000f03'), 'moved', 'a meal is in the trash beside the workout');
select withdraw_health_data_consent();
reset role;
select is(
  (select array_agg(item_kind) from deleted_items where user_id = '5f000000-0000-4000-8000-0000000000a1'),
  array['gym_workout'], 'withdrawal removes the meal from the trash at once');
select is(
  (select content #> '{gym_workouts,0,metadata}' from deleted_items where item_id = '5f000000-0000-4000-8000-000000000d01'),
  '{"routine_id": "5f000000-0000-4000-8000-000000000a01"}'::jsonb, 'and the check-in score from the workout');
update user_profiles set health_data_consent_at = now() where id = '5f000000-0000-4000-8000-0000000000a1';
set local role authenticated;
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-000000000f03'), 'not_found', 'consent given again does not bring the meal back');
select is(restore_deleted_item('gym_workout', '5f000000-0000-4000-8000-000000000d01'), 'restored', 'the workout comes back');
select ok(
  (select not metadata ? 'session_checkin' and last_modified_at > '2031-02-01 19:00:00.000001+00' from gym_workouts where id = '5f000000-0000-4000-8000-000000000d01'),
  'without the score, and newer than a phone''s copy that has it');

-- ── 7. Expiry ──
reset role;
insert into deleted_items (user_id, item_kind, item_id, name, content, deleted_at) values
  ('5f000000-0000-4000-8000-0000000000c3', 'food', '5f000000-0000-4000-8000-000000000101', 'Day 27', '{"food_log": []}', now() - interval '28 days' + interval '1 minute'),
  ('5f000000-0000-4000-8000-0000000000c3', 'food', '5f000000-0000-4000-8000-000000000102', 'Day 28', '{"food_log": []}', now() - interval '28 days'),
  ('5f000000-0000-4000-8000-0000000000c3', 'food', '5f000000-0000-4000-8000-000000000103', 'Day 29', '{"food_log": []}', now() - interval '29 days 1 minute');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5f000000-0000-4000-8000-0000000000c3","role":"authenticated"}';
select is((select array_agg(name) from list_deleted_items()), array['Day 27'], 'an expired item is not listed, purged or not');
select is(restore_deleted_item('food', '5f000000-0000-4000-8000-000000000102'), 'not_found', 'nor restored');
reset role;
select throws_ok(
  (select command from cron.job where jobname = 'deleted-items-overdue-alert'), 'P0001', null, 'the alert fails its run past 29 days');
select is(private.purge_deleted_items(), 2, 'the purge takes what is 28 days old');
select is((select array_agg(name) from deleted_items where user_id = '5f000000-0000-4000-8000-0000000000c3'), array['Day 27'], 'and not a minute sooner');
select lives_ok((select command from cron.job where jobname = 'deleted-items-overdue-alert'), 'then the alert is quiet');
select is((select command from cron.job where jobname = 'purge-deleted-items'), 'select private.purge_deleted_items()', 'the purge has its schedule');

-- ── 8. No child table forgotten ──
select is_empty($$
  with recursive kinds as (
    select k, private.deleted_item_tables(k) as named from unnest(array['food', 'gym_workout', 'gym_routine', 'session_plan']) k
  ), reached as (
    select k, format('public.%I', named[1])::regclass::oid as rel from kinds
    union
    select r.k, c.conrelid from reached r join pg_constraint c on c.confrelid = r.rel and c.contype = 'f' and c.confdeltype = 'c'
  )
  (select k, rel::regclass::text from reached except select k, unnest(named) from kinds)
  union all
  (select k, unnest(named) from kinds except select k, rel::regclass::text from reached)
$$, 'every table that cascades from an item is kept with it');
select is(
  (select array_agg(c.conrelid::regclass::text || '.' || a.attname order by (c.conrelid::regclass::text || '.' || a.attname) collate "C")
     from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f' and c.confdeltype <> 'c'
      and c.confrelid in ('public.food_log'::regclass, 'public.gym_workouts'::regclass, 'public.gym_sets'::regclass,
                          'public.gym_routines'::regclass, 'public.gym_routine_exercises'::regclass, 'public.gym_routine_sets'::regclass,
                          'public.session_plans'::regclass, 'public.session_plan_blocks'::regclass, 'public.session_plan_items'::regclass)),
  array['events.gym_routine_id', 'events.session_plan_id', 'private.mcp_gym_routine_requests.routine_id', 'private.mcp_gym_workout_requests.workout_id',
        'private.mcp_session_plan_requests.plan_id'],
  'and every other reference to one is among those a restore links again');

select throws_ok(
  $$insert into deleted_items (user_id, item_kind, item_id, name, content)
    values ('5f000000-0000-4000-8000-0000000000a1', 'food', gen_random_uuid(), repeat('a', 201), '{}')$$,
  '23514', null, 'a name longer than any item can hold is refused');

-- ── 9. Account deletion ──
delete from auth.users where id = '5f000000-0000-4000-8000-0000000000c3';
select is((select count(*)::int from deleted_items where user_id = '5f000000-0000-4000-8000-0000000000c3'), 0, 'the account takes its trash with it');

select * from finish();
rollback;
