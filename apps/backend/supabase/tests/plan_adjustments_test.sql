-- Pins migration 20280731100000 (issue #1753): a Pro runner's client applies
-- an adjustment to their own plan through apply_plan_adjustment, which checks
-- it against the stored plan and records it, and revert_plan_adjustment puts
-- the week back for the owner, Pro or not.

begin;
select plan(45);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('ad1ad1ad-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'adj-owner@padj.local', '', now(), now()),
  ('ad1ad1ad-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'adj-free@padj.local', '', now(), now()),
  ('ad1ad1ad-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'adj-stranger@padj.local', '', now(), now()),
  ('ad1ad1ad-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'adj-coach@padj.local', '', now(), now()),
  ('ad1ad1ad-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'adj-coached@padj.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier) values
  ('ad1ad1ad-0000-0000-0000-000000000001', 'Adjuster', 'pro'),
  ('ad1ad1ad-0000-0000-0000-000000000002', 'Free Runner', 'free'),
  ('ad1ad1ad-0000-0000-0000-000000000003', 'Stranger', 'pro'),
  ('ad1ad1ad-0000-0000-0000-000000000004', 'Adj Coach', 'pro'),
  ('ad1ad1ad-0000-0000-0000-000000000005', 'Coached', 'pro')
on conflict (id) do nothing;
insert into user_settings (user_id, prefs) values
  ('ad1ad1ad-0000-0000-0000-000000000001', '{"time_zone":"UTC"}')
on conflict (user_id) do update set prefs = excluded.prefs;
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values
  ('ad1ad1ad-0000-0000-0000-000000000004', 'ad1ad1ad-0000-0000-0000-000000000005', 'active', 'padj-tok', now());

-- The suite's calendar hangs off one day, a week from now in UTC, so every
-- date it adjusts is in the future whatever day it runs on.
create temp table padj_day on commit drop as
  select ((now() at time zone 'UTC')::date + 7) as d0;
grant select on padj_day to authenticated;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template, assigned_by_coach_id)
select v.id, v.user_id, v.name, 'distance_10k', 10000, d0 + v.start_off, d0 + v.end_off, 4, 'active', false, false, v.coach
from padj_day, (values
  ('b0adb0ad-0000-0000-0000-000000000001'::uuid, 'ad1ad1ad-0000-0000-0000-000000000001'::uuid, 'Adjusting', 0, 20, null::uuid),
  ('b0adb0ad-0000-0000-0000-000000000002'::uuid, 'ad1ad1ad-0000-0000-0000-000000000002'::uuid, 'Free plan', 0, 6, null::uuid),
  ('b0adb0ad-0000-0000-0000-000000000003'::uuid, 'ad1ad1ad-0000-0000-0000-000000000003'::uuid, 'Already running', -10, 10, null::uuid),
  ('b0adb0ad-0000-0000-0000-000000000004'::uuid, 'ad1ad1ad-0000-0000-0000-000000000005'::uuid, 'From a coach', 0, 6, 'ad1ad1ad-0000-0000-0000-000000000004'::uuid)
) as v(id, user_id, name, start_off, end_off, coach);

insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('c0adc0ad-0000-0000-0000-000000000010', 'b0adb0ad-0000-0000-0000-000000000001', 0, 'base', 36000),
  ('c0adc0ad-0000-0000-0000-000000000011', 'b0adb0ad-0000-0000-0000-000000000001', 1, 'build', 24000),
  ('c0adc0ad-0000-0000-0000-000000000012', 'b0adb0ad-0000-0000-0000-000000000001', 2, 'taper', 15000),
  ('c0adc0ad-0000-0000-0000-000000000020', 'b0adb0ad-0000-0000-0000-000000000002', 0, 'base', 6000),
  ('c0adc0ad-0000-0000-0000-000000000030', 'b0adb0ad-0000-0000-0000-000000000003', 0, 'base', 5000),
  ('c0adc0ad-0000-0000-0000-000000000040', 'b0adb0ad-0000-0000-0000-000000000004', 0, 'base', 6000);

insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, target_duration_seconds, pace_zone, target_pace_sec_per_km)
select v.id, v.week_id, d0 + v.off, v.kind::workout_kind, v.m, v.secs, v.zone, v.pace
from padj_day, (values
  ('d0add0ad-0000-0000-0000-000000000001'::uuid, 'c0adc0ad-0000-0000-0000-000000000010'::uuid, 0, 'rest', null::numeric, null::int, null::text, null::int),
  ('d0add0ad-0000-0000-0000-000000000002'::uuid, 'c0adc0ad-0000-0000-0000-000000000010'::uuid, 1, 'tempo', 8000, 2400, 'T', 300),
  ('d0add0ad-0000-0000-0000-000000000003'::uuid, 'c0adc0ad-0000-0000-0000-000000000010'::uuid, 2, 'easy', 6000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000004'::uuid, 'c0adc0ad-0000-0000-0000-000000000010'::uuid, 3, 'rest', null, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000005'::uuid, 'c0adc0ad-0000-0000-0000-000000000010'::uuid, 4, 'easy', 6000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000007'::uuid, 'c0adc0ad-0000-0000-0000-000000000010'::uuid, 6, 'long', 16000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000011'::uuid, 'c0adc0ad-0000-0000-0000-000000000011'::uuid, 7, 'easy', 6000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000017'::uuid, 'c0adc0ad-0000-0000-0000-000000000011'::uuid, 13, 'long', 18000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000021'::uuid, 'c0adc0ad-0000-0000-0000-000000000012'::uuid, 14, 'easy', 5000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000022'::uuid, 'c0adc0ad-0000-0000-0000-000000000020'::uuid, 1, 'easy', 6000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000031'::uuid, 'c0adc0ad-0000-0000-0000-000000000030'::uuid, -9, 'easy', 5000, null, null, null),
  ('d0add0ad-0000-0000-0000-000000000041'::uuid, 'c0adc0ad-0000-0000-0000-000000000040'::uuid, 1, 'easy', 6000, null, null, null)
) as v(id, week_id, off, kind, m, secs, zone, pace);

-- One change as the client sends it: the workout's id suffix, a reason, and
-- day offset, kind and distance before and after.
create function pg_temp.ch(
  p_id text, p_reason text,
  p_off0 int, p_kind0 text, p_m0 numeric,
  p_off1 int, p_kind1 text, p_m1 numeric
) returns jsonb language sql as $$
  select jsonb_build_object(
    'workout_id', 'd0add0ad-0000-0000-0000-0000000000' || p_id,
    'reason', p_reason,
    'before', jsonb_build_object('scheduled_date', d0 + p_off0, 'kind', p_kind0, 'target_distance_m', p_m0),
    'after', jsonb_build_object('scheduled_date', d0 + p_off1, 'kind', p_kind1, 'target_distance_m', p_m1))
  from padj_day;
$$;

create temp table padj_ids (label text primary key, id uuid) on commit drop;
grant select, insert on padj_ids to authenticated;

select tests.confirm_consent();

-- ── Who may apply ──────────────────────────────────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000002","role":"authenticated"}';

select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000002', 'missed_session', 0, 'free-1',
       jsonb_build_array(pg_temp.ch('22', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 5000))) $$,
  'PADJ1', 'pro_required',
  'a free runner is refused with pro_required'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000022'),
  6000::numeric,
  'and their workout is unchanged'
);

set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000003","role":"authenticated"}';
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'stranger-1',
       jsonb_build_array(pg_temp.ch('03', 'reduce_after_gap', 2, 'easy', 6000, 2, 'easy', 5000))) $$,
  '42501', 'apply_plan_adjustment: not the plan owner',
  'a Pro stranger cannot adjust someone else''s plan'
);
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-00000000ffff', 'missed_session', 0, 'nothing-1',
       jsonb_build_array(pg_temp.ch('03', 'reduce_after_gap', 2, 'easy', 6000, 2, 'easy', 5000))) $$,
  '42501', 'apply_plan_adjustment: not the plan owner',
  'a plan that does not exist answers the same way'
);

