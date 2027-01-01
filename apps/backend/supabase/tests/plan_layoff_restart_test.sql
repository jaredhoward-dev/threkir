-- Pins migration 20280807100000 (issue #1753, decisions § 3667): a layoff of
-- 28 local days or more still eases the first week however the plan was
-- started again, a shorter pause is forgotten, a layoff trained through since is
-- spent, and an ease already applied is put back when the plan is started over,
-- but for workouts changed since, so it never lands twice.
--
-- One runner with one plan per case, in UTC. The plan began 42 days ago and
-- has two easy runs of 6 km ahead, so moving it by 42 starts it over today.

begin;
select plan(85);

create function pg_temp.runner(p_n int) returns uuid language sql immutable as $$
  select ('ad7ad7ad-0000-0000-0000-0000000001' || lpad(p_n::text, 2, '0'))::uuid;
$$;
create function pg_temp.the_plan(p_n int) returns uuid language sql immutable as $$
  select ('b7adb7ad-0000-0000-0000-0000000000' || lpad(p_n::text, 2, '0'))::uuid;
$$;
create function pg_temp.the_week(p_n int) returns uuid language sql immutable as $$
  select ('c7adc7ad-0000-0000-0000-0000000000' || lpad(p_n::text, 2, '0'))::uuid;
$$;
create function pg_temp.workout(p_n int, p_w int) returns uuid language sql immutable as $$
  select ('d7add7ad-0000-0000-0000-00000000' || lpad(p_n::text, 2, '0') || lpad(p_w::text, 2, '0'))::uuid;
$$;
create function pg_temp.today() returns date language sql stable as $$
  select (now() at time zone 'UTC')::date;
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.runner(n), 'authenticated', 'authenticated', 'plr-' || n || '@plr.local', '', now(), now()
from generate_series(1, 39) n
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier)
select pg_temp.runner(n), 'Plr', 'pro' from generate_series(1, 39) n
on conflict (id) do nothing;

-- p_kept: how many days the break they answered "Keep the plan as it is" ran,
-- up to p_kept_ago days ago.
create function pg_temp.settings(p_n int, p_kept int, p_kept_ago int) returns void language sql as $$
  insert into user_settings (user_id, prefs)
  values (pg_temp.runner(p_n), jsonb_build_object('time_zone', 'UTC') || case when p_kept is null then '{}'::jsonb
    else jsonb_build_object('plan_break_dismissed', jsonb_build_object(
      'plan_id', pg_temp.the_plan(p_n), 'answer', 'kept',
      'from', to_char(pg_temp.today() - p_kept_ago - p_kept, 'YYYY-MM-DD'),
      'until', to_char(pg_temp.today() - p_kept_ago, 'YYYY-MM-DD'))) end)
  on conflict (user_id) do update set prefs = excluded.prefs;
$$;

create temp table plr_case (
  n int primary key, status text, pause_days int, pause_ago int, kept_days int, kept_ago int
) on commit drop;
insert into plr_case values
  (1, 'active', 28, 0, null, null),
  (2, 'active', 27, 0, null, null),
  (3, 'abandoned', null, null, 28, 10),
  (4, 'abandoned', null, null, 27, 10),
  (5, 'abandoned', 28, 10, null, null),
  (6, 'abandoned', 27, 10, null, null),
  (7, 'abandoned', 28, 10, null, null),
  (8, 'abandoned', 28, 10, null, null),
  (9, 'active', 28, 0, null, null),
  (10, 'active', 28, 0, null, null),
  (11, 'active', null, null, 10, 0),
  (12, 'active', 28, 0, null, null),
  (13, 'active', 12, 0, null, null),
  (14, 'paused', 28, 0, null, null),
  (15, 'paused', 27, 0, null, null),
  (16, 'active', null, null, 28, 3),
  (17, 'active', 28, 0, null, null),
  (18, 'active', 28, 0, 30, 0),
  (19, 'active', 15, 0, 10, 20),
  (20, 'abandoned', null, null, null, null),
  (21, 'active', 28, 0, null, null),
  (22, 'active', 28, 0, null, null),
  (23, 'active', 30, 150, null, null),
  (24, 'active', 28, 9, null, null),
  (25, 'active', 28, 3, null, null),
  (26, 'active', 28, 20, null, null),
  (27, 'active', 30, 150, null, null),
  (28, 'active', 28, 0, null, null),
  (29, 'active', 28, 0, null, null),
  (30, 'active', null, null, 30, 0),
  (31, 'abandoned', 28, 0, null, null),
  (32, 'active', 28, 9, null, null),
  (33, 'active', 28, 9, null, null),
  (34, 'active', 28, 0, null, null),
  (35, 'active', 28, 0, null, null),
  (36, 'active', 28, 0, null, null),
  (37, 'active', 28, 0, null, null),
  (38, 'active', 28, 0, null, null),
  (39, 'active', 28, 0, null, null);

