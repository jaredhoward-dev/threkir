-- A race or goal time sent to the coach (migration 20280726610000, decisions
-- § 3543): what the request holds, who reads it, and that an approval writes
-- exactly it or nothing.
begin;
select plan(29);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('7e350000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@pcrace.local', '', now(), now()),
  ('7e350000-0000-4000-8000-0000000000b1', 'authenticated', 'authenticated', 'b@pcrace.local', '', now(), now()),
  ('7e350000-0000-4000-8000-0000000000c1', 'authenticated', 'authenticated', 'c@pcrace.local', '', now(), now());
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('mcp_training_write', true), ('mcp_race_write', true)
  on conflict (name) do update set enabled = true;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('7e350000-0000-4000-8000-00000000005a', '7e350000-0000-4000-8000-0000000000a1', now(), now());
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values
  ('7e350000-0000-4000-8000-0000000000c1', '7e350000-0000-4000-8000-0000000000a1', 'active', 'pcrace-tok', now());
insert into runs (user_id, started_at, duration_s, distance_m, source, activity_type)
select '7e350000-0000-4000-8000-0000000000a1', now() - make_interval(days => 7 * w + d), 7200, 20000, 'app', 'run'
  from generate_series(0, 3) w, unnest(array[1, 3]) d;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, goal_time_seconds, vdot, start_date, end_date, days_per_week, status, assigned_by_coach_id) values
  ('7e350000-0000-4000-8000-000000000001', '7e350000-0000-4000-8000-0000000000a1', 'Coached', 'distance_10k', 10000, 3000, 40, current_date, current_date + 20, 4, 'active', '7e350000-0000-4000-8000-0000000000c1');
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('7e350000-0000-4000-8000-000000000011', '7e350000-0000-4000-8000-000000000001', 0, 'build', 40000),
  ('7e350000-0000-4000-8000-000000000012', '7e350000-0000-4000-8000-000000000001', 1, 'build', 40000),
  ('7e350000-0000-4000-8000-000000000013', '7e350000-0000-4000-8000-000000000001', 2, 'race', 20000);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, target_duration_seconds, target_pace_sec_per_km, race_name, race_priority) values
  ('7e350000-0000-4000-8000-000000000021', '7e350000-0000-4000-8000-000000000011', current_date + 2, 'easy', 10000, null, 360, null, null),
  ('7e350000-0000-4000-8000-000000000022', '7e350000-0000-4000-8000-000000000011', current_date + 5, 'long', 18000, null, null, null, null),
  ('7e350000-0000-4000-8000-000000000031', '7e350000-0000-4000-8000-000000000012', current_date + 8, 'tempo', 10000, null, 300, null, null),
  ('7e350000-0000-4000-8000-000000000032', '7e350000-0000-4000-8000-000000000012', current_date + 11, 'race', 5000, 1400, 280, 'Park 5K', 'B'),
  ('7e350000-0000-4000-8000-000000000041', '7e350000-0000-4000-8000-000000000013', current_date + 20, 'race', 10000, 3000, 300, 'City 10K', null);

create temporary table t (k text primary key, r jsonb) on commit drop;
grant all on t to mcp_connector;
grant usage on schema extensions to mcp_connector;
create temporary table was (id uuid primary key, image jsonb) on commit drop;
create function pg_temp.remember() returns void language sql as $$
  delete from was;
  insert into was select w.id, private.plan_workout_image(w) from plan_workouts w
    join plan_weeks k on k.id = w.week_id where k.plan_id = '7e350000-0000-4000-8000-000000000001';
$$;
create function pg_temp.moved() returns uuid[] language sql as $$
  select coalesce(array_agg(coalesce(w.id, o.id) order by coalesce(w.id, o.id)), '{}')
    from (select w.* from plan_workouts w join plan_weeks k on k.id = w.week_id where k.plan_id = '7e350000-0000-4000-8000-000000000001') w
    full join was o on o.id = w.id
   where w.id is null or o.id is null or private.plan_workout_image(
     (select x from plan_workouts x where x.id = w.id)) is distinct from o.image;
$$;
create function pg_temp.connector() returns void language sql as $$
  select set_config('request.jwt.claims', '{"sub":"7e350000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"7e350000-0000-4000-8000-00000000005a","client_id":"claude-a"}', true);
