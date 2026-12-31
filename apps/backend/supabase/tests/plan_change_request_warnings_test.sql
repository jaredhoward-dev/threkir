-- The load warnings a coach is shown on a change sent for approval (migration
-- 20280806300000, decisions § 3631): the ones the runner agreed to, worked out
-- on the plan as it is, for the request's coach alone, and never a gate.
begin;
select plan(35);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('7e360000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@pcwarn.local', '', now(), now()),
  ('7e360000-0000-4000-8000-0000000000b1', 'authenticated', 'authenticated', 'b@pcwarn.local', '', now(), now()),
  ('7e360000-0000-4000-8000-0000000000c1', 'authenticated', 'authenticated', 'c@pcwarn.local', '', now(), now());
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('mcp_training_write', true), ('mcp_race_write', true)
  on conflict (name) do update set enabled = true;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('7e360000-0000-4000-8000-00000000005a', '7e360000-0000-4000-8000-0000000000a1', now(), now());
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values
  ('7e360000-0000-4000-8000-0000000000c1', '7e360000-0000-4000-8000-0000000000a1', 'active', 'pcwarn-tok', now());
-- 40 km a week for four weeks.
insert into runs (user_id, started_at, duration_s, distance_m, source, activity_type)
select '7e360000-0000-4000-8000-0000000000a1', now() - make_interval(days => 7 * w + d), 7200, 20000, 'app', 'run'
  from generate_series(0, 3) w, unnest(array[1, 3]) d;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, goal_time_seconds, vdot, start_date, end_date, days_per_week, status, assigned_by_coach_id) values
  ('7e360000-0000-4000-8000-000000000001', '7e360000-0000-4000-8000-0000000000a1', 'Coached', 'distance_10k', 10000, 3000, 40, current_date, current_date + 20, 4, 'active', '7e360000-0000-4000-8000-0000000000c1');
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('7e360000-0000-4000-8000-000000000011', '7e360000-0000-4000-8000-000000000001', 0, 'build', 40000),
  ('7e360000-0000-4000-8000-000000000012', '7e360000-0000-4000-8000-000000000001', 1, 'build', 36000),
  ('7e360000-0000-4000-8000-000000000013', '7e360000-0000-4000-8000-000000000001', 2, 'race', 18000);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, target_pace_sec_per_km, notes) values
  ('7e360000-0000-4000-8000-000000000021', '7e360000-0000-4000-8000-000000000011', current_date + 2, 'easy', 14000, 360, null),
  ('7e360000-0000-4000-8000-000000000022', '7e360000-0000-4000-8000-000000000011', current_date + 3, 'tempo', 10000, 300, null),
  ('7e360000-0000-4000-8000-000000000023', '7e360000-0000-4000-8000-000000000011', current_date + 4, 'easy', 8000, 360, 'Keep HR under 150 the whole way'),
  ('7e360000-0000-4000-8000-000000000024', '7e360000-0000-4000-8000-000000000011', current_date + 6, 'easy', 8000, 360, null),
  ('7e360000-0000-4000-8000-000000000031', '7e360000-0000-4000-8000-000000000012', current_date + 7, 'long', 16000, null, null),
  ('7e360000-0000-4000-8000-000000000032', '7e360000-0000-4000-8000-000000000012', current_date + 9, 'easy', 10000, 360, null),
  ('7e360000-0000-4000-8000-000000000033', '7e360000-0000-4000-8000-000000000012', current_date + 12, 'easy', 10000, 360, null),
  ('7e360000-0000-4000-8000-000000000041', '7e360000-0000-4000-8000-000000000013', current_date + 15, 'easy', 8000, 360, null),
  ('7e360000-0000-4000-8000-000000000042', '7e360000-0000-4000-8000-000000000013', current_date + 20, 'race', 10000, 300, null);

