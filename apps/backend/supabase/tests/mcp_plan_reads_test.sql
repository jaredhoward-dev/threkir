-- Pins migrations 20280301100000 (decisions § 3105), 20280805100100
-- and 20280805100200 (decisions § 3629): the connector's plan reads.
--
--   1. mcp_training_plans returns the token user's active and paused plans and
--      says who wrote each; mcp_plan_workouts returns their workouts with
--      notes, steps and completion.
--   2. Heart rate never leaves: a note or pace zone naming it is withheld
--      whole, and steps hold only the keys the recorder runs.
--   3. A workout completed by a run from an excluded source says so, with no
--      id, date or distance.
--   4. Another runner's plan, a template, and a revoked grant read nothing.
--   5. The role cannot select a plan's name or a workout's pace zone or race
--      name directly, and no row is hidden from its other columns for them.
begin;
select plan(32);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3d000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpplan.local', '', now(), now()),
  ('3d000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpplan.local', '', now(), now());

select tests.confirm_consent();

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3d000000-0000-4000-8000-00000000005a', '3d000000-0000-4000-8000-0000000000a1', now(), now());

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template) values
  ('3d000000-0000-4000-8000-000000000a01', '3d000000-0000-4000-8000-0000000000a1', 'A active', 'distance_10k', 10000, current_date - 10, current_date + 30, 4, 'active', false),
  ('3d000000-0000-4000-8000-000000000a02', '3d000000-0000-4000-8000-0000000000a1', 'A paused', 'distance_10k', 10000, current_date + 40, current_date + 80, 4, 'active', false),
  ('3d000000-0000-4000-8000-000000000a03', '3d000000-0000-4000-8000-0000000000a1', 'A done', 'distance_10k', 10000, current_date - 90, current_date - 50, 4, 'completed', false),
  ('3d000000-0000-4000-8000-000000000b01', '3d000000-0000-4000-8000-0000000000b2', 'B active', 'distance_10k', 10000, current_date - 10, current_date + 30, 4, 'active', false);
update training_plans set status = 'paused' where id = '3d000000-0000-4000-8000-000000000a02';
update training_plans set assigned_by_coach_id = '3d000000-0000-4000-8000-0000000000b2'
 where id = '3d000000-0000-4000-8000-000000000a01';

insert into plan_weeks (id, plan_id, week_index, phase) values
  ('3d000000-0000-4000-8000-000000000a11', '3d000000-0000-4000-8000-000000000a01', 0, 'base'),
  ('3d000000-0000-4000-8000-000000000a12', '3d000000-0000-4000-8000-000000000a01', 1, 'base'),
  ('3d000000-0000-4000-8000-000000000b11', '3d000000-0000-4000-8000-000000000b01', 0, 'base');

insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, pace_zone, notes, structure) values
  ('3d000000-0000-4000-8000-000000000a21', '3d000000-0000-4000-8000-000000000a11', current_date - 9, 'interval', 8000, 'I',
   '5 x 1 km, 1 hr in all',
   '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"distance_m":1000,"pace_sec_per_km":240,"recovery_duration_s":90,"recovery_pace":"jog"}}'),
  ('3d000000-0000-4000-8000-000000000a22', '3d000000-0000-4000-8000-000000000a11', current_date - 8, 'easy', 5000, 'HR zone 2',
   'Easy. Keep HR under 150. Then strides.', null),
  ('3d000000-0000-4000-8000-000000000a23', '3d000000-0000-4000-8000-000000000a11', current_date - 7, 'easy', 5000, null, null, null),
  ('3d000000-0000-4000-8000-000000000b21', '3d000000-0000-4000-8000-000000000b11', current_date - 9, 'easy', 5000, null, 'B note', null);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, race_name) values
  ('3d000000-0000-4000-8000-000000000a24', '3d000000-0000-4000-8000-000000000a12', current_date + 1, 'race', 10000, 'Puls 10K');