$$;
create function pg_temp.app(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.pending() returns uuid language sql security definer as $$
  select id from public.plan_change_requests where plan_id = '7e350000-0000-4000-8000-000000000001' and status = 'pending';
$$;
create function pg_temp.goal() returns integer language sql security definer as $$
  select goal_time_seconds from public.training_plans where id = '7e350000-0000-4000-8000-000000000001';
$$;
-- Drafts and saves a race change as the runner's connected app.
create function pg_temp.send(p_change jsonb) returns text language sql volatile as $$
  select mcp_save_plan_change((mcp_draft_race_change(p_change, '7e350000-0000-4000-8000-000000000001') ->> 'draft_id')::uuid, true) ->> 'outcome';
$$;
select pg_temp.remember();
-- The plan above told the athlete it was assigned; what follows counts the rest.
delete from notifications where user_id = '7e350000-0000-4000-8000-0000000000a1';

-- ── 1. A goal time is sent, and changes nothing yet ──
select pg_temp.connector();
set local role mcp_connector;
select is(pg_temp.send('{"op": "set_goal_time", "goal_time_s": 2700}'), 'sent_to_coach', 'a new goal time goes to the coach');
reset role;
select is(pg_temp.moved(), '{}'::uuid[], 'no workout moved');
select is(pg_temp.goal(), 3000, 'nor the goal time');
select ok((select workouts = '[]' and weeks = '[]' and race -> 'operation' = '{"op": "set_goal_time", "goal_time_s": 2700}'
                  and race #>> '{goal,before,goal_time_seconds}' = '3000' and race #>> '{goal,after,goal_time_seconds}' = '2700'
             from plan_change_requests where id = pg_temp.pending()), 'the request holds the goal time asked for, and no other line');
select ok((select race::text !~ '(vdot|notes|structure|pace)' from plan_change_requests where id = pg_temp.pending()), 'and no note, step, pace or fitness score');
select is((select count(*)::int from notifications where user_id = '7e350000-0000-4000-8000-0000000000c1' and kind = 'plan_change_request' and read_at is null), 1, 'the coach is told once');

select pg_temp.app('7e350000-0000-4000-8000-0000000000c1');
set local role authenticated;
select is((select race #>> '{goal,after,goal_time_seconds}' from plan_change_requests where plan_id = '7e350000-0000-4000-8000-000000000001'), '2700', 'the coach reads it');
select pg_temp.app('7e350000-0000-4000-8000-0000000000b1');
select is((select count(*)::int from plan_change_requests where plan_id = '7e350000-0000-4000-8000-000000000001'), 0, 'nobody else does');

-- ── 2. An older app cannot approve what it did not show ──
select pg_temp.app('7e350000-0000-4000-8000-0000000000c1');
select throws_ok($$ select decide_plan_change(pg_temp.pending(), true, current_date) $$, '22023',
  'decide_plan_change: this request changes a race or the goal time; approve it as one', 'an approval that does not say it saw the race is refused');
select is(pg_temp.goal(), 3000, 'and writes nothing');

-- ── 3. The approval writes the goal time and its paces ──
select lives_ok($$ select decide_plan_change(pg_temp.pending(), true, current_date, p_note => 'Go for it.', p_race => true) $$, 'the coach approves it');
reset role;
select is(pg_temp.goal(), 2700, 'the plan has the new goal time');
select results_eq(
  $$ select right(id::text, 2), target_pace_sec_per_km::int, target_duration_seconds::int from plan_workouts where id::text like '7e350000-%' order by id $$,
  $$ values ('21', 324, null::int), ('22', null, null), ('31', 270, null), ('32', 252, 1400), ('41', 270, 2700) $$,
  'its open workouts are re-paced as the plan editor would');
select is((select (status, edited_by_coach, coach_note)::text from plan_change_requests where plan_id = '7e350000-0000-4000-8000-000000000001'), '(approved,f,"Go for it.")', 'the request says approved, with the note');
select results_eq(
  $$ select kind, count(*)::int from notifications where user_id = '7e350000-0000-4000-8000-0000000000a1' and actor_id = '7e350000-0000-4000-8000-0000000000c1' group by kind $$,
  $$ values ('plan_change_decision'::text, 1) $$, 'the athlete is told once, not once per re-paced workout');

-- ── 4. A race's name and priority, and nothing else ──
select pg_temp.remember();
select pg_temp.connector();
set local role mcp_connector;
select is(pg_temp.send('{"op": "change_race", "workout_id": "7e350000-0000-4000-8000-000000000032", "name": "Harbour 5K", "priority": "C"}'), 'sent_to_coach', 'a race''s name and priority go to the coach');
reset role;
select pg_temp.app('7e350000-0000-4000-8000-0000000000c1');
set local role authenticated;
select lives_ok($$ select decide_plan_change(pg_temp.pending(), true, current_date, p_race => true) $$, 'who approves them');
reset role;
select is(pg_temp.moved(), array['7e350000-0000-4000-8000-000000000032']::uuid[], 'one workout changed');
select is((select private.plan_workout_image(w) from plan_workouts w where id = '7e350000-0000-4000-8000-000000000032'),
  (select image || '{"race_name": "Harbour 5K", "race_priority": "C"}' from was where id = '7e350000-0000-4000-8000-000000000032'),
  'in its name and priority alone');

-- ── 5. A day that changed since is not written over ──
select pg_temp.connector();
set local role mcp_connector;
select is(pg_temp.send(jsonb_build_object('op', 'add_race', 'date', current_date + 5, 'name', 'Relay', 'distance_m', 5000, 'priority', 'C')), 'sent_to_coach', 'a new race goes to the coach');
reset role;
update plan_workouts set target_distance_m = 16000 where id = '7e350000-0000-4000-8000-000000000022';
select pg_temp.remember();
select pg_temp.app('7e350000-0000-4000-8000-0000000000c1');
set local role authenticated;
select throws_ok($$ select decide_plan_change(pg_temp.pending(), true, current_date, p_race => true) $$, '55000', 'plan_change_requests: the plan changed after this was sent', 'the approval is refused once that day changed');
reset role;
select is(pg_temp.moved(), '{}'::uuid[], 'and nothing was written');
set local role authenticated;
select lives_ok($$ select decide_plan_change(pg_temp.pending(), false, current_date) $$, 'an older app can still decline');
reset role;

-- ── 6. The athlete applies one themselves ──
select pg_temp.connector();
set local role mcp_connector;
select is(pg_temp.send(jsonb_build_object('op', 'add_race', 'date', current_date + 5, 'name', 'Relay', 'distance_m', 5000, 'priority', 'C')), 'sent_to_coach', 'sent again');
reset role;
select pg_temp.app('7e350000-0000-4000-8000-0000000000a1');
set local role authenticated;
select lives_ok($$ select apply_plan_change_myself(pg_temp.pending(), current_date) $$, 'the athlete applies it without the coach');
reset role;
select ok((select kind = 'race' and race_name = 'Relay' and target_distance_m = 5000 from plan_workouts where id = '7e350000-0000-4000-8000-000000000022'), 'the race is in the plan, not only marked applied');
select is((select count(*)::int from notifications where user_id = '7e350000-0000-4000-8000-0000000000c1' and kind = 'plan_ai_edit' and plan_id = '7e350000-0000-4000-8000-000000000001'), 1, 'and the coach is told');

-- ── 7. A request is one or the other ──
select throws_ok($$ insert into plan_change_requests (plan_id, athlete_id, coach_id, workouts, race) values ('7e350000-0000-4000-8000-000000000001', '7e350000-0000-4000-8000-0000000000a1', '7e350000-0000-4000-8000-0000000000c1', '[{"id": "x"}]',
  '{"operation": {"op": "set_goal_time"}, "changes": [], "goal": null, "fingerprint": "x"}') $$, '23514', null, 'a race and other lines cannot share a request');
select throws_ok($$ insert into plan_change_requests (plan_id, athlete_id, coach_id, race) values ('7e350000-0000-4000-8000-000000000001', '7e350000-0000-4000-8000-0000000000a1', '7e350000-0000-4000-8000-0000000000c1', '{}') $$, '23514', null, 'nor can one hold an empty race');

select * from finish();
rollback;