select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000003', 'missed_session', 0, 'past-1',
       jsonb_build_array(pg_temp.ch('31', 'reduce_after_gap', -9, 'easy', 5000, -9, 'easy', 4000))) $$,
  '22023', 'apply_plan_adjustment: workout d0add0ad-0000-0000-0000-000000000031 is in the past',
  'a workout dated before today is frozen'
);

set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000004","role":"authenticated"}';
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000004', 'missed_session', 0, 'coach-1',
       jsonb_build_array(pg_temp.ch('41', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 5000))) $$,
  '42501', 'apply_plan_adjustment: not the plan owner',
  'the coach who assigned a plan cannot adjust it for the runner'
);

set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000001","role":"authenticated"}';

-- ── What a proposal may hold ───────────────────────────────────────────────
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'stale-1',
       jsonb_build_array(pg_temp.ch('03', 'reduce_after_gap', 2, 'easy', 7000, 2, 'easy', 5000))) $$,
  'PADJ3', 'stale',
  'a before that no longer matches the stored workout is stale'
);
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 2, 'taper-1',
       jsonb_build_array(pg_temp.ch('21', 'reduce_after_gap', 14, 'easy', 5000, 14, 'easy', 4000))) $$,
  '22023', 'apply_plan_adjustment: workout d0add0ad-0000-0000-0000-000000000021 is in a taper or race week',
  'a taper week is never adjusted'
);
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_long_run', 0, 'load-1',
       jsonb_build_array(
         pg_temp.ch('03', 'reduce_after_gap', 2, 'easy', 6000, 2, 'easy', 5000),
         pg_temp.ch('07', 'make_up_long', 6, 'long', 16000, 6, 'long', 17001))) $$,
  '22023', 'apply_plan_adjustment: the changes add distance',
  'changes that sum to more distance are refused'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000003'),
  6000::numeric,
  'and the change ahead of the refused one is not kept'
);
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'week-1',
       jsonb_build_array(pg_temp.ch('05', 'move_key_session', 4, 'easy', 6000, 8, 'easy', 6000))) $$,
  '22023', 'apply_plan_adjustment: workout d0add0ad-0000-0000-0000-000000000005 leaves its plan week',
  'a workout cannot move out of its plan week'
);
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'day-1',
       jsonb_build_array(pg_temp.ch('05', 'move_key_session', 4, 'easy', 6000, 3, 'easy', 6000))) $$,
  '22023', 'apply_plan_adjustment: workout d0add0ad-0000-0000-0000-000000000005 moves onto a day no other change frees',
  'a move onto a day that keeps its row is refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'race-1',
       jsonb_build_array(pg_temp.ch('05', 'move_key_session', 4, 'easy', 6000, 4, 'race', 6000))) $$,
  '22023', 'apply_plan_adjustment: workout d0add0ad-0000-0000-0000-000000000005 is a race',
  'no workout becomes a race'
);
select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'felt_like_it', 0, 'trigger-1',
       jsonb_build_array(pg_temp.ch('03', 'reduce_after_gap', 2, 'easy', 6000, 2, 'easy', 5000))) $$,
  '22023', 'apply_plan_adjustment: unknown trigger',
  'an unknown trigger is refused'
);
select is(
  (select count(*)::int from plan_adjustments where plan_id in (
    'b0adb0ad-0000-0000-0000-000000000001', 'b0adb0ad-0000-0000-0000-000000000002',
    'b0adb0ad-0000-0000-0000-000000000003', 'b0adb0ad-0000-0000-0000-000000000004')),
  0,
  'no refused call recorded anything'
);

