-- Pins migration 20280316100000 (decisions § 3119): the Claude connector reads
-- and sets the runner's goals.
--
--   1. mcp_get_goals returns the weekly distance goal, the run goals, the
--      week settings and the goal of each active or paused plan, with who
--      wrote it, and nothing else from the bag; another runner's settings and
--      plans never.
--   2. mcp_set_goals sets a first weekly goal through new_weekly_goal (a held
--      `weekly` entry's extras kept), replaces one only when the expected
--      figure matches, merges run goals goal by goal, and answers an undo
--      that puts every value back.
--   3. A repeated request_id returns the first reply and writes nothing; the
--      same id with another change is refused.
--   4. Each rule is refused under MCPV1: no request_id, no runner yes, an
--      unknown field, a bad goal, a stale expected figure.
--   4b. A goal title that mentions heart rate is read as null with
--       title_withheld, refused on write, and its goal cannot be changed
--       from Claude.
--   5. Saves stop at 30 a UTC day.
--   6. The flag off, or the session gone, refuses; neither `authenticated`
--      nor `anon` can call either function.
begin;
select plan(34);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpg.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpg.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_goal_write', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now());

insert into user_settings (user_id, prefs) values
  ('3f000000-0000-4000-8000-0000000000a1',
   '{"week_start_day":"sunday","time_zone":"America/New_York","resting_hr_bpm":48,
     "run_goals":{"weekly":{"period":"week","title":"Base","run_count":4},"g1":{"period":"month","distance_m":150000}}}'),
  ('3f000000-0000-4000-8000-0000000000b2', '{"weekly_mileage_goal_m":90000}')
  on conflict (user_id) do update set prefs = excluded.prefs;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, goal_time_seconds, start_date, end_date, days_per_week, status, is_template, is_public_template)
values
  ('3f000000-0000-4000-8000-000000000001', '3f000000-0000-4000-8000-0000000000a1', 'Spring half', 'distance_half', 21097.5, 6300, '2031-01-05', '2031-04-13', 4, 'active', false, false),
  ('3f000000-0000-4000-8000-000000000002', '3f000000-0000-4000-8000-0000000000a1', 'Old 10k', 'distance_10k', 10000, null, '2030-01-05', '2030-03-02', 4, 'completed', false, false),
  ('3f000000-0000-4000-8000-000000000003', '3f000000-0000-4000-8000-0000000000b2', 'B plan', 'distance_10k', 10000, 2400, '2031-01-05', '2031-03-02', 4, 'active', false, false);

create temporary table mcpg (k text primary key, v jsonb) on commit drop;
grant all on mcpg to mcp_connector;
grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Read ──
insert into mcpg values ('read', mcp_get_goals());
select is((select v -> 'weekly_goal_m' from mcpg where k = 'read'), 'null'::jsonb, 'no weekly figure reads as null');
select is((select v -> 'run_goals' -> 'g1' -> 'distance_m' from mcpg where k = 'read'), '150000'::jsonb, 'the run goals are returned');
select is((select array_agg(key order by key) from mcpg, jsonb_object_keys(v) key where k = 'read'),
  array['plans', 'run_goals', 'time_zone', 'week_start_day', 'weekly_goal_m'],
  'only the goal keys and the week settings, never the rest of the bag (a resting heart rate stays behind)');
select is((select v -> 'plans' from mcpg where k = 'read'),
  '[{"plan_id":"3f000000-0000-4000-8000-000000000001","name":"Spring half","goal_event":"distance_half","goal_distance_m":21097.5,"goal_time_seconds":6300,"start_date":"2031-01-05","end_date":"2031-04-13","paused":false,"written_by":"runner"}]'::jsonb,
  'the active plan''s goal race and target time; not a finished plan, not another runner''s');

-- ── 2. Set ──
insert into mcpg values ('first', mcp_set_goals('{"request_id":"req-first-0001","runner_agreed":true,"weekly_goal_m":40000,"expected_weekly_goal_m":null}'));
reset role;
select is((select prefs -> 'weekly_mileage_goal_m' from user_settings where user_id = '3f000000-0000-4000-8000-0000000000a1'), '40000'::jsonb,
  'a first weekly goal is stored as the figure');
select is((select prefs -> 'run_goals' -> 'weekly' from user_settings where user_id = '3f000000-0000-4000-8000-0000000000a1'),
  '{"period":"week","title":"Base","run_count":4}'::jsonb, 'the weekly entry''s title and run count are kept');
