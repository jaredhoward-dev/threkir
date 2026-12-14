-- Pins migration 20280213100000 (decisions § 2980): plan_weeks.advice holds
-- the generator's structured week advice, its CHECK refuses an unknown key,
-- and the week-writing RPCs carry it: create_training_plan from the payload,
-- restart_training_plan, duplicate_plan_week and clone_plan_template from the
-- source week. The official catalogue's design comparison reads it on both
-- sides, so a regenerated payload that gains a step-back week is rewritten.

begin;
select plan(10);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('aeaeaeae-0000-0000-0000-0000000a0001', 'authenticated', 'authenticated', 'pwa@pwa.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name)
values ('aeaeaeae-0000-0000-0000-0000000a0001', 'PWA Runner')
on conflict (id) do nothing;

-- A finished two-week block whose second week stepped back, and a public
-- template of the same shape.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template)
values
  ('afafafaf-0000-0000-0000-0000000b0001', 'aeaeaeae-0000-0000-0000-0000000a0001', 'Old block', 'distance_10k', 10000, '2020-01-05', '2020-01-18', 3, 'completed', false, false),
  ('afafafaf-0000-0000-0000-0000000b0002', 'aeaeaeae-0000-0000-0000-0000000a0001', 'Template', 'distance_10k', 10000, '2020-01-05', '2020-01-18', 3, 'completed', true, true);
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m, advice) values
  ('a0a0a0a0-0000-0000-0000-0000000c0001', 'afafafaf-0000-0000-0000-0000000b0001', 0, 'build', 10000, null),
  ('a0a0a0a0-0000-0000-0000-0000000c0002', 'afafafaf-0000-0000-0000-0000000b0001', 1, 'build', 8000, 'step_back'),
  ('a0a0a0a0-0000-0000-0000-0000000c0003', 'afafafaf-0000-0000-0000-0000000b0002', 0, 'build', 10000, null),
  ('a0a0a0a0-0000-0000-0000-0000000c0004', 'afafafaf-0000-0000-0000-0000000b0002', 1, 'build', 8000, 'step_back');
insert into plan_workouts (week_id, scheduled_date, kind, target_distance_m) values
  ('a0a0a0a0-0000-0000-0000-0000000c0001', '2020-01-06', 'easy', 10000),
  ('a0a0a0a0-0000-0000-0000-0000000c0002', '2020-01-13', 'easy', 8000),
  ('a0a0a0a0-0000-0000-0000-0000000c0003', '2020-01-06', 'easy', 10000),
  ('a0a0a0a0-0000-0000-0000-0000000c0004', '2020-01-13', 'easy', 8000);

select col_is_null('public', 'plan_weeks', 'advice', 'plan_weeks.advice is nullable');

select throws_ok(
  $$ update plan_weeks set advice = 'recovery' where id = 'a0a0a0a0-0000-0000-0000-0000000c0001' $$,
  '23514', null,
  'plan_weeks_advice_check refuses a key outside the vocabulary'
);

create temp table pwa_out (label text primary key, plan_id uuid);
grant select, insert on pwa_out to authenticated;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"aeaeaeae-0000-0000-0000-0000000a0001","role":"authenticated"}';

insert into pwa_out select 'created', create_training_plan(
  '{"name":"New 10k","goal_event":"distance_10k","goal_distance_m":10000,"start_date":"2033-03-06","end_date":"2033-03-19","days_per_week":3}'::jsonb,
  '[{"week_index":0,"phase":"build","target_volume_m":10000,"workouts":[{"scheduled_date":"2033-03-07","kind":"easy","target_distance_m":10000}]},
    {"week_index":1,"phase":"build","target_volume_m":8000,"advice":"step_back","workouts":[{"scheduled_date":"2033-03-14","kind":"easy","target_distance_m":8000}]}]'::jsonb
);

select is(
  (select array_agg(w.advice order by w.week_index) from plan_weeks w
   join pwa_out o on o.plan_id = w.plan_id where o.label = 'created'),
  array[null, 'step_back']::text[],
  'create_training_plan stores each week''s advice from the payload'
);

insert into pwa_out select 'restarted',
  restart_training_plan('afafafaf-0000-0000-0000-0000000b0001', current_date + 7);

select is(
  (select array_agg(w.advice order by w.week_index) from plan_weeks w
   join pwa_out o on o.plan_id = w.plan_id where o.label = 'restarted'),
  array[null, 'step_back']::text[],
  'restart_training_plan carries the source weeks'' advice'
);

insert into pwa_out select 'cloned',
  clone_plan_template('afafafaf-0000-0000-0000-0000000b0002', '2035-01-07', 'refuse');

select is(
  (select array_agg(w.advice order by w.week_index) from plan_weeks w
   join pwa_out o on o.plan_id = w.plan_id where o.label = 'cloned'),
  array[null, 'step_back']::text[],
  'clone_plan_template carries the template weeks'' advice'
);

select lives_ok(
  $$ select duplicate_plan_week('afafafaf-0000-0000-0000-0000000b0001', 1) $$,
  'the owner duplicates the step-back week'
);

select is(
  (select array_agg(advice order by week_index) from plan_weeks
   where plan_id = 'afafafaf-0000-0000-0000-0000000b0001'),
  array[null, 'step_back', 'step_back']::text[],
  'duplicate_plan_week carries the source week''s advice onto the copy'
);

select is(
  (select advice from plan_weeks
   where plan_id = 'afafafaf-0000-0000-0000-0000000b0001' and week_index = 0),
  null,
  'a week without advice stays without'
);

reset role;

select is(
  private.official_plan_design_stored('afafafaf-0000-0000-0000-0000000b0002'),
  private.official_plan_design_from_payload(
    '[{"week_index":0,"phase":"build","target_volume_m":10000,"workouts":[{"day":1,"kind":"easy","target_distance_m":10000}]},
      {"week_index":1,"phase":"build","target_volume_m":8000,"advice":"step_back","workouts":[{"day":8,"kind":"easy","target_distance_m":8000}]}]'::jsonb),
  'the official design comparison reads a stored step-back week as the payload that carries it'
);

select isnt(
  private.official_plan_design_stored('afafafaf-0000-0000-0000-0000000b0002'),
  private.official_plan_design_from_payload(
    '[{"week_index":0,"phase":"build","target_volume_m":10000,"workouts":[{"day":1,"kind":"easy","target_distance_m":10000}]},
      {"week_index":1,"phase":"build","target_volume_m":8000,"workouts":[{"day":8,"kind":"easy","target_distance_m":8000}]}]'::jsonb),
  'and a payload without the advice as a different design, so the load rewrites it'
);

select * from finish();
rollback;