-- Steps stored before the validator (20280307100000) can hold keys it now
-- refuses, a heart-rate target among them; this row stands for one.
alter table plan_workouts disable trigger plan_workouts_check_structure;
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, structure) values
  ('3d000000-0000-4000-8000-000000000a25', '3d000000-0000-4000-8000-000000000a12', current_date + 2, 'tempo', 8000,
   '{"steady":{"distance_m":6000,"pace_sec_per_km":270,"target_hr_max_bpm":165},"target_hr_min_bpm":150}');
alter table plan_workouts enable trigger plan_workouts_check_structure;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  ('3d000000-0000-4000-8000-000000000a31', '3d000000-0000-4000-8000-0000000000a1', now() - interval '200 days', 8100, 2500, 'app', '{"activity_type":"run"}'),
  ('3d000000-0000-4000-8000-000000000a32', '3d000000-0000-4000-8000-0000000000a1', now() - interval '201 days', 5200, 1700, 'garmin', '{"activity_type":"run"}');
update plan_workouts set completed_run_id = '3d000000-0000-4000-8000-000000000a31', completed_at = now()
 where id = '3d000000-0000-4000-8000-000000000a21';
update plan_workouts set completed_run_id = '3d000000-0000-4000-8000-000000000a32', completed_at = now()
 where id = '3d000000-0000-4000-8000-000000000a22';
-- Its run was deleted: completed_at stays, completion does not.
update plan_workouts set completed_run_id = null, manually_completed = false, completed_at = now()
 where id = '3d000000-0000-4000-8000-000000000a23';

-- ── Heart-rate screen ──
select ok(private.mcp_mentions_heart_rate(n), 'heart rate is recognised in: ' || n)
  from unnest(array['Keep HR under 150', 'zone 2 HR', 'Puls unter 150', 'fréquence cardiaque basse', '心拍数150以下', '150bpm cap']) n;
select is_empty(
  $$ select n from unnest(array['1 hr easy', '2hr long run', '2-3 hrs on feet', '1hr15 steady', '5x1 km @ VO2 with 400 m jog.',
                                'Chrono off', 'cardio day', null, '']) n
      where private.mcp_mentions_heart_rate(n) $$,
  'an hour, an interval session and an empty note are not heart rate');

-- pgTAP lives in `extensions`, which the role is not granted; this lasts for
-- the test's own transaction.
grant usage on schema extensions to mcp_connector;
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Plans and workouts ──
select is(
  (select array_agg(name || ':' || status || ':' || written_by order by start_date) from mcp_training_plans()),
  array['A active:active:coach', 'A paused:paused:runner'],
  'the active and paused plans come back with who wrote them, not a completed one or another runner''s');
select isnt((select paused_at from mcp_training_plans() where status = 'paused'), null, 'a paused plan says when it was paused');
select is(
  (select count(*)::int from mcp_plan_workouts(array['3d000000-0000-4000-8000-000000000a01']::uuid[], current_date - 30, current_date + 30)),
  5, 'past and future workouts both come back');
select is(
  (select array_agg(id) from mcp_plan_workouts(array['3d000000-0000-4000-8000-000000000a01']::uuid[], current_date - 30, current_date + 30, true)),
  array['3d000000-0000-4000-8000-000000000a24'::uuid], 'p_race_only returns only races');

-- ── 2. No heart rate ──
create temp view w as
  select * from mcp_plan_workouts(array['3d000000-0000-4000-8000-000000000a01']::uuid[], current_date - 30, current_date + 30);
select is((select notes from w where id = '3d000000-0000-4000-8000-000000000a21'), '5 x 1 km, 1 hr in all', 'a note is returned');
select is((select steps from w where id = '3d000000-0000-4000-8000-000000000a21'),
  '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"rep":{"distance_m":1000,"pace_sec_per_km":240},"recovery":{"duration_s":90,"pace":"jog"}}}'::jsonb,
  'the steps come back as warm-up and repeats with rep and recovery');