select pg_temp.settings(n, kept_days, kept_ago) from plr_case;
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status,
                            paused_at, last_pause_started_at, last_pause_ended_at)
select pg_temp.the_plan(n), pg_temp.runner(n), 'Plan ' || n, 'distance_10k', 10000,
       pg_temp.today() - 42, pg_temp.today() + 20, 4, c.status,
       case when c.status = 'paused' then now() - make_interval(days => pause_days) end,
       case when c.status <> 'paused' then now() - make_interval(days => pause_days + pause_ago) end,
       case when c.status <> 'paused' then now() - make_interval(days => pause_ago) end
from plr_case c;
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m)
select pg_temp.the_week(n), pg_temp.the_plan(n), 6, 'build', 12000 from plr_case;
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, target_duration_seconds)
select pg_temp.workout(n, w), pg_temp.the_week(n), pg_temp.today() + w, 'easy', 6000, 2400
from plr_case, generate_series(1, 2) w;

create function pg_temp.act_as(p_n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.runner(p_n), 'role', 'authenticated')::text, true);
$$;
-- Eases both runs of the plan to 3 km, as the engine does after a layoff.
create function pg_temp.ease(p_n int) returns uuid language plpgsql as $$
begin
  perform pg_temp.act_as(p_n);
  return public.apply_plan_adjustment(pg_temp.the_plan(p_n), 'pause_return', 6,
    'pause_return:' || pg_temp.the_plan(p_n) || ':w6', (
      select jsonb_agg(jsonb_build_object(
        'workout_id', wo.id, 'reason', 'ramp_after_pause',
        'before', jsonb_build_object('scheduled_date', wo.scheduled_date, 'kind', wo.kind, 'target_distance_m', wo.target_distance_m),
        'after', jsonb_build_object('scheduled_date', wo.scheduled_date, 'kind', wo.kind, 'target_distance_m', 3000)) order by wo.id)
      from public.plan_workouts wo where wo.week_id = pg_temp.the_week(p_n)));
end;
$$;
create function pg_temp.metres(p_n int) returns numeric[] language sql as $$
  select array_agg(target_distance_m::numeric order by id) from public.plan_workouts where week_id = pg_temp.the_week(p_n);
$$;
create function pg_temp.last_pause(p_n int) returns timestamptz[] language sql as $$
  select array[last_pause_started_at, last_pause_ended_at] from public.training_plans where id = pg_temp.the_plan(p_n);
$$;

select tests.confirm_consent();

-- ── Shift dates ────────────────────────────────────────────────────────────
select pg_temp.act_as(1);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(1), 42); end $$;
reset role;
select is((select start_date from training_plans where id = pg_temp.the_plan(1)), pg_temp.today(), 'the plan starts over today');
select is(pg_temp.last_pause(1), array[now() - interval '28 days', now()], 'a pause of 28 days is kept by the new start');

select pg_temp.act_as(2);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(2), 42); end $$;
reset role;
select is(pg_temp.last_pause(2), array[null, null]::timestamptz[], 'a pause of 27 days is forgotten');

-- Two pauses: the plan moves past the kept break and not past the resume.
select pg_temp.act_as(19);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(19), 32); end $$;
reset role;
select is(pg_temp.last_pause(19), array[now() - interval '15 days', now()],
  'a short pause that ended after the new start is still an ordinary return');