create temporary table drafted (k text primary key, r jsonb) on commit drop;
grant all on drafted to mcp_connector;
grant select on drafted to authenticated;
grant usage on schema extensions to mcp_connector;
create temporary table was (id uuid primary key, image jsonb) on commit drop;
create function pg_temp.remember() returns void language sql as $$
  delete from was;
  insert into was select w.id, private.plan_workout_image(w) from plan_workouts w
    join plan_weeks k on k.id = w.week_id where k.plan_id = '7e360000-0000-4000-8000-000000000001';
$$;
create function pg_temp.moved() returns integer language sql as $$
  select count(*)::int
    from (select w.id, private.plan_workout_image(w) as image from plan_workouts w
            join plan_weeks k on k.id = w.week_id where k.plan_id = '7e360000-0000-4000-8000-000000000001') n
    full join was o on o.id = n.id
   where n.image is distinct from o.image;
$$;
create function pg_temp.connector() returns void language sql as $$
  select set_config('request.jwt.claims', '{"sub":"7e360000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"7e360000-0000-4000-8000-00000000005a","client_id":"claude-a"}', true);
$$;
create function pg_temp.app(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.pending() returns uuid language sql security definer as $$
  select id from public.plan_change_requests where plan_id = '7e360000-0000-4000-8000-000000000001' and status = 'pending';
$$;
create function pg_temp.warnings() returns jsonb language sql as $$
  select plan_change_request_warnings(pg_temp.pending(), current_date);
$$;
-- Saves the draft kept under p_key as the runner's connected app.
create function pg_temp.send(p_key text) returns text language sql volatile as $$
  select mcp_save_plan_change((r ->> 'draft_id')::uuid, true) ->> 'outcome' from drafted where k = p_key;
$$;
-- What the runner was shown, as the coach's function words a reason.
create function pg_temp.shown(p_key text) returns jsonb language sql as $$
  select coalesce(jsonb_agg(n - 'level' - 'week' order by o), '[]') from drafted, jsonb_array_elements(r -> 'reasons') with ordinality x(n, o)
   where k = p_key and n ->> 'code' <> 'withheld_note_replaced';
$$;
select pg_temp.remember();
delete from notifications where user_id in ('7e360000-0000-4000-8000-0000000000a1', '7e360000-0000-4000-8000-0000000000c1');

-- ── 1. A heavy race: the runner's warnings, and no more than they say ──
select pg_temp.connector();
set local role mcp_connector;
insert into drafted select 'race', mcp_draft_race_change(
  jsonb_build_object('op', 'add_race', 'date', current_date + 4, 'name', 'Harbour 25K', 'distance_m', 25000, 'priority', 'C'),
  '7e360000-0000-4000-8000-000000000001');
select is(pg_temp.send('race'), 'sent_to_coach', 'a heavy race goes to the coach');
reset role;
select is((select array_agg(n ->> 'code' order by o) from drafted, jsonb_array_elements(r -> 'reasons') with ordinality x(n, o) where k = 'race'),
  array['race_week_load', 'hard_days_adjacent', 'withheld_note_replaced'], 'the runner was shown three warnings');

select pg_temp.app('7e360000-0000-4000-8000-0000000000c1');
set local role authenticated;
select is(pg_temp.warnings(), jsonb_build_object('checked', true, 'left_out', false, 'reasons', jsonb_build_array(
    jsonb_build_object('code', 'race_week_load', 'week_start', current_date),
    jsonb_build_object('code', 'hard_days_adjacent', 'dates', jsonb_build_array(current_date + 3, current_date + 4)))),
  'the coach reads the two about load, as codes and dates');
reset role;
select is((select plan_change_request_warnings(pg_temp.pending(), current_date) -> 'reasons'), pg_temp.shown('race'), 'which are the ones the runner was shown');
select ok((select plan_change_request_warnings(pg_temp.pending(), current_date)::text !~* '(withheld|note|heart|hidden|Harbour|message)'),
  'nothing says a note mentions heart rate, counts an activity or repeats text from the app');
select is(pg_temp.moved(), 0, 'reading them changes no workout');
select is((select count(*)::int from notifications where user_id = '7e360000-0000-4000-8000-0000000000a1'), 0, 'and tells the athlete nothing');

-- ── 2. The request's coach alone ──
select pg_temp.app('7e360000-0000-4000-8000-0000000000a1');
set local role authenticated;
select throws_ok($$ select pg_temp.warnings() $$, 'P0002', null, 'the athlete does not read them here');
select pg_temp.app('7e360000-0000-4000-8000-0000000000b1');
select throws_ok($$ select pg_temp.warnings() $$, 'P0002', null, 'nor does anyone else');
reset role;
select ok(not has_function_privilege('anon', 'public.plan_change_request_warnings(uuid, date)', 'execute'), 'a signed-out caller cannot ask');
select ok(not has_function_privilege('mcp_connector', 'public.plan_change_request_warnings(uuid, date)', 'execute'), 'nor can a connected app');
select ok(not has_function_privilege('authenticated', 'private.grade_plan_edit_request(public.plan_change_requests, date)', 'execute')
      and not has_function_privilege('authenticated', 'private.evaluate_plan_race_request(public.plan_change_requests)', 'execute'),
  'nor can a client reach what works them out');
update coach_athletes set status = 'ended', ended_at = now() where invite_token = 'pcwarn-tok';
select pg_temp.app('7e360000-0000-4000-8000-0000000000c1');
set local role authenticated;
select throws_ok($$ select pg_temp.warnings() $$, '42501', 'plan_change_request_warnings: you no longer coach this athlete', 'a coach whose link ended cannot ask');
reset role;
update coach_athletes set status = 'active', ended_at = null where invite_token = 'pcwarn-tok';

-- ── 3. A race day that changed since has no check ──
update plan_workouts set target_distance_m = 9000 where id = '7e360000-0000-4000-8000-000000000023';
set local role authenticated;
select is(pg_temp.warnings(), '{"checked": false, "left_out": false, "reasons": []}'::jsonb, 'a request the plan has moved on from says there was no check');
reset role;
update plan_workouts set target_distance_m = 8000 where id = '7e360000-0000-4000-8000-000000000023';
delete from notifications where user_id = '7e360000-0000-4000-8000-0000000000a1';

-- ── 4. A warning never stands in the way ──
set local role authenticated;
select lives_ok($$ select decide_plan_change(pg_temp.pending(), true, current_date, p_race => true) $$, 'the coach approves the heavy race');
select throws_ok($$ select plan_change_request_warnings((select id from plan_change_requests where plan_id = '7e360000-0000-4000-8000-000000000001'), current_date) $$,
  '22023', 'plan_change_request_warnings: the request is no longer pending', 'a decided request has no warnings to read');
reset role;
select is((select (kind, race_name, target_distance_m::int)::text from plan_workouts where id = '7e360000-0000-4000-8000-000000000023'),
  '(race,"Harbour 25K",25000)', 'and the race is in the plan');

-- ── 5. A goal time, with nothing to warn of ──
select pg_temp.connector();
set local role mcp_connector;
insert into drafted select 'goal', mcp_draft_race_change('{"op": "set_goal_time", "goal_time_s": 2700}', '7e360000-0000-4000-8000-000000000001');
select is(pg_temp.send('goal'), 'sent_to_coach', 'a goal time goes to the coach');
reset role;
select is(pg_temp.shown('goal'), '[]'::jsonb, 'with no load warning for the runner');
select pg_temp.app('7e360000-0000-4000-8000-0000000000c1');
set local role authenticated;
select is(pg_temp.warnings(), '{"checked": true, "left_out": false, "reasons": []}'::jsonb, 'and a check that found nothing for the coach');
reset role;

-- ── 6. Ordinary workouts: the same grade, on the plan as it is now ──
select pg_temp.connector();
set local role mcp_connector;
insert into drafted select 'move', mcp_draft_plan_change(
  jsonb_build_array(jsonb_build_object('op', 'move', 'workout_id', '7e360000-0000-4000-8000-000000000022', 'date', current_date + 6)),
  '7e360000-0000-4000-8000-000000000001');
select is(pg_temp.send('move'), 'sent_to_coach', 'a moved tempo goes to the coach');
reset role;
select pg_temp.remember();
select pg_temp.app('7e360000-0000-4000-8000-0000000000c1');
set local role authenticated;
select is(pg_temp.warnings(), jsonb_build_object('checked', true, 'left_out', false, 'reasons', jsonb_build_array(
    jsonb_build_object('code', 'hard_days_adjacent', 'dates', jsonb_build_array(current_date + 6, current_date + 7)))),
  'the coach reads that it lands beside the long run');
reset role;
select is((select plan_change_request_warnings(pg_temp.pending(), current_date) -> 'reasons'), pg_temp.shown('move'), 'as the runner did');
select is(pg_temp.moved(), 0, 'and the try-out left the plan as it was');
update plan_workouts set kind = 'easy' where id = '7e360000-0000-4000-8000-000000000031';
set local role authenticated;
select is(pg_temp.warnings(), '{"checked": true, "left_out": false, "reasons": []}'::jsonb, 'with the long run eased since, the warning is gone');
reset role;
select pg_temp.app('7e360000-0000-4000-8000-0000000000a1');
delete from runs where user_id = '7e360000-0000-4000-8000-0000000000a1';
select pg_temp.app('7e360000-0000-4000-8000-0000000000c1');
set local role authenticated;
select is(pg_temp.warnings(), '{"checked": true, "left_out": false, "reasons": [{"code": "history_too_short"}]}'::jsonb, 'with no running to go on, it says so');
reset role;
update plan_workouts set manually_completed = true where id = '7e360000-0000-4000-8000-000000000022';
set local role authenticated;
select is(pg_temp.warnings(), '{"checked": false, "left_out": false, "reasons": []}'::jsonb, 'with the only day it changes done since, there is no check');
select lives_ok($$ select decide_plan_change(pg_temp.pending(), false, current_date) $$, 'and the coach can still answer');
reset role;
select is((select status from plan_change_requests where race is null and plan_id = '7e360000-0000-4000-8000-000000000001'), 'declined', 'which the request keeps');

-- ── 7. The date the approval sends ──
update plan_change_requests set status = 'pending', decided_at = null where race is null and plan_id = '7e360000-0000-4000-8000-000000000001';
set local role authenticated;
select throws_ok($$ select plan_change_request_warnings(pg_temp.pending(), current_date + 2) $$, '22023',
  'plan_change_request_warnings: today must be within a day of the server date', 'a date far from the server one is refused');
reset role;
-- Two days, one of them due today by the server and past by the coach's date.
update plan_workouts set manually_completed = false, scheduled_date = current_date where id = '7e360000-0000-4000-8000-000000000022';
update plan_change_requests set workouts = jsonb_build_array(
    jsonb_build_object('id', '7e360000-0000-4000-8000-000000000022', 'target_distance_m', 9000),
    jsonb_build_object('id', '7e360000-0000-4000-8000-000000000024', 'target_distance_m', 7000))
  where id = pg_temp.pending();
set local role authenticated;
select is((select plan_change_request_warnings(pg_temp.pending(), current_date) -> 'left_out'), 'false'::jsonb, 'today by the date sent, both days count');
select is((select plan_change_request_warnings(pg_temp.pending(), current_date + 1) - 'reasons'), '{"checked": true, "left_out": true}'::jsonb,
  'a day later the first is past: it is left out, and the rest is still checked');
select throws_ok($$ select decide_plan_change(pg_temp.pending(), true, current_date + 1) $$, '22023', null, 'as an approval of all of it, sent with that date, is refused');
reset role;
update plan_change_requests set status = 'declined', decided_at = now() where id = pg_temp.pending();

-- ── 8. The blocks after it are compared with the block before each ──
-- This runner runs 40 km a week. The first block averages 53 km a week and the
-- second 62 km, so the second's 60 km weeks are far above today's running and
-- not above the block before.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, assigned_by_coach_id) values
  ('7e360000-0000-4000-8000-000000000101', '7e360000-0000-4000-8000-0000000000b1', 'First', 'distance_half', 21097.5, current_date, current_date + 27, 4, 'active', '7e360000-0000-4000-8000-0000000000c1'),
  ('7e360000-0000-4000-8000-000000000102', '7e360000-0000-4000-8000-0000000000b1', 'Second', 'distance_half', 21097.5, current_date + 28, current_date + 41, 4, 'active', null),
  ('7e360000-0000-4000-8000-000000000103', '7e360000-0000-4000-8000-0000000000b1', 'Third', 'distance_half', 21097.5, current_date + 49, current_date + 55, 4, 'active', null);
