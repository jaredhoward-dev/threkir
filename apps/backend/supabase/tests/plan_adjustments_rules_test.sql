-- Pins migration 20280731100200 (issue #1753): distances are rounded to two
-- decimal places on the way in, a revert leaves the past, skipped workouts and
-- later edits alone and says how many workouts it put back, a change of day
-- must be a swap, and a day with no distance cannot become a harder session.
-- And 20280907100000: one long run is made longer once, by 15% at most.

begin;
select plan(37);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('ad3ad3ad-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'rules-owner@padj.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier) values
  ('ad3ad3ad-0000-0000-0000-000000000001', 'Rules Owner', 'pro')
on conflict (id) do nothing;
insert into user_settings (user_id, prefs) values
  ('ad3ad3ad-0000-0000-0000-000000000001', '{"time_zone":"UTC"}')
on conflict (user_id) do update set prefs = excluded.prefs;

-- t0 is today in UTC, the runner's saved zone. The plan began a week ago, so
-- week 0 is in the past and week 1 starts today.
create temp table padj_day on commit drop as
  select (now() at time zone 'UTC')::date as t0;
grant select on padj_day to authenticated;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template)
select 'b2adb2ad-0000-0000-0000-000000000001', 'ad3ad3ad-0000-0000-0000-000000000001', 'Rules', 'distance_10k', 10000,
       t0 - 7, t0 + 27, 4, 'active', false, false
from padj_day;

insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('c2adc2ad-0000-0000-0000-000000000000', 'b2adb2ad-0000-0000-0000-000000000001', 0, 'base', 5000),
  ('c2adc2ad-0000-0000-0000-000000000001', 'b2adb2ad-0000-0000-0000-000000000001', 1, 'base', 33817),
  ('c2adc2ad-0000-0000-0000-000000000002', 'b2adb2ad-0000-0000-0000-000000000001', 2, 'build', 18000),
  ('c2adc2ad-0000-0000-0000-000000000003', 'b2adb2ad-0000-0000-0000-000000000001', 3, 'taper', 5000);

-- Week 1 has no row today or on its last day. 4828.03 m is three miles and
-- 4988.97 m is 3.1, as a runner who edits in miles stores them.
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, target_duration_seconds, pace_zone, target_pace_sec_per_km)
select v.id, v.week_id, t0 + v.off, v.kind::workout_kind, v.m, v.secs, v.zone, v.pace
from padj_day, (values
  ('d2add2ad-0000-0000-0000-000000000001'::uuid, 'c2adc2ad-0000-0000-0000-000000000000'::uuid, -3, 'easy', 5000::numeric, null::int, null::text, null::int),
  ('d2add2ad-0000-0000-0000-000000000010'::uuid, 'c2adc2ad-0000-0000-0000-000000000001'::uuid, 1, 'rest', null, null, null, null),
  ('d2add2ad-0000-0000-0000-000000000011'::uuid, 'c2adc2ad-0000-0000-0000-000000000001'::uuid, 2, 'tempo', 8000, 2400, 'T', 300),
  ('d2add2ad-0000-0000-0000-000000000012'::uuid, 'c2adc2ad-0000-0000-0000-000000000001'::uuid, 3, 'easy', 4828.03, null, null, null),
  ('d2add2ad-0000-0000-0000-000000000013'::uuid, 'c2adc2ad-0000-0000-0000-000000000001'::uuid, 4, 'easy', 4988.97, null, null, null),
  ('d2add2ad-0000-0000-0000-000000000014'::uuid, 'c2adc2ad-0000-0000-0000-000000000001'::uuid, 5, 'long', 16000, null, null, null),
  ('d2add2ad-0000-0000-0000-000000000020'::uuid, 'c2adc2ad-0000-0000-0000-000000000002'::uuid, 7, 'easy', 6000, null, 'E', 330),
  ('d2add2ad-0000-0000-0000-000000000021'::uuid, 'c2adc2ad-0000-0000-0000-000000000002'::uuid, 8, 'rest', null, null, null, null),
  ('d2add2ad-0000-0000-0000-000000000022'::uuid, 'c2adc2ad-0000-0000-0000-000000000002'::uuid, 9, 'easy', null, 1800, null, null),
  ('d2add2ad-0000-0000-0000-000000000023'::uuid, 'c2adc2ad-0000-0000-0000-000000000002'::uuid, 10, 'easy', 5000, null, null, null),
  ('d2add2ad-0000-0000-0000-000000000024'::uuid, 'c2adc2ad-0000-0000-0000-000000000002'::uuid, 11, 'interval', 7000, null, 'I', 270)
) as v(id, week_id, off, kind, m, secs, zone, pace);