-- ── Made active again ──────────────────────────────────────────────────────
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
insert into runs (id, user_id, started_at, duration_s, distance_m, source, activity_type)
select gen_random_uuid(), pg_temp.runner(n), now() - make_interval(days => d), 1800, 5000, 'app', kind
from (values (7, 'run'), (8, 'cycle')) as v(n, kind), unnest(array[1, 3, 5, 7]) d;

update training_plans set status = 'active'
where id in (select pg_temp.the_plan(n) from generate_series(3, 8) n) or id = pg_temp.the_plan(20);
select is(pg_temp.last_pause(3),
  array[(pg_temp.today() - 38 + time '12:00') at time zone 'UTC', now()],
  'a kept break of 28 days counts as ending the day the plan is active again');
select is(pg_temp.last_pause(4), array[null, null]::timestamptz[], 'a kept break of 27 days does not');
select is(pg_temp.last_pause(5), array[now() - interval '38 days', now()],
  'a pause of 28 days counts as ending the day the plan is active again');
select is(pg_temp.last_pause(6), array[null, null]::timestamptz[], 'a pause of 27 days does not');
select is(pg_temp.last_pause(7), array[null, null]::timestamptz[],
  'nor does a layoff whose runner has run on four days over a week since');
select is(pg_temp.last_pause(8), array[now() - interval '38 days', now()], 'four rides are not running again');
select is(pg_temp.last_pause(20), array[null, null]::timestamptz[], 'a plan with no pause gets none');

-- ── Running again: the edges ───────────────────────────────────────────────
delete from runs where user_id = pg_temp.runner(7);
create function pg_temp.back(p_days int[], p_type text, p_since int default 60) returns boolean language plpgsql as $$
declare
  v boolean;
begin
  insert into public.runs (id, user_id, started_at, duration_s, distance_m, source, activity_type)
  select gen_random_uuid(), pg_temp.runner(7), now() - make_interval(days => d), 1800, 5000, 'app', p_type
  from unnest(p_days) d;
  v := private.running_again(pg_temp.runner(7), now() - make_interval(days => p_since));
  delete from public.runs where user_id = pg_temp.runner(7);
  return v;
end;
$$;
select ok(pg_temp.back('{1,3,5,7}', 'stroller'), 'stroller runs are runs');
select ok(not pg_temp.back('{1,3,5,6}', 'run'), 'four days inside a week are not enough');
select ok(not pg_temp.back('{1,5,9}', 'run'), 'nor are three days');
select ok(not pg_temp.back('{1,5,9,9}', 'run'), 'two runs on one day are one day');
select ok(pg_temp.back('{26,27,28,1}', 'run'), 'a run 27 days after the first is in its 28 days');
select ok(not pg_temp.back('{27,28,29,1}', 'run'), 'one 28 days after it is not');
select ok(not pg_temp.back('{0,1,5,9}', 'run'), 'a run today is part of the new start');
select ok(not pg_temp.back('{21,22,23,1}', 'run', 20), 'runs before the pause do not count');
select ok(pg_temp.back('{48,49,50,57}', 'run'), 'a month of running long ago counts for good');
select ok(pg_temp.back('{23,30,40,50}', 'run'), 'four days in 28 count in any window');
select ok(not pg_temp.back('{22,30,40,50}', 'run'), 'four in 29 do not');

-- ── Once only ──────────────────────────────────────────────────────────────
select pg_temp.ease(n) from unnest(array[9, 10, 11, 12, 13, 17, 18]) n;
select is(pg_temp.metres(9), array[3000, 3000]::numeric[], 'the week back is halved');

select pg_temp.act_as(9);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(9), 42); end $$;
reset role;
select is(pg_temp.metres(9), array[6000, 6000]::numeric[], 'starting over puts the original week back');
select is((select array_agg(target_duration_seconds) from plan_workouts where week_id = pg_temp.the_week(9)),
  array[2400, 2400], 'with its times');