-- ── An adjustment that is applied ──────────────────────────────────────────
-- The tempo and Thursday's rest day trade places, the tempo becomes an easy
-- 6 km, and the long run comes down.
insert into padj_ids
select 'first', apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-missed',
  jsonb_build_array(
    pg_temp.ch('02', 'drop_key_session', 1, 'tempo', 8000, 3, 'easy', 6000),
    pg_temp.ch('04', 'move_key_session', 3, 'rest', null, 1, 'rest', null),
    pg_temp.ch('07', 'reduce_after_gap', 6, 'long', 16000, 6, 'long', 14000)));

select isnt((select id from padj_ids where label = 'first'), null, 'applying returns the adjustment''s id');
select results_eq(
  $$ select wo.scheduled_date - d0, wo.kind::text, wo.target_distance_m
     from plan_workouts wo, padj_day
     where wo.id in ('d0add0ad-0000-0000-0000-000000000002', 'd0add0ad-0000-0000-0000-000000000004', 'd0add0ad-0000-0000-0000-000000000007')
     order by wo.id $$,
  $$ values (3, 'easy', 6000::numeric), (1, 'rest', null::numeric), (6, 'long', 14000::numeric) $$,
  'the three workouts read as their after'
);
select results_eq(
  $$ select target_duration_seconds, pace_zone, target_pace_sec_per_km
     from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000002' $$,
  $$ values (null::int, null::text, null::int) $$,
  'a workout whose kind changed loses the old kind''s targets'
);
select results_eq(
  $$ select pa.user_id, pa.trigger, pa.week_index, pa.occurrence_key, jsonb_array_length(pa.changes), pa.reverted_at is null
     from plan_adjustments pa where pa.id = (select id from padj_ids where label = 'first') $$,
  $$ values ('ad1ad1ad-0000-0000-0000-000000000001'::uuid, 'missed_session', 0, 'w0-missed', 3, true) $$,
  'the owner reads the recorded adjustment'
);
select is(
  (select pa.changes->0->'restore'->>'target_pace_sec_per_km' from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'first')),
  '300',
  'the record keeps the targets a revert puts back'
);
select is(
  (select pa.changes->0->'after' from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'first')),
  (select pg_temp.ch('02', 'drop_key_session', 1, 'tempo', 8000, 3, 'easy', 6000)->'after'),
  'and each change as the client sent it'
);