create function pg_temp.ch(
  p_id text, p_reason text,
  p_off0 int, p_kind0 text, p_m0 numeric,
  p_off1 int, p_kind1 text, p_m1 numeric
) returns jsonb language sql as $$
  select jsonb_build_object(
    'workout_id', 'd2add2ad-0000-0000-0000-0000000000' || p_id,
    'reason', p_reason,
    'before', jsonb_build_object('scheduled_date', t0 + p_off0, 'kind', p_kind0, 'target_distance_m', p_m0),
    'after', jsonb_build_object('scheduled_date', t0 + p_off1, 'kind', p_kind1, 'target_distance_m', p_m1))
  from padj_day;
$$;

-- "day offset:kind:distance:pace" of each named workout, in id order.
create function pg_temp.shape(variadic p_ids text[]) returns text language sql as $$
  select string_agg(
    (wo.scheduled_date - t0)::text || ':' || wo.kind::text || ':' || coalesce(wo.target_distance_m::text, '-')
      || ':' || coalesce(wo.target_pace_sec_per_km::text, '-'),
    ' ' order by wo.id)
  from plan_workouts wo, padj_day
  where wo.id::text = any (select 'd2add2ad-0000-0000-0000-0000000000' || x from unnest(p_ids) x);
$$;

create temp table padj_ids (label text primary key, id uuid) on commit drop;
grant select, insert on padj_ids to authenticated;

select tests.confirm_consent();

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000001","role":"authenticated"}';

-- ── Distances that differ only by floating-point noise ─────────────────────
-- A make-up as a client's arithmetic sends it: the long run takes 1931.25 m,
-- an easy day pays for it, and another easy day comes down. Summed as sent,
-- the after distances are 3e-13 m over the before ones.
insert into padj_ids
select 'float', apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_long_run', 1, 'w1-float',
  jsonb_build_array(
    pg_temp.ch('12', 'reduce_after_gap', 3, 'easy', 4828.0300000000002, 3, 'easy', 4724.8099999999995),
    pg_temp.ch('13', 'pay_for_make_up', 4, 'easy', 4988.97, 4, 'easy', 3057.7200000000003),
    pg_temp.ch('14', 'make_up_long', 5, 'long', 16000, 5, 'long', 17931.25)));

select isnt(
  (select id from padj_ids where label = 'float'),
  null,
  'a proposal that differs from the plan only by float noise is applied'
);
select is(
  pg_temp.shape('12', '13', '14'),
  '3:easy:4724.81:- 4:easy:3057.72:- 5:long:17931.25:-',
  'the workouts hold the distances to two decimal places'
);
select is(
  (select string_agg((c.value->'before'->>'target_distance_m') || '>' || (c.value->'after'->>'target_distance_m'), ' ' order by c.ordinality)
   from plan_adjustments pa, jsonb_array_elements(pa.changes) with ordinality c
   where pa.id = (select id from padj_ids where label = 'float')),
  '4828.03>4724.81 4988.97>3057.72 16000.00>17931.25',
  'and so does the record'
);
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'float')),
  3,
  'reverting it puts all three workouts back'
);
select is(
  pg_temp.shape('12', '13', '14'),
  '3:easy:4828.03:- 4:easy:4988.97:- 5:long:16000.00:-',
  'at their first distances'
);
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'float')),
  0,
  'a second revert puts nothing back'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_long_run', 1, 'w1-more',
       jsonb_build_array(
         pg_temp.ch('13', 'pay_for_make_up', 4, 'easy', 4988.97, 4, 'easy', 3057.73),
         pg_temp.ch('14', 'make_up_long', 5, 'long', 16000, 5, 'long', 17931.25))) $$,
  '22023', 'apply_plan_adjustment: the changes add distance',
  'one centimetre more than the before distances is still refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-stale',
       jsonb_build_array(pg_temp.ch('12', 'reduce_after_gap', 3, 'easy', 4828.04, 3, 'easy', 4000))) $$,
  'PADJ3', 'stale',
  'and a before that is a centimetre off is stale'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_long_run', 1, 'w1-again',
       jsonb_build_array(
         pg_temp.ch('13', 'pay_for_make_up', 4, 'easy', 4988.97, 4, 'easy', 3988.97),
         pg_temp.ch('14', 'make_up_long', 5, 'long', 16000, 5, 'long', 17000))) $$,
  '22023', 'apply_plan_adjustment: long run d2add2ad-0000-0000-0000-000000000014 was already made longer once',
  'a long run made longer for one miss, put back or not, is not made longer for another'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_long_run', 1, 'w1-too-long',
       jsonb_build_array(
         pg_temp.ch('13', 'pay_for_make_up', 4, 'easy', 4988.97, 4, 'easy', 2587.97),
         pg_temp.ch('14', 'make_up_long', 5, 'long', 16000, 5, 'long', 18401))) $$,
  '22023', 'apply_plan_adjustment: long run d2add2ad-0000-0000-0000-000000000014 grows by more than 15%',
  'nor does one grow by more than 15%'
);