select is((select restored_count from plan_adjustments where plan_id = pg_temp.the_plan(9)), 2, 'and counts what went back');
select isnt(pg_temp.ease(9), null, 'the new start can then be eased');
select is(pg_temp.metres(9), array[3000, 3000]::numeric[], 'from the original week, so never twice');
select is((select count(*)::int from plan_adjustments where plan_id = pg_temp.the_plan(9) and reverted_at is null), 1,
  'one ease stands');
select is(pg_temp.ease(9), (select id from plan_adjustments where plan_id = pg_temp.the_plan(9) and reverted_at is null),
  'and asking again answers with it');

-- The runner put the week back: that answer stands.
select pg_temp.act_as(10);
select is(revert_plan_adjustment((select id from plan_adjustments where plan_id = pg_temp.the_plan(10))), 2,
  'the runner keeps the original week');
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(10), 42); end $$;
reset role;
select is((select occurrence_key from plan_adjustments where plan_id = pg_temp.the_plan(10)),
  'pause_return:' || pg_temp.the_plan(10) || ':w6', 'a start over does not ask about that week again');

-- A short kept break stores nothing on the plan; its ease goes back all the same.
select pg_temp.act_as(11);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(11), 42); end $$;
reset role;
select is(pg_temp.metres(11), array[6000, 6000]::numeric[], 'the ease of a short kept break is put back too');

update plan_workouts set manually_completed = true, completed_at = now() where id = pg_temp.workout(12, 1);
select pg_temp.act_as(12);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(12), 42); end $$;
reset role;
select is(pg_temp.metres(12), array[3000, 6000]::numeric[], 'a run already done keeps its distance');
select is((select restored_count from plan_adjustments where plan_id = pg_temp.the_plan(12)), 1, 'and is not counted');

select pg_temp.act_as(13);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(13), 3); end $$;
reset role;
select is(pg_temp.metres(13), array[3000, 3000]::numeric[], 'moving a plan that stays under way leaves its eased week');
select is(pg_temp.last_pause(13), array[now() - interval '12 days', now()], 'and its pause');

-- Both sources at once.
select pg_temp.act_as(18);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(18), 42); end $$;
reset role;
select is(pg_temp.metres(18), array[6000, 6000]::numeric[], 'a pause and a kept break together put back one ease');

-- ── Restart ────────────────────────────────────────────────────────────────
create temp table plr_new (n int primary key, id uuid) on commit drop;
do $$
declare
  v int;
begin
  foreach v in array array[14, 15, 16, 17] loop
    perform pg_temp.act_as(v);
    insert into plr_new values (v, restart_training_plan(pg_temp.the_plan(v), pg_temp.today() + 7));
  end loop;
end;
$$;
create function pg_temp.new_pause(p_n int) returns timestamptz[] language sql as $$
  select array[last_pause_started_at, last_pause_ended_at]
  from public.training_plans where id = (select id from plr_new where n = p_n);
$$;
select is(pg_temp.new_pause(14), array[now() - interval '28 days', now()], 'a plan paused 28 days ago restarts as a return');
select is(pg_temp.new_pause(15), array[null, null]::timestamptz[], 'one paused 27 days ago does not');
select is(pg_temp.new_pause(16),
  array[(pg_temp.today() - 31 + time '12:00') at time zone 'UTC', (pg_temp.today() - 3 + time '12:00') at time zone 'UTC'],
  'a kept break of 28 days goes with the new plan');
select is(pg_temp.new_pause(17), array[now() - interval '28 days', now()], 'and so does a pause already resumed from');
select is(
  (select array_agg(wo.target_distance_m::numeric) from plan_workouts wo join plan_weeks w on w.id = wo.week_id
   where w.plan_id = (select id from plr_new where n = 17)),
  array[6000, 6000]::numeric[], 'the copy holds the week as it was before the ease');
select is(pg_temp.metres(17), array[3000, 3000]::numeric[], 'and the plan it replaces is left as it was');