select pg_temp.app('7e360000-0000-4000-8000-0000000000b1');
insert into runs (user_id, started_at, duration_s, distance_m, source, activity_type)
select '7e360000-0000-4000-8000-0000000000b1', now() - make_interval(days => 7 * w + d), 7200, 20000, 'app', 'run'
  from generate_series(0, 3) w, unnest(array[1, 3]) d;
select pg_temp.app('7e360000-0000-4000-8000-0000000000c1');
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values
  ('7e360000-0000-4000-8000-0000000000c1', '7e360000-0000-4000-8000-0000000000b1', 'active', 'pcwarn-tok-b', now());
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('7e360000-0000-4000-8000-000000000110', '7e360000-0000-4000-8000-000000000101', 0, 'build', 44000),
  ('7e360000-0000-4000-8000-000000000111', '7e360000-0000-4000-8000-000000000101', 1, 'build', 50000),
  ('7e360000-0000-4000-8000-000000000112', '7e360000-0000-4000-8000-000000000101', 2, 'build', 56000),
  ('7e360000-0000-4000-8000-000000000113', '7e360000-0000-4000-8000-000000000101', 3, 'build', 62000),
  ('7e360000-0000-4000-8000-000000000120', '7e360000-0000-4000-8000-000000000102', 0, 'build', 60000),
  ('7e360000-0000-4000-8000-000000000121', '7e360000-0000-4000-8000-000000000102', 1, 'build', 64000),
  ('7e360000-0000-4000-8000-000000000130', '7e360000-0000-4000-8000-000000000103', 0, 'build', 78000);