select is(
  apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-missed',
    jsonb_build_array(pg_temp.ch('03', 'reduce_after_gap', 2, 'easy', 6000, 2, 'easy', 1000))),
  (select id from padj_ids where label = 'first'),
  'the same occurrence key returns the first id'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000003'),
  6000::numeric,
  'and the repeat changes nothing'
);
select is(
  (select count(*)::int from plan_adjustments where plan_id = 'b0adb0ad-0000-0000-0000-000000000001'),
  1,
  'one row for the occurrence'
);

select throws_ok(
  $$ insert into plan_adjustments (plan_id, user_id, trigger, week_index, occurrence_key, changes)
     values ('b0adb0ad-0000-0000-0000-000000000001', 'ad1ad1ad-0000-0000-0000-000000000001', 'missed_session', 0, 'direct', '[{}]') $$,
  '42501', null,
  'the owner cannot insert an adjustment directly'
);
select throws_ok(
  $$ update plan_adjustments set reverted_at = now() where plan_id = 'b0adb0ad-0000-0000-0000-000000000001' $$,
  '42501', null,
  'or edit one'
);

set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000003","role":"authenticated"}';
select is_empty(
  $$ select 1 from plan_adjustments where plan_id = 'b0adb0ad-0000-0000-0000-000000000001' $$,
  'a stranger reads no one else''s adjustments'
);
select throws_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'first')),
  '42501', 'revert_plan_adjustment: not the adjustment''s owner',
  'and cannot revert one'
);

-- ── Revert ─────────────────────────────────────────────────────────────────
reset role;
set local "request.jwt.claims" = '';
update user_profiles set subscription_tier = 'free' where id = 'ad1ad1ad-0000-0000-0000-000000000001';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000001","role":"authenticated"}';

select throws_ok(
  $$ select apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-lapsed',
       jsonb_build_array(pg_temp.ch('11', 'reduce_after_gap', 7, 'easy', 6000, 7, 'easy', 5000))) $$,
  'PADJ1', 'pro_required',
  'a runner whose Pro lapsed gets no new adjustment'
);
select lives_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'first')),
  'but still takes the original week back'
);
select results_eq(
  $$ select wo.scheduled_date - d0, wo.kind::text, wo.target_distance_m
     from plan_workouts wo, padj_day
     where wo.id in ('d0add0ad-0000-0000-0000-000000000002', 'd0add0ad-0000-0000-0000-000000000004', 'd0add0ad-0000-0000-0000-000000000007')
     order by wo.id $$,
  $$ values (1, 'tempo', 8000::numeric), (3, 'rest', null::numeric), (6, 'long', 16000::numeric) $$,
  'the three workouts read as their before again'
);
select results_eq(
  $$ select target_duration_seconds, pace_zone, target_pace_sec_per_km
     from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000002' $$,
  $$ values (2400, 'T', 300) $$,
  'with the targets the kind change cleared'
);
select isnt(
  (select reverted_at from plan_adjustments where id = (select id from padj_ids where label = 'first')),
  null,
  'the adjustment is stamped reverted'
);