-- ── A workout changed since is left to whoever changed it ──────────────────
select pg_temp.ease(n) from unnest(array[21, 22, 28, 29]) n;
update plan_workouts set target_distance_m = 8000 where id in (pg_temp.workout(21, 1), pg_temp.workout(28, 1));
update plan_workouts set structure = '{"steady": {"distance_m": 3000}}'::jsonb where id in (pg_temp.workout(22, 1), pg_temp.workout(29, 1));
update plan_workouts set target_duration_seconds = 900 where id in (pg_temp.workout(22, 2), pg_temp.workout(29, 2));
select pg_temp.act_as(21);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(21), 42); end $$;
reset role;
select is(pg_temp.metres(21), array[8000, 6000]::numeric[], 'a distance the runner set stays, the other run goes back');
set local role authenticated;
select is((select eased_workout_ids from plan_return_state(pg_temp.the_plan(21))), array[pg_temp.workout(21, 1)],
  'and only their run is named as eased for this layoff');
reset role;
select isnt(pg_temp.ease(21), null, 'an app that asks to ease both is answered');
select is(pg_temp.metres(21), array[8000, 3000]::numeric[], 'by easing the other run only');
select is(
  (select array_agg(e.value ->> 'workout_id') from plan_adjustments pa, jsonb_array_elements(pa.changes) e
   where pa.plan_id = pg_temp.the_plan(21) and pa.reverted_at is null),
  array[pg_temp.workout(21, 2)::text], 'which is all the change says');

select pg_temp.ease(34);
update plan_workouts set target_distance_m = 8000 where week_id = pg_temp.the_week(34);
select pg_temp.act_as(34);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(34), 42); end $$;
reset role;
select isnt(pg_temp.ease(34), null, 'with nothing left to ease it is answered too');
select is(pg_temp.metres(34), array[8000, 8000]::numeric[], 'and nothing changes');
select is(
  (select array[(pa.reverted_at is not null)::text, pa.restored_count::text, (pa.created_at = tp.created_at)::text]
   from plan_adjustments pa join training_plans tp on tp.id = pa.plan_id
   where pa.plan_id = pg_temp.the_plan(34) and pa.occurrence_key = 'pause_return:' || pg_temp.the_plan(34) || ':w6'),
  array['true', '0', 'true'], 'the week is settled, so other adjustments get their turn');
select is(pg_temp.ease(34), (select id from plan_adjustments where plan_id = pg_temp.the_plan(34) and occurrence_key like '%:w6'),
  'and asking again answers with the settled one');
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(34), 1); end $$;
reset role;
select is((select count(*)::int from plan_adjustments where plan_id = pg_temp.the_plan(34) and occurrence_key like '%:w6'), 0,
  'starting over frees a settled week for the next layoff');