select is((select v -> 'undo' from mcpg where k = 'first'), '{"weekly_goal_m":null,"expected_weekly_goal_m":40000}'::jsonb,
  'the undo removes the figure again, guarded by the new one');
select is((select prefs ->> 'resting_hr_bpm' from user_settings where user_id = '3f000000-0000-4000-8000-0000000000a1'), '48',
  'the rest of the bag is untouched');

set local role mcp_connector;
select throws_ok($$ select mcp_set_goals('{"request_id":"req-stale-0001","runner_agreed":true,"weekly_goal_m":50000,"expected_weekly_goal_m":30000}') $$,
  'MCPV1', 'The weekly goal changed since you read it: it is now 40000 m. Read the goals again and ask the runner.',
  'a stale expected figure is refused, naming the figure held');
insert into mcpg values ('change', mcp_set_goals('{"request_id":"req-change-001","runner_agreed":true,"weekly_goal_m":45000,"expected_weekly_goal_m":40000,
  "run_goals":{"g1":null,"g2":{"period":"week","title":"Tempo","time_s":3600}}}'));
reset role;
select is((select prefs -> 'weekly_mileage_goal_m' from user_settings where user_id = '3f000000-0000-4000-8000-0000000000a1'), '45000'::jsonb,
  'a matching expected figure replaces it');
select is((select prefs -> 'run_goals' from user_settings where user_id = '3f000000-0000-4000-8000-0000000000a1'),
  '{"weekly":{"period":"week","title":"Base","run_count":4},"g2":{"period":"week","title":"Tempo","time_s":3600}}'::jsonb,
  'run goals merge goal by goal: g1 removed, g2 added, weekly kept');
select is((select v -> 'undo' from mcpg where k = 'change'),
  '{"weekly_goal_m":40000,"expected_weekly_goal_m":45000,"run_goals":{"g1":{"period":"month","distance_m":150000},"g2":null}}'::jsonb,
  'the undo names each old value');

set local role mcp_connector;
insert into mcpg values ('undo', mcp_set_goals((select v -> 'undo' from mcpg where k = 'change')
  || '{"request_id":"req-undo-00001","runner_agreed":true}'::jsonb));
reset role;
select is((select prefs - 'week_start_day' - 'time_zone' - 'resting_hr_bpm' from user_settings where user_id = '3f000000-0000-4000-8000-0000000000a1'),
  '{"weekly_mileage_goal_m":40000,"run_goals":{"weekly":{"period":"week","title":"Base","run_count":4},"g1":{"period":"month","distance_m":150000}}}'::jsonb,
  'sending the undo puts every value back');

-- ── 3. Repeats ──
set local role mcp_connector;
select is(mcp_set_goals('{"request_id":"req-change-001","runner_agreed":true,"weekly_goal_m":45000,"expected_weekly_goal_m":40000,
  "run_goals":{"g1":null,"g2":{"period":"week","title":"Tempo","time_s":3600}}}') -> 'repeated', 'true'::jsonb,
  'a repeated request_id answers the first reply');
reset role;
select is((select prefs -> 'weekly_mileage_goal_m' from user_settings where user_id = '3f000000-0000-4000-8000-0000000000a1'), '40000'::jsonb,
  'and the repeat writes nothing');
set local role mcp_connector;
select throws_ok($$ select mcp_set_goals('{"request_id":"req-change-001","runner_agreed":true,"weekly_goal_m":47000,"expected_weekly_goal_m":40000}') $$,
  'MCPV1', 'request_id req-change-001 was already used for a different change; use a new one.',
  'the same request_id with another change is refused');

-- ── 4. Rules ──
select throws_ok($$ select mcp_set_goals('{"runner_agreed":true,"weekly_goal_m":50000,"expected_weekly_goal_m":40000}') $$,
  'MCPV1', null, 'a request_id is required');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-noyes-0001","weekly_goal_m":50000,"expected_weekly_goal_m":40000}') $$,
  'MCPV1', 'Show the runner the change and ask first; send runner_agreed: true only after they say yes.',
  'without the runner''s yes nothing is saved');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-field-0001","runner_agreed":true,"resting_hr_bpm":40}') $$,
  'MCPV1', 'A goal change has no field "resting_hr_bpm".', 'no other setting can be written');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-goal-00001","runner_agreed":true,"run_goals":{"g3":{"period":"week"}}}') $$,
  'MCPV1', 'Goal "g3" needs at least one of distance_m, time_s, pace_s_per_km or run_count.', 'a goal needs a target');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-goal-00002","runner_agreed":true,"run_goals":{"weekly":{"period":"week","distance_m":5000}}}') $$,
  'MCPV1', 'The weekly goal''s distance is weekly_goal_m, not run_goals.weekly.distance_m.', 'the weekly entry carries no distance');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-goal-00003","runner_agreed":true,"run_goals":{"g3":{"period":"week","pace_s_per_km":60}}}') $$,
  'MCPV1', null, 'a pace faster than 2:00/km is refused');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-weekly-001","runner_agreed":true,"weekly_goal_m":900000,"expected_weekly_goal_m":40000}') $$,
  'MCPV1', null, 'a weekly goal over 500 miles is refused');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-weekly-002","runner_agreed":true,"weekly_goal_m":50000}') $$,
  'MCPV1', null, 'a new weekly figure needs the figure Claude read');

