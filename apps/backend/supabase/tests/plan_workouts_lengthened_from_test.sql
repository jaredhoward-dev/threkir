-- Pins plan_workouts.lengthened_from_m (20280907110000 and 20280907120000,
-- issue #1753): every path that makes a long run longer for a missed one
-- writes the distance it had, no path does it twice, putting it back or
-- setting the distance by hand clears it, easing it keeps it, the owner's own
-- copies carry it, and the backfill finds the stretches still in force.

begin;
select plan(27);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('ae1ae1ae-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'owner@lfm.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier) values
  ('ae1ae1ae-0000-0000-0000-000000000001', 'LFM Owner', 'pro')
on conflict (id) do update set subscription_tier = 'pro';
insert into user_settings (user_id, prefs) values
  ('ae1ae1ae-0000-0000-0000-000000000001', '{"time_zone":"UTC"}')
on conflict (user_id) do update set prefs = excluded.prefs;

create temp table lfm_day on commit drop as select (now() at time zone 'UTC')::date as t0;
grant select on lfm_day to authenticated;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template)
select 'ae2ae2ae-0000-0000-0000-000000000001', 'ae1ae1ae-0000-0000-0000-000000000001', 'Lengthened', 'distance_half', 21097,
       t0 - 7, t0 + 27, 4, 'active', false
from lfm_day;
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m)
select ('ae3ae3ae-0000-0000-0000-00000000000' || i)::uuid, 'ae2ae2ae-0000-0000-0000-000000000001', i, 'build', 40000
from generate_series(0, 4) i;
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
select ('ae4ae4ae-0000-0000-0000-00000000000' || v.n)::uuid, ('ae3ae3ae-0000-0000-0000-00000000000' || v.w)::uuid,
       t0 + v.off, v.kind::workout_kind, v.m
from lfm_day, (values
  (1, 0, -3, 'long', 30000), (2, 0, -1, 'long', 30000),
  (3, 1, 2, 'easy', 10000), (4, 1, 5, 'long', 20000),
  (5, 2, 8, 'easy', 10000), (6, 2, 12, 'long', 20000),
  (7, 3, 15, 'easy', 10000), (8, 3, 19, 'long', 20000)
) v(n, w, off, kind, m);

create function pg_temp.wid(n int) returns uuid language sql as
$$ select ('ae4ae4ae-0000-0000-0000-00000000000' || n)::uuid $$;
-- "distance<before" of one workout.
create function pg_temp.held(n int) returns text language sql as
$$ select target_distance_m || '<' || coalesce(lengthened_from_m::text, '-') from plan_workouts where id = pg_temp.wid(n) $$;
create function pg_temp.free(n int, m numeric) returns jsonb language sql as
$$ select jsonb_build_array(jsonb_build_object('id', pg_temp.wid(n), 'target_distance_m', m)) $$;
create function pg_temp.line(n int, before_m numeric, after_m numeric) returns jsonb language sql as $$
  select jsonb_build_object('workout_id', id, 'reason', case when kind = 'long' then 'make_up_long' else 'pay_for_make_up' end,
    'before', jsonb_build_object('scheduled_date', scheduled_date, 'kind', kind, 'target_distance_m', before_m),
    'after', jsonb_build_object('scheduled_date', scheduled_date, 'kind', kind, 'target_distance_m', after_m))
  from plan_workouts where id = pg_temp.wid(n) $$;
create function pg_temp.auto(p_key text, p_week int, variadic p_lines jsonb[]) returns uuid language sql as $$
  select apply_plan_adjustment('ae2ae2ae-0000-0000-0000-000000000001', 'missed_long_run', p_week, p_key, to_jsonb(p_lines)) $$;
create temp table lfm_ids (label text primary key, id uuid) on commit drop;
grant select, insert on lfm_ids to authenticated;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ae1ae1ae-0000-0000-0000-000000000001","role":"authenticated"}';

-- ── The free make-up and re-plan ───────────────────────────────────────────
select answer_missed_workouts('ae2ae2ae-0000-0000-0000-000000000001', array[pg_temp.wid(1)], pg_temp.free(4, 23000));
select is(pg_temp.held(4), '23000.00<20000.00', 'the free make-up writes the distance the long run had');

select throws_ok(
  $$ select answer_missed_workouts('ae2ae2ae-0000-0000-0000-000000000001', array[pg_temp.wid(2)], pg_temp.free(4, 26450)) $$,
  '55000', 'apply_workout_adjustments: long run ae4ae4ae-0000-0000-0000-000000000004 was already made longer once',
  'a second miss does not make the same long run longer again');
select is(pg_temp.held(4), '23000.00<20000.00', 'the refusal changes no distance');
select is((select missed_ack_at from plan_workouts where id = pg_temp.wid(2)), null, 'and records no answer');

select throws_ok(
  $$ select pg_temp.auto('k-second', 1, pg_temp.line(4, 23000, 26450), pg_temp.line(3, 10000, 6550)) $$,
  '22023', 'apply_plan_adjustment: long run ae4ae4ae-0000-0000-0000-000000000004 was already made longer once',
  'nor does the plan that adjusts itself');