select pg_temp.act_as(22);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(22), 42); end $$;
reset role;
select is(
  (select array_agg(array[target_distance_m::text, coalesce(target_duration_seconds::text, '-'), coalesce(structure #>> '{steady,distance_m}', '-')] order by id)
   from plan_workouts where week_id = pg_temp.the_week(22)),
  array[array['3000.00', '-', '3000'], array['3000.00', '900', '-']],
  'steps or a time added at the same distance are not replaced');
select is((select restored_count from plan_adjustments where plan_id = pg_temp.the_plan(22)), 0, 'and nothing is counted as put back');

create temp table plr_edit (n int primary key, id uuid) on commit drop;
grant select on plr_edit to authenticated;
select pg_temp.act_as(28);
insert into plr_edit values (28, restart_training_plan(pg_temp.the_plan(28), pg_temp.today() + 7));
select is(
  (select array_agg(wo.target_distance_m::numeric order by wo.scheduled_date) from plan_workouts wo join plan_weeks w on w.id = wo.week_id
   where w.plan_id = (select id from plr_edit where n = 28)),
  array[8000, 6000]::numeric[], 'a restart copies the runner''s distance and the original of the other run');
set local role authenticated;
select is(
  (select array_agg(wo.target_distance_m::numeric) from plan_return_state((select id from plr_edit where n = 28)) st, plan_workouts wo
   where wo.id = any (st.eased_workout_ids)),
  array[8000]::numeric[], 'and the copy names theirs as eased for this layoff');
reset role;
select pg_temp.act_as(29);
insert into plr_edit values (29, restart_training_plan(pg_temp.the_plan(29), pg_temp.today() + 7));
select is(
  (select array_agg(array[wo.target_distance_m::text, coalesce(wo.target_duration_seconds::text, '-'), coalesce(wo.structure #>> '{steady,distance_m}', '-')] order by wo.scheduled_date)
   from plan_workouts wo join plan_weeks w on w.id = wo.week_id where w.plan_id = (select id from plr_edit where n = 29)),
  array[array['3000.00', '-', '3000'], array['3000.00', '900', '-']],
  'a restart copies added steps and times as they are');

-- ── A layoff already trained through ───────────────────────────────────────
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
insert into runs (id, user_id, started_at, duration_s, distance_m, source, activity_type)
select gen_random_uuid(), pg_temp.runner(n), now() - make_interval(days => d), 1800, 5000, 'app', 'run'
from unnest(array[23, 27]) n, generate_series(21, 140, 3) d;
select pg_temp.act_as(23);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(23), 42); end $$;
reset role;
select is(pg_temp.last_pause(23), array[null, null]::timestamptz[],
  'months of running and three quiet weeks: the old layoff is spent');
select pg_temp.act_as(27);
insert into plr_edit values (27, restart_training_plan(pg_temp.the_plan(27), pg_temp.today() + 7));
select is((select last_pause_ended_at from training_plans where id = (select id from plr_edit where n = 27)), null::timestamptz,
  'and a restart does not carry it');

-- The eased week was run (24), or it was not (32).
select pg_temp.ease(n) from unnest(array[24, 32]) n;
update plan_workouts set scheduled_date = scheduled_date - 7 where week_id in (pg_temp.the_week(24), pg_temp.the_week(32));
update plan_workouts set manually_completed = true, completed_at = now() where id = pg_temp.workout(24, 1);
update training_plans set start_date = pg_temp.today() where id in (pg_temp.the_plan(24), pg_temp.the_plan(32));
select is(pg_temp.last_pause(24), array[null, null]::timestamptz[], 'an eased week with half its runs done spends the layoff');
select isnt(pg_temp.last_pause(32), array[null, null]::timestamptz[], 'one with none done does not');

-- Two of three run, then Shift dates: judged on the days before the move.
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
values (pg_temp.workout(33, 3), pg_temp.the_week(33), pg_temp.today() + 3, 'easy', 6000);
select pg_temp.ease(33);
update plan_workouts set scheduled_date = scheduled_date - 7 where week_id = pg_temp.the_week(33);
update plan_workouts set manually_completed = true, completed_at = now() where id in (pg_temp.workout(33, 1), pg_temp.workout(33, 2));
select pg_temp.act_as(33);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(33), 42); end $$;
reset role;
select is(pg_temp.last_pause(33), array[null, null]::timestamptz[], 'an eased week two thirds run is behind them when the dates move');
select is((select array_agg(scheduled_date order by id) from plan_workouts where week_id = pg_temp.the_week(33)),
  array[pg_temp.today() + 36, pg_temp.today() + 37, pg_temp.today() + 38], 'and every run moves with the plan');

-- Running again after the new start was chosen, before it begins.
update training_plans set start_date = pg_temp.today() - 1 where id = pg_temp.the_plan(26);
select pg_temp.act_as(26);
set local role authenticated;
select is((select spent from plan_return_state(pg_temp.the_plan(26))), false, 'a layoff not yet trained through is not spent');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
insert into runs (id, user_id, started_at, duration_s, distance_m, source, activity_type)
select gen_random_uuid(), pg_temp.runner(26), now() - make_interval(days => d), 1800, 5000, 'app', 'run'
from unnest(array[1, 3, 5, 7]) d;
select pg_temp.act_as(26);
set local role authenticated;
select is((select spent from plan_return_state(pg_temp.the_plan(26))), true, 'four days of running spend it');
select throws_ok($$ select * from plan_return_state(pg_temp.the_plan(25)) $$, '42501', null, 'another runner''s plan is refused');
reset role;

-- The kept break of a plan started over is stored on the plan, for the clients' one source.
select pg_temp.act_as(30);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(30), 42); end $$;
reset role;
select is(pg_temp.last_pause(30),
  array[(pg_temp.today() - 30 + time '12:00') at time zone 'UTC', (pg_temp.today() + time '12:00') at time zone 'UTC'],
  'a long kept break is stored when the plan starts over');

-- ── Ended and made active again inside the return week ─────────────────────
select pg_temp.ease(25);
update training_plans set status = 'abandoned' where id = pg_temp.the_plan(25);
update training_plans set status = 'active' where id = pg_temp.the_plan(25);
select is(pg_temp.last_pause(25), array[now() - interval '31 days', now() - interval '3 days'],
  'the return week keeps the days it had');
select is(pg_temp.metres(25), array[3000, 3000]::numeric[], 'and the runs already eased stay eased');
select is((select occurrence_key from plan_adjustments where plan_id = pg_temp.the_plan(25)),
  'pause_return:' || pg_temp.the_plan(25) || ':w6', 'under the same key, so they are not eased again');
update training_plans set status = 'active' where id = pg_temp.the_plan(31);
select is(pg_temp.last_pause(31), array[now() - interval '28 days', now()], 'nor does it move before anything was eased');

-- ── Keep the original week ─────────────────────────────────────────────────
select pg_temp.act_as(29);
select is(revert_plan_adjustment((select id from plan_adjustments where plan_id = pg_temp.the_plan(29))), 0,
  'steps and a time added since are not replaced by the runner''s own put back either');

-- ── Eased key sessions (20280816100000) ────────────────────────────────────
-- The tempo holds half of its steady part at 3 km; the intervals do not fit
-- and become an easy run.
update plan_workouts set kind = 'tempo', pace_zone = 'T', target_pace_sec_per_km = 300,
  structure = '{"steady":{"distance_m":6000,"pace_sec_per_km":300}}'
 where id in (select pg_temp.workout(n, 1) from generate_series(35, 37) n);
update plan_workouts set kind = 'interval', pace_zone = 'I', target_pace_sec_per_km = 270, target_rpe_min = 8, target_rpe_max = 9,
  structure = '{"warmup":{"distance_m":1000,"pace":"easy"},"repeats":{"count":4,"distance_m":800,"pace_sec_per_km":270,"recovery_distance_m":200,"recovery_pace":"jog"},"cooldown":{"distance_m":1000,"pace":"easy"}}'
 where id in (select pg_temp.workout(n, 2) from generate_series(35, 37) n);
create function pg_temp.sessions(p_plan uuid) returns text language sql as $$
  select string_agg(concat_ws(' ', wo.kind, wo.target_distance_m::int, coalesce(wo.target_duration_seconds::text, '-'),
    coalesce(wo.pace_zone, '-'), coalesce(wo.target_pace_sec_per_km::text, '-'), coalesce(wo.target_rpe_min::text, '-'),
    coalesce(wo.structure->'steady'->>'distance_m', wo.structure->'repeats'->>'count', '-')), ', ' order by wo.scheduled_date)
  from public.plan_workouts wo join public.plan_weeks w on w.id = wo.week_id where w.plan_id = p_plan;
$$;
select pg_temp.ease(n) from generate_series(35, 37) n;
select is(pg_temp.sessions(pg_temp.the_plan(35)), 'tempo 3000 - T 300 - 3000, easy 3000 - - - - -',
  'an eased tempo keeps its steps and intervals too long for the day become an easy run');

select pg_temp.act_as(35);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(35), 42); end $$;
reset role;
select is(pg_temp.sessions(pg_temp.the_plan(35)), 'tempo 6000 2400 T 300 - 6000, interval 6000 2400 I 270 8 4',
  'starting over puts both sessions back whole');
select is((select restored_count from plan_adjustments where plan_id = pg_temp.the_plan(35)), 2, 'and counts both');

select pg_temp.act_as(36);
insert into plr_edit values (36, restart_training_plan(pg_temp.the_plan(36), pg_temp.today() + 7));
select is(pg_temp.sessions((select id from plr_edit where n = 36)),
  'tempo 6000 2400 T 300 - 6000, interval 6000 2400 I 270 8 4', 'a restarted plan copies both sessions whole');

update plan_workouts set structure = '{"steady":{"distance_m":3000,"pace_sec_per_km":330}}' where id = pg_temp.workout(37, 1);
update plan_workouts set target_pace_sec_per_km = 360 where id = pg_temp.workout(37, 2);
select pg_temp.act_as(37);
set local role authenticated;
do $$ begin perform shift_training_plan(pg_temp.the_plan(37), 42); end $$;
reset role;
select is(pg_temp.sessions(pg_temp.the_plan(37)), 'tempo 3000 - T 300 - 3000, easy 3000 - - 360 - -',
  'steps or a pace changed since are left as they are');
select is((select restored_count from plan_adjustments where plan_id = pg_temp.the_plan(37)), 0, 'and not counted');
select is((select count(*)::int from private.pause_eased_workouts where workout_id in (pg_temp.workout(37, 1), pg_temp.workout(37, 2))),
  2, 'and are not eased again');

-- The intervals became easy; what may not be stored now stays out. 38 withdrew
-- consent and 39's plan is started over with heart-rate prescription off. The
-- target is put back into 38's record, which the withdrawal had cleared, so
-- the put back decides alone.
insert into private.feature_flags (name, enabled) values ('hr_prescription', true)
  on conflict (name) do update set enabled = true;
select set_config('app.consent_write', 'on', true);
update user_profiles set health_data_consent_at = now() where id in (pg_temp.runner(38), pg_temp.runner(39));
update plan_workouts set kind = 'interval', pace_zone = 'I', target_pace_sec_per_km = 270,
  target_hr_min_bpm = 150, target_hr_max_bpm = 165,
  structure = '{"warmup":{"distance_m":1000,"pace":"easy"},"repeats":{"count":4,"distance_m":800,"pace_sec_per_km":270,"recovery_distance_m":200,"recovery_pace":"jog"},"cooldown":{"distance_m":1000,"pace":"easy"}}'
 where id in (pg_temp.workout(38, 2), pg_temp.workout(39, 2));
select pg_temp.ease(n) from generate_series(38, 39) n;
update user_profiles set health_data_consent_at = null where id = pg_temp.runner(38);
update plan_adjustments set changes = jsonb_set(jsonb_set(changes,
  '{1,restore,target_hr_min_bpm}', '150'), '{1,restore,target_hr_max_bpm}', '165')
 where plan_id = pg_temp.the_plan(38);
create function pg_temp.start_over(p_n int) returns text language plpgsql as $$
begin
  perform pg_temp.act_as(p_n);
  set local role authenticated;
  perform public.shift_training_plan(pg_temp.the_plan(p_n), 42);
  reset role;
  return (select concat_ws(' ', wo.kind, wo.target_distance_m::int, wo.target_pace_sec_per_km,
                           coalesce(wo.target_hr_min_bpm::text, '-'), coalesce(wo.target_hr_max_bpm::text, '-'))
          from public.plan_workouts wo where wo.id = pg_temp.workout(p_n, 2));
exception when others then
  return sqlerrm;
end;
$$;
select is(pg_temp.start_over(38), 'interval 6000 270 - -',
  'starting over after consent is withdrawn puts the intervals back without a heart rate');
update private.feature_flags set enabled = false where name = 'hr_prescription';
select is(pg_temp.start_over(39), 'interval 6000 270 - -', 'and so it does with heart-rate prescription off');
update private.feature_flags set enabled = true where name = 'hr_prescription';

-- ── Not for clients ────────────────────────────────────────────────────────
select ok(not has_function_privilege('authenticated', 'private.put_back_pause_eases(uuid)', 'execute'),
  'a client cannot put eases back directly');
select ok(not has_function_privilege('authenticated', 'private.running_again(uuid, timestamptz)', 'execute'),
  'or read whether another runner is running');

select * from finish();
rollback;