-- ── What a proposal may not do ─────────────────────────────────────────────
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-empty-day',
       jsonb_build_array(pg_temp.ch('12', 'move_key_session', 3, 'easy', 4828.03, 0, 'easy', 4828.03))) $$,
  '22023', 'apply_plan_adjustment: workout d2add2ad-0000-0000-0000-000000000012 moves onto a day no other change frees',
  'a move onto a day with no workout is refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-kept-day',
       jsonb_build_array(pg_temp.ch('12', 'move_key_session', 3, 'easy', 4828.03, 4, 'easy', 4828.03))) $$,
  '22023', 'apply_plan_adjustment: workout d2add2ad-0000-0000-0000-000000000012 moves onto a day no other change frees',
  'and so is a move onto a day whose workout stays'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-rest-hard',
       jsonb_build_array(pg_temp.ch('10', 'move_key_session', 1, 'rest', null, 1, 'interval', null))) $$,
  '22023', 'apply_plan_adjustment: workout d2add2ad-0000-0000-0000-000000000010 has no distance to give and cannot become a harder session',
  'a rest day cannot become a session'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_session', 2, 'w2-timed-hard',
       jsonb_build_array(pg_temp.ch('22', 'move_key_session', 9, 'easy', null, 9, 'tempo', null))) $$,
  '22023', 'apply_plan_adjustment: workout d2add2ad-0000-0000-0000-000000000022 has no distance to give and cannot become a harder session',
  'nor can a workout with no distance'
);
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-kind',
       jsonb_build_array(pg_temp.ch('12', 'move_key_session', 3, 'easy', 4828.03, 3, 'sprint', 4828.03))) $$,
  '22023', 'apply_plan_adjustment: a change holds a value that is not an id, a date, a kind or a distance',
  'a kind the plan does not have is refused'
);
select is(
  pg_temp.shape('10', '12', '22'),
  '1:rest:-:- 3:easy:4828.03:- 9:easy:-:-',
  'no refused proposal changed a workout'
);

-- ── A revert keeps targets the adjustment never cleared ────────────────────
-- An easy run and a rest day trade days. The runner then sets a new pace on
-- the run and takes the original week back.
insert into padj_ids
select 'swap', apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_days', 2, 'w2-swap',
  jsonb_build_array(
    pg_temp.ch('20', 'move_key_session', 7, 'easy', 6000, 8, 'easy', 6000),
    pg_temp.ch('21', 'move_key_session', 8, 'rest', null, 7, 'rest', null)));
select is(
  pg_temp.shape('20', '21'),
  '8:easy:6000.00:330 7:rest:-:-',
  'a swap of two days keeps the run''s pace'
);

reset role;
set local "request.jwt.claims" = '';
update plan_workouts set target_pace_sec_per_km = 310 where id = 'd2add2ad-0000-0000-0000-000000000020';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000001","role":"authenticated"}';

select is(
  revert_plan_adjustment((select id from padj_ids where label = 'swap')),
  2,
  'reverting the swap puts both workouts back'
);
select is(
  pg_temp.shape('20', '21'),
  '7:easy:6000.00:310 8:rest:-:-',
  'on their own days, with the pace the runner set since'
);

-- ── A revert leaves a skipped workout alone and restores cleared targets ───
insert into padj_ids
select 'skip', apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_days', 2, 'w2-skip',
  jsonb_build_array(
    pg_temp.ch('23', 'reduce_after_gap', 10, 'easy', 5000, 10, 'easy', 4000),
    pg_temp.ch('24', 'drop_key_session', 11, 'interval', 7000, 11, 'easy', 7000)));
select is(
  pg_temp.shape('23', '24'),
  '10:easy:4000.00:- 11:easy:7000.00:-',
  'a session run easy loses the interval pace'
);

reset role;
set local "request.jwt.claims" = '';
update plan_workouts set skipped_at = now() where id = 'd2add2ad-0000-0000-0000-000000000023';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000001","role":"authenticated"}';

select is(
  revert_plan_adjustment((select id from padj_ids where label = 'skip')),
  1,
  'a revert counts only the workout it could put back'
);
select is(
  pg_temp.shape('23', '24'),
  '10:easy:4000.00:- 11:interval:7000.00:270',
  'the skipped workout stays as it is and the session has its pace again'
);
select is(
  (select pace_zone from plan_workouts where id = 'd2add2ad-0000-0000-0000-000000000024'),
  'I',
  'and its pace zone'
);