select lives_ok(
  $$ select apply_workout_adjustments('ae2ae2ae-0000-0000-0000-000000000001', pg_temp.free(4, 23000)) $$,
  'the same distance again is not a second stretch');
select apply_workout_adjustments('ae2ae2ae-0000-0000-0000-000000000001', pg_temp.free(4, 21000));
select is(pg_temp.held(4), '21000.00<20000.00', 'easing the long run keeps what it was');
select apply_workout_adjustments('ae2ae2ae-0000-0000-0000-000000000001', pg_temp.free(3, 11000));
select is(pg_temp.held(3), '11000.00<-', 'only a long run is marked');
update plan_workouts set target_distance_m = 10000 where id = pg_temp.wid(3);

-- ── By hand ────────────────────────────────────────────────────────────────
update plan_workouts set notes = 'flat route' where id = pg_temp.wid(4);
select is(pg_temp.held(4), '21000.00<20000.00', 'an edit that leaves the distance alone keeps it');
update plan_workouts set scheduled_date = scheduled_date - 1 where id = pg_temp.wid(4);
select is(pg_temp.held(4), '21000.00<20000.00', 'so does a move');
update plan_workouts set target_distance_m = 20000 where id = pg_temp.wid(4);
select is(pg_temp.held(4), '20000.00<-', 'a distance set by hand clears it');
select apply_workout_adjustments('ae2ae2ae-0000-0000-0000-000000000001', pg_temp.free(4, 22000));
select is(pg_temp.held(4), '22000.00<20000.00', 'and the long run may be made longer once from there');
update plan_workouts set kind = 'easy' where id = pg_temp.wid(4);
select is(pg_temp.held(4), '22000.00<-', 'a kind set by hand clears it too');

-- ── The plan that adjusts itself ───────────────────────────────────────────
insert into lfm_ids select 'kept', pg_temp.auto('k-kept', 2, pg_temp.line(6, 20000, 23000), pg_temp.line(5, 10000, 7000));
select is(pg_temp.held(6), '23000.00<20000.00', 'an adjustment writes it');
select throws_ok(
  $$ select apply_workout_adjustments('ae2ae2ae-0000-0000-0000-000000000001', pg_temp.free(6, 26450)) $$,
  '55000', 'apply_workout_adjustments: long run ae4ae4ae-0000-0000-0000-000000000006 was already made longer once',
  'the free re-plan does not stretch what an adjustment stretched');
insert into lfm_ids select 'eased', pg_temp.auto('k-eased', 2, pg_temp.line(6, 23000, 21000));
select is(pg_temp.held(6), '21000.00<20000.00', 'an adjustment that eases it keeps it');
select revert_plan_adjustment((select id from lfm_ids where label = 'eased'));
select is(pg_temp.held(6), '23000.00<20000.00', 'putting the ease back keeps it');

insert into lfm_ids select 'back', pg_temp.auto('k-back', 3, pg_temp.line(8, 20000, 23000), pg_temp.line(7, 10000, 7000));
select revert_plan_adjustment((select id from lfm_ids where label = 'back'));
select is(pg_temp.held(8), '20000.00<-', 'putting the stretch back clears it');

-- ── Copies and the connector ───────────────────────────────────────────────
select duplicate_plan_week('ae2ae2ae-0000-0000-0000-000000000001', 2);
select is(
  (select wo.target_distance_m || '<' || wo.lengthened_from_m from plan_workouts wo
   join plan_weeks w on w.id = wo.week_id
   where w.plan_id = 'ae2ae2ae-0000-0000-0000-000000000001' and w.week_index = 3 and wo.kind = 'long'),
  '23000.00<20000.00', 'the copy of a week carries it with the distance');

reset role;
create temp table lfm_img on commit drop as
  select private.plan_workout_image(wo) as img from plan_workouts wo where id = pg_temp.wid(6);
select ok(not private.plan_workout_image(wo) ? 'lengthened_from_m', 'an image without it has no key')
  from plan_workouts wo where id = pg_temp.wid(8);
select private.put_plan_workout(img || '{"target_distance_m": 18000}') from lfm_img;
select is(pg_temp.held(6), '18000.00<-', 'a distance changed through the connector clears it');
select private.put_plan_workout(img) from lfm_img;
select is(pg_temp.held(6), '23000.00<20000.00', 'and undoing that brings it back');

-- ── Backfill ───────────────────────────────────────────────────────────────
-- Workout 6 is as an adjustment left it, 8 was put back, 4 was never the
-- plan's own stretch.
update plan_workouts set lengthened_from_m = null where id = pg_temp.wid(6);
select is(private.backfill_lengthened_from(), 1, 'the backfill finds the one stretch still in force');
select is(pg_temp.held(6), '23000.00<20000.00', 'and writes the distance it had');
select is(pg_temp.held(8), '20000.00<-', 'not one that was put back');
select is(private.backfill_lengthened_from(), 0, 'a second run changes nothing');
update plan_workouts set target_distance_m = 24000 where id = pg_temp.wid(6);
select is(private.backfill_lengthened_from(), 0, 'nor is one the runner changed since marked');

select * from finish();
rollback;