-- ── 4b. Titles that mention heart rate (migration 20280405100100) ──
reset role;
update user_settings
   set prefs = jsonb_set(prefs, '{run_goals,hr}', '{"period":"week","title":"Keep HR under 150","run_count":3}')
 where user_id = '3f000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select is(mcp_get_goals() -> 'run_goals' -> 'hr', '{"period":"week","title":null,"title_withheld":true,"run_count":3}'::jsonb,
  'a goal title that mentions heart rate is withheld whole and flagged');
select is(mcp_get_goals() -> 'run_goals' -> 'g1', '{"period":"month","distance_m":150000}'::jsonb,
  'other goals are returned as stored');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-hrtitle-01","runner_agreed":true,"run_goals":{"g4":{"period":"week","title":"Keep HR under 150","run_count":2}}}') $$,
  'MCPV1', 'Goal "g4": a title may not mention heart rate; write the goal without it.',
  'a title that mentions heart rate is refused, saying what to do');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-hrtitle-02","runner_agreed":true,"run_goals":{"hr":null}}') $$,
  'MCPV1', 'Goal "hr" has a title a connected app cannot see, so it can only be changed or removed in the Threkir app.',
  'a goal whose title is withheld is not changed or removed from Claude, so no undo would need the hidden title');
reset role;
update user_settings set prefs = prefs #- '{run_goals,hr}'
 where user_id = '3f000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;

-- ── 5. The daily cap ──
-- Three saves spent the day's count so far (a repeat and a refusal spend
-- none); 27 more fill it.
do $$
begin
  for i in 1..27 loop
    perform mcp_set_goals(jsonb_build_object('request_id', 'req-cap-' || lpad(i::text, 4, '0'), 'runner_agreed', true,
      'run_goals', jsonb_build_object('c', jsonb_build_object('period', 'week', 'run_count', i))));
  end loop;
end $$;
select throws_ok($$ select mcp_set_goals('{"request_id":"req-cap-0099","runner_agreed":true,"run_goals":{"c":{"period":"week","run_count":99}}}') $$,
  'MCPL1', null, 'the 31st save in a day is refused');

-- ── 6. Gates ──
reset role;
update private.feature_flags set enabled = false where name = 'mcp_goal_write';
delete from rate_limits where user_id = '3f000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select throws_ok($$ select mcp_set_goals('{"request_id":"req-off-00001","runner_agreed":true,"run_goals":{"c":{"period":"week","run_count":1}}}') $$,
  'MCPF1', 'Changing your goals from a connected app is not switched on.', 'the flag off refuses the write');
select lives_ok($$ select mcp_get_goals() $$, 'the read does not depend on the write flag');

reset role;
update private.feature_flags set enabled = true where name = 'mcp_goal_write';
delete from auth.sessions where id = '3f000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok($$ select mcp_get_goals() $$, 'MCPF1', null, 'a revoked session reads nothing');
select throws_ok($$ select mcp_set_goals('{"request_id":"req-gone-00001","runner_agreed":true,"run_goals":{"c":{"period":"week","run_count":1}}}') $$,
  'MCPF1', null, 'and a revoked session writes nothing');

reset role;
select ok(not has_function_privilege('authenticated', 'public.mcp_set_goals(jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.mcp_set_goals(jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_get_goals()', 'execute')
          and not has_function_privilege('anon', 'public.mcp_get_goals()', 'execute'),
  'authenticated and anon cannot call either function');

select * from finish();
rollback;