-- ── A revert leaves the past alone ─────────────────────────────────────────
-- An adjustment from earlier, as it would read some days on: one workout it
-- shortened is now in the past, and one it moved came from a day that is.
reset role;
set local "request.jwt.claims" = '';
insert into plan_adjustments (id, plan_id, user_id, trigger, week_index, occurrence_key, changes)
select 'e2ade2ad-0000-0000-0000-000000000001', 'b2adb2ad-0000-0000-0000-000000000001',
       'ad3ad3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-earlier',
       jsonb_build_array(
         pg_temp.ch('01', 'reduce_after_gap', -3, 'easy', 6000, -3, 'easy', 5000),
         pg_temp.ch('11', 'move_key_session', -1, 'tempo', 8000, 2, 'tempo', 8000));
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000001","role":"authenticated"}';

select is(
  (select jsonb_array_length(changes) from plan_adjustments where id = 'e2ade2ad-0000-0000-0000-000000000001'),
  2,
  'the runner reads the earlier adjustment'
);
select is(
  revert_plan_adjustment('e2ade2ad-0000-0000-0000-000000000001'),
  0,
  'a revert with only the past to change puts nothing back'
);
select is(
  pg_temp.shape('01', '11'),
  '-3:easy:5000.00:- 2:tempo:8000.00:300',
  'the past workout keeps its distance and the moved one does not return to a past day'
);
select isnt(
  (select reverted_at from plan_adjustments where id = 'e2ade2ad-0000-0000-0000-000000000001'),
  null,
  'and the adjustment is stamped reverted all the same'
);

-- ── What the catalogue promises ────────────────────────────────────────────
reset role;
set local "request.jwt.claims" = '';

select is(
  (select p.prorettype::regtype::text from pg_proc p
   where p.oid = 'public.revert_plan_adjustment(uuid)'::regprocedure),
  'integer',
  'revert_plan_adjustment returns the count as an integer'
);
select is(
  (select count(*)::int from pg_proc p
   where p.oid in ('public.revert_plan_adjustment(uuid)'::regprocedure,
                   'public.apply_plan_adjustment(uuid, text, integer, text, jsonb)'::regprocedure)
     and p.prosecdef
     and exists (select 1 from unnest(p.proconfig) cfg where cfg like 'search\_path=%' and cfg not like '%public%')),
  2,
  'both functions are definers with an empty search path'
);
select ok(
  has_function_privilege('authenticated', 'public.revert_plan_adjustment(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.apply_plan_adjustment(uuid, text, integer, text, jsonb)', 'execute'),
  'a signed-in runner can call both'
);
select ok(
  not has_function_privilege('anon', 'public.revert_plan_adjustment(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.apply_plan_adjustment(uuid, text, integer, text, jsonb)', 'execute'),
  'and anon neither, after the revert was dropped and created again'
);
select is(
  (select count(*)::int from plan_adjustments
   where plan_id = 'b2adb2ad-0000-0000-0000-000000000001' and reverted_at is not null),
  4,
  'all four adjustments are stamped reverted'
);

-- ── The race date moves between the read and the apply ─────────────────────
-- A later race repeats week 1 before week 2, so what was read for day 7 is on
-- day 14. An earlier one then drops the week the workout is in.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000001","role":"authenticated"}';
select change_plan_race_date('b2adb2ad-0000-0000-0000-000000000001', t0 + 27, t0, '{}',
  2, 1, 'c2adc2ad-0000-0000-0000-000000000001') from padj_day;
select is(pg_temp.shape('20'), '14:easy:6000.00:310', 'a later race moves the week the proposal was read from');
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_days', 2, 'w2-race-moved',
       jsonb_build_array(pg_temp.ch('20', 'reduce_after_gap', 7, 'easy', 6000, 7, 'easy', 5000))) $$,
  'PADJ3', 'stale',
  'the proposal read before the race moved is stale'
);
select change_plan_race_date('b2adb2ad-0000-0000-0000-000000000001', t0 + 20, t0,
  array['c2adc2ad-0000-0000-0000-000000000002']::uuid[]) from padj_day;
select throws_ok(
  $$ select apply_plan_adjustment('b2adb2ad-0000-0000-0000-000000000001', 'missed_days', 2, 'w2-race-moved',
       jsonb_build_array(pg_temp.ch('20', 'reduce_after_gap', 14, 'easy', 6000, 14, 'easy', 5000))) $$,
  '22023', 'apply_plan_adjustment: workout d2add2ad-0000-0000-0000-000000000020 is not in the plan',
  'a proposal for a week the earlier race dropped is refused'
);
select is(
  (select count(*)::int from plan_adjustments where occurrence_key = 'w2-race-moved'),
  0,
  'and neither is recorded'
);
select is(
  (select count(*)::int from plan_workouts wo join plan_weeks w on w.id = wo.week_id
   where w.plan_id = 'b2adb2ad-0000-0000-0000-000000000001' and wo.target_distance_m = 5000
     and wo.scheduled_date >= (select t0 from padj_day)),
  0,
  'or written'
);

select * from finish();
rollback;