reset role;
set local "request.jwt.claims" = '';
update plan_workouts set target_distance_m = 9000 where id = 'd0add0ad-0000-0000-0000-000000000002';
update user_profiles set subscription_tier = 'pro' where id = 'ad1ad1ad-0000-0000-0000-000000000001';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000001","role":"authenticated"}';

select lives_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'first')),
  'reverting again is accepted'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000002'),
  9000::numeric,
  'and writes nothing the second time'
);

-- A second adjustment, then the runner changes one of its workouts and
-- finishes another before asking for the original week.
insert into padj_ids
select 'second', apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_days', 1, 'w1-gap',
  jsonb_build_array(
    pg_temp.ch('11', 'reduce_after_gap', 7, 'easy', 6000, 7, 'easy', 5000),
    pg_temp.ch('17', 'reduce_after_gap', 13, 'long', 18000, 13, 'long', 15000),
    pg_temp.ch('05', 'reduce_after_gap', 4, 'easy', 6000, 4, 'easy', 5000)));
select is(
  (select count(*)::int from plan_adjustments where plan_id = 'b0adb0ad-0000-0000-0000-000000000001'),
  2,
  'a new occurrence key records a second adjustment'
);

reset role;
set local "request.jwt.claims" = '';
update plan_workouts set target_distance_m = 5500 where id = 'd0add0ad-0000-0000-0000-000000000011';
update plan_workouts set manually_completed = true, completed_at = now() where id = 'd0add0ad-0000-0000-0000-000000000005';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000001","role":"authenticated"}';

select lives_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'second')),
  'a revert goes through when some workouts moved on'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000017'),
  18000::numeric,
  'the untouched workout is put back'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000011'),
  5500::numeric,
  'the workout the runner changed since keeps their change'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd0add0ad-0000-0000-0000-000000000005'),
  5000::numeric,
  'and a completed workout keeps what was run'
);

-- A swap, then the rest day that took the tempo's old day becomes a run, so it
-- no longer reads as the adjustment left it and stays where it is. Putting the
-- tempo back on that day would double it up, so the dates are left alone.
insert into padj_ids
select 'third', apply_plan_adjustment('b0adb0ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-swap',
  jsonb_build_array(
    pg_temp.ch('02', 'move_key_session', 1, 'tempo', 9000, 3, 'tempo', 9000),
    pg_temp.ch('04', 'move_key_session', 3, 'rest', null, 1, 'rest', null)));

reset role;
set local "request.jwt.claims" = '';
update plan_workouts set kind = 'easy', target_distance_m = 3000 where id = 'd0add0ad-0000-0000-0000-000000000004';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad1ad1ad-0000-0000-0000-000000000001","role":"authenticated"}';

select lives_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'third')),
  'a revert whose dates would collide still goes through'
);
select results_eq(
  $$ select wo.scheduled_date - d0 from plan_workouts wo, padj_day
     where wo.id in ('d0add0ad-0000-0000-0000-000000000002', 'd0add0ad-0000-0000-0000-000000000004')
     order by wo.id $$,
  $$ values (3), (1) $$,
  'and leaves both workouts on the days they have'
);
select isnt(
  (select reverted_at from plan_adjustments where id = (select id from padj_ids where label = 'third')),
  null,
  'the adjustment is still stamped reverted'
);

reset role;
select is(
  (select array_agg(privilege_type::text order by privilege_type::text)
   from information_schema.role_table_grants
   where table_schema = 'public' and table_name = 'plan_adjustments' and grantee = 'authenticated'),
  array['SELECT'],
  'authenticated holds SELECT on plan_adjustments and nothing else'
);
select ok(
  not has_function_privilege('anon', 'public.apply_plan_adjustment(uuid, text, integer, text, jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.revert_plan_adjustment(uuid)', 'execute'),
  'anon can call neither function'
);

select * from finish();
rollback;