select is((select steps from w where id = '3d000000-0000-4000-8000-000000000a25'),
  '{"steady":{"distance_m":6000,"pace_sec_per_km":270}}'::jsonb,
  'steps stored with a heart-rate target come back without it');
select is((select race_name from w where id = '3d000000-0000-4000-8000-000000000a24'), null, 'a race name that names heart rate is withheld');
select ok((select race_name_withheld from w where id = '3d000000-0000-4000-8000-000000000a24'), 'and the row says the race name was withheld');
select is((select notes from w where id = '3d000000-0000-4000-8000-000000000a22'), null, 'a note that names heart rate is withheld whole');
select ok((select notes_withheld from w where id = '3d000000-0000-4000-8000-000000000a22'), 'and the row says the note was withheld');
select is((select pace_zone from w where id = '3d000000-0000-4000-8000-000000000a22'), null, 'a pace zone that names heart rate is withheld');

select throws_ok($$ select name from training_plans $$, '42501', null, 'cannot read a plan name directly');
select throws_ok($$ select pace_zone from plan_workouts $$, '42501', null, 'cannot read a pace zone directly');
select throws_ok($$ select race_name from plan_workouts $$, '42501', null, 'cannot read a race name directly');
select is(
  (select count(*)::int from plan_workouts where id in ('3d000000-0000-4000-8000-000000000a22', '3d000000-0000-4000-8000-000000000a24')),
  2, 'a direct read of the columns left sees the workouts whose pace zone or race name names heart rate');
select is(
  (select array_agg(status::text order by start_date) from training_plans),
  array['completed', 'active', 'paused'], 'and the columns left on a plan still read');

-- ── 3. Completion ──
select is((select (completed, completed_run_id, completed_run_distance_m, completed_by_hidden_run)::text from w where id = '3d000000-0000-4000-8000-000000000a21'),
  '(t,3d000000-0000-4000-8000-000000000a31,8100,f)', 'a completed workout names its run');
select is((select (completed, completed_run_id, completed_run_started_at, completed_run_distance_m, completed_by_hidden_run)::text from w where id = '3d000000-0000-4000-8000-000000000a22'),
  '(t,,,,t)', 'a workout a Garmin run completed is done, with nothing of the run');
select ok(not (select completed from w where id = '3d000000-0000-4000-8000-000000000a23'), 'completed_at alone does not make a workout done');

-- ── 4. Nobody else's ──
select is(
  (select count(*)::int from mcp_plan_workouts(array['3d000000-0000-4000-8000-000000000b01']::uuid[], current_date - 30, current_date + 30)),
  0, 'another runner''s plan id returns nothing');

reset role;
select is(
  (select count(*)::int from pg_policy
    where polname in ('mcp connector reads no plan named for heart rate',
                      'mcp connector reads no workout text naming heart rate')),
  0, 'the two heart-rate row policies are gone');
select is(
  array(select r || ':' || f from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r,
               unnest(array['public.mcp_training_plans()', 'public.mcp_plan_workouts(uuid[], date, date, boolean)']) f
         where has_function_privilege(r, f, 'execute') order by 1),
  array['mcp_connector:public.mcp_plan_workouts(uuid[], date, date, boolean)', 'mcp_connector:public.mcp_training_plans()',
        'service_role:public.mcp_plan_workouts(uuid[], date, date, boolean)', 'service_role:public.mcp_training_plans()'],
  'only mcp_connector and service_role may call the plan reads');

delete from auth.sessions where id = '3d000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
-- refusal: a revoked grant is access control expressed as a lifecycle
select is((select count(*)::int from mcp_training_plans()), 0, 'no plan once the grant is revoked');
-- refusal: a revoked grant is access control expressed as a lifecycle
select is(
  (select count(*)::int from mcp_plan_workouts(array['3d000000-0000-4000-8000-000000000a01']::uuid[], current_date - 30, current_date + 30)),
  0, 'no workout once the grant is revoked');

select * from finish();
rollback;
