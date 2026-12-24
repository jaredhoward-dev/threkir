-- pgtap suite for `gym_exercise_sets` (migration 20280505100000): the exercise
-- history a client can page past PostgREST's 1,000-row cap. The paging itself
-- runs in the client (capped_reads.test.ts); here the pages are the SQL those
-- requests become.

begin;

select plan(10);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000b2001'::uuid, 'authenticated', 'authenticated',
   'lifter@gsets.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000b2099'::uuid, 'authenticated', 'authenticated',
   'stranger@gsets.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-0000000b2001', 'Lifter'),
  ('00000000-0000-0000-0000-0000000b2099', 'Stranger');

select tests.confirm_consent();

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000b2001"}';

-- 60 public sessions of 25 bench sets: 1,500, past one response.
insert into gym_workouts (id, user_id, title, started_at, is_public)
select ('bbbbbbbb-bbbb-bbbb-bbbb-' || lpad(w::text, 12, '0'))::uuid,
       '00000000-0000-0000-0000-0000000b2001', 'Bench', now() - make_interval(days => 61 - w), true
from generate_series(1, 60) as w;

insert into gym_sets (id, workout_id, set_index, exercise_name, reps, weight_kg)
select ('cccccccc-cccc-cccc-cccc-' || lpad(((w - 1) * 25 + i)::text, 12, '0'))::uuid,
       ('bbbbbbbb-bbbb-bbbb-bbbb-' || lpad(w::text, 12, '0'))::uuid, i,
       case when i % 2 = 0 then 'Gsets Bench' else '  gsets   BENCH ' end, 5, 60
from generate_series(1, 60) as w, generate_series(1, 25) as i;

-- The all-time record is the 1,400th set by id.
update gym_sets set weight_kg = 140, set_type = 'amrap'
where id = 'cccccccc-cccc-cccc-cccc-000000001400';

insert into gym_sets (workout_id, set_index, exercise_name, reps, weight_kg)
values
  ('bbbbbbbb-bbbb-bbbb-bbbb-000000000060', 30, 'Gsets Row', 8, 40),
  ('bbbbbbbb-bbbb-bbbb-bbbb-000000000060', 31, 'Gsets Squat', 5, 100);

select is(
  (select count(*)::int from gym_exercise_sets(array['Gsets Bench'])),
  1500,
  'every set of the exercise is returned, whatever spelling it was logged under'
);

select is(
  (select max(weight_kg) from (
     select weight_kg from gym_exercise_sets(array['Gsets Bench']) order by set_id limit 1000) p),
  60::numeric,
  'the record sits past the first thousand'
);

select results_eq(
  $$select weight_kg, set_type from (
      select * from gym_exercise_sets(array['Gsets Bench'])
      where set_id > 'cccccccc-cccc-cccc-cccc-000000001000'
      order by set_id limit 1000) p
    where weight_kg > 60$$,
  $$values (140::numeric, 'amrap')$$,
  'the page after the cursor carries it, with its set type'
);

select is(
  (select count(distinct set_id)::int from gym_exercise_sets(array['Gsets Bench'])),
  1500,
  'set_id is a total order: no two rows share one'
);

select results_eq(
  $$select normalised_name, count(*)::int
      from gym_exercise_sets(array['Gsets Bench', 'gsets bench', 'GSETS ROW'])
      group by 1 order by 1$$,
  $$values ('gsets bench', 1500), ('gsets row', 1)$$,
  'one call serves several exercises, and a repeated spelling repeats no row'
);

select is(
  (select count(*)::int from gym_exercise_sets(array['', '   ', null])),
  0,
  'blank and null names match nothing'
);

select is(
  (select count(*)::int from gym_exercise_sets(null)),
  0,
  'no list at all is no rows, not an error'
);

select is(
  (select count(*)::int from gym_exercise_set_history_batch(array['Gsets Bench'])),
  1500,
  'the reader an already open page calls still answers in its old shape'
);

-- The workouts are public, so RLS alone would show them.
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000b2099"}';
select is(
  (select count(*)::int from gym_exercise_sets(array['Gsets Bench'])),
  0,
  'another account reads none of them, public workouts included'
);

set local role anon;
select throws_ok(
  $$select * from gym_exercise_sets(array['Gsets Bench'])$$,
  '42501',
  null,
  'anon cannot call it'
);

select * from finish();
rollback;