insert into plan_change_requests (id, plan_id, athlete_id, coach_id, include_following, workouts, weeks) values
  ('7e360000-0000-4000-8000-000000000201', '7e360000-0000-4000-8000-000000000101', '7e360000-0000-4000-8000-0000000000b1', '7e360000-0000-4000-8000-0000000000c1', true, '[]',
   '[{"id": "7e360000-0000-4000-8000-000000000120", "target_volume_m": 61200}, {"id": "7e360000-0000-4000-8000-000000000121", "target_volume_m": 65280}]');
set local role authenticated;
select is(plan_change_request_warnings('7e360000-0000-4000-8000-000000000201', current_date), '{"checked": true, "left_out": false, "reasons": []}'::jsonb,
  'a 2% rise in the next block is not compared with what the runner runs today');
reset role;
update plan_change_requests set weeks = '[{"id": "7e360000-0000-4000-8000-000000000130", "target_volume_m": 85800}]' where id = '7e360000-0000-4000-8000-000000000201';
set local role authenticated;
select is(plan_change_request_warnings('7e360000-0000-4000-8000-000000000201', current_date), jsonb_build_object('checked', true, 'left_out', false, 'reasons', jsonb_build_array(
    jsonb_build_object('code', 'week_load_elevated', 'week_start', current_date + 49))),
  'a third block taken to 1.38 times the second is warned of');
reset role;

select * from finish();
rollback;
