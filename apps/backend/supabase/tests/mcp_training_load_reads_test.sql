-- Pins migration 20280422130000 (decisions § 3203): a connected app reads the
-- runner's training load, badges, streaks and challenges.
--
--   1. mcp_training_load returns today's and 12 earlier weeks' figures, which
--      are private.training_load_series over the caller's own activities, and
--      never a heart rate, a resting or maximum heart rate or a day's stress.
--      It needs health-data consent.
--   2. An activity from a source the connector may not read stays out of the
--      load and the streaks, and each reply says so.
--   3. A badge the readable activities do not earn is counted, not named; a
--      park collection's badge does not say which collection.
--   4. Streaks and an unaffected challenge read as the app's own functions
--      give them; a challenge a hidden activity counts toward keeps its
--      figures back. No other runner's name or value is returned.
--   5. A new runner gets empty answers, not errors.
--   6. A workout a connected app logged gives the load the same workout typed
--      into the app gives.
--   7. The switch off, or the session gone, refuses all three; neither
--      `authenticated` nor `anon` can call them.
-- The load formula itself is held to the dashboard's in
-- training_load_vectors_test.sql.
begin;
select plan(40);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('32030000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcptl.local', '', now(), now()),
  ('32030000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcptl.local', '', now(), now()),
  ('32030000-0000-4000-8000-0000000000c3', 'authenticated', 'authenticated', 'c@mcptl.local', '', now(), now());

insert into user_profiles (id, display_name, health_data_consent_at)
values
  ('32030000-0000-4000-8000-0000000000a1', 'Reader', now()),
  ('32030000-0000-4000-8000-0000000000b2', 'Rival Runner', now()),
  ('32030000-0000-4000-8000-0000000000c3', 'New Runner', now())
on conflict (id) do update
  set health_data_consent_at = excluded.health_data_consent_at, display_name = excluded.display_name;

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_training_load_read', true)
  on conflict (name) do update set enabled = true, testers = false;

insert into auth.sessions (id, user_id, created_at, updated_at)
values
  ('32030000-0000-4000-8000-00000000005a', '32030000-0000-4000-8000-0000000000a1', now(), now()),
  ('32030000-0000-4000-8000-00000000005c', '32030000-0000-4000-8000-0000000000c3', now(), now());

insert into user_settings (user_id, prefs) values
  ('32030000-0000-4000-8000-0000000000a1', '{"time_zone":"UTC","resting_hr_bpm":50,"max_hr_bpm":"190"}')
  on conflict (user_id) do update set prefs = excluded.prefs;

-- The reader: a run at noon UTC on each of the last three days, 6 km each.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata)
select ('32030000-0000-4000-8000-00000000010' || n)::uuid, '32030000-0000-4000-8000-0000000000a1',
       (date_trunc('day', now() at time zone 'UTC') - make_interval(days => n) + interval '12 hours') at time zone 'UTC',
       6000, 2100, 'app', 'run', '{"avg_bpm":150}'
  from generate_series(1, 3) n;
insert into runs (user_id, started_at, distance_m, duration_s, source, activity_type)
values ('32030000-0000-4000-8000-0000000000b2', now() - interval '1 day', 30000, 9000, 'app', 'run');

insert into gym_workouts (id, user_id, started_at, title) values
  ('32030000-0000-4000-8000-000000000201', '32030000-0000-4000-8000-0000000000a1', now() - interval '2 days', 'Legs');
insert into gym_sets (workout_id, set_index, exercise_name, reps, weight_kg, rpe) values
  ('32030000-0000-4000-8000-000000000201', 0, 'Back squat', 8, 100, 8);

insert into challenges (id, creator_id, title, description, metric, scope, goal_value, activity_type, starts_at, ends_at, is_public)
values
  ('32030000-0000-4000-8000-000000000301', '32030000-0000-4000-8000-0000000000b2', 'Winter miles', 'Run far.',
   'distance', 'individual', 100000, null, now() - interval '10 days', now() + interval '10 days', true),
  ('32030000-0000-4000-8000-000000000302', '32030000-0000-4000-8000-0000000000b2', 'Keep heart rate under 140', null,
   'activity_count', 'individual', 5, 'walk', now() - interval '10 days', now() + interval '20 days', true),
  ('32030000-0000-4000-8000-000000000303', '32030000-0000-4000-8000-0000000000b2', 'Not joined', null,
   'distance', 'individual', 5000, null, now() - interval '10 days', now() + interval '10 days', true),
  ('32030000-0000-4000-8000-000000000304', '32030000-0000-4000-8000-0000000000b2', 'Next month', null,
   'distance', 'individual', 5000, null, now() + interval '20 days', now() + interval '50 days', true);
insert into challenge_participants (challenge_id, user_id) values
  ('32030000-0000-4000-8000-000000000301', '32030000-0000-4000-8000-0000000000a1'),
  ('32030000-0000-4000-8000-000000000301', '32030000-0000-4000-8000-0000000000b2'),
  ('32030000-0000-4000-8000-000000000302', '32030000-0000-4000-8000-0000000000a1'),
  ('32030000-0000-4000-8000-000000000304', '32030000-0000-4000-8000-0000000000a1');

-- Rows the award function would write for more activity than this file seeds.
delete from achievements where user_id = '32030000-0000-4000-8000-0000000000a1';
insert into achievements (user_id, badge_key, tier, source_kind, value_num, earned_at) values
  ('32030000-0000-4000-8000-0000000000a1', 'distance_single', 'bronze', 'distance', 6000, now() - interval '3 days'),
  ('32030000-0000-4000-8000-0000000000a1', 'distance_single', 'silver', 'distance', 22000, now() - interval '2 days'),
  ('32030000-0000-4000-8000-0000000000a1', 'plan_finisher', 'bronze', 'plan', 1, now() - interval '4 days'),
  ('32030000-0000-4000-8000-0000000000a1', 'park_collection:secret-valley', 'bronze', 'segment', 30, now() - interval '5 days');

create temporary table mcptl (k text primary key, v jsonb) on commit drop;
grant all on mcptl to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'reader' then '{"sub":"32030000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"32030000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'new' then '{"sub":"32030000-0000-4000-8000-0000000000c3","role":"mcp_connector","session_id":"32030000-0000-4000-8000-00000000005c","client_id":"c1"}'
    when 'logs' then '{"sub":"32030000-0000-4000-8000-0000000000d4","role":"mcp_connector","session_id":"32030000-0000-4000-8000-00000000005d","client_id":"c1"}'
    when 'types' then '{"sub":"32030000-0000-4000-8000-0000000000e5","role":"mcp_connector","session_id":"32030000-0000-4000-8000-00000000005e","client_id":"c1"}'
  end, true);
$$;

-- ── 1. Load, with nothing hidden ──
select pg_temp.act_as('reader');
set local role mcp_connector;
insert into mcptl values ('load', mcp_training_load()), ('badges', mcp_badges_and_streaks()), ('challenges', mcp_challenges());
reset role;

select is(
  (select v -> 'now' from mcptl where k = 'load'),
  private.training_load_series(jsonb_build_object(
    'time_zone', 'UTC', 'today', (now() at time zone 'UTC')::date, 'resting_hr_bpm', 50, 'max_hr_bpm', 190,
    'runs', (select jsonb_agg(jsonb_build_object('started_at', started_at, 'duration_s', duration_s, 'distance_m', distance_m, 'avg_bpm', 150))
               from runs where user_id = '32030000-0000-4000-8000-0000000000a1'),
    'lifts', jsonb_build_array(jsonb_build_object('started_at', now() - interval '2 days',
               'sets', '[{"reps":8,"weight_kg":100,"rpe":8}]'::jsonb)))) -> 'points' -> -1,
  'today is the series over the caller''s own runs and gym sessions, a maximum stored as text included');
select is((select jsonb_array_length(v -> 'weeks_before') from mcptl where k = 'load'), 12, 'twelve earlier weeks');
select is((select v -> 'uses_heart_rate' from mcptl where k = 'load'), 'true'::jsonb, 'heart rate shaped it');
select is((select v -> 'activities_left_out' from mcptl where k = 'load'), 'false'::jsonb, 'nothing was left out');
select is((select array_agg(key order by key) from mcptl, jsonb_object_keys(v) key where k = 'load'),
  array['activities_left_out', 'gym_included', 'now', 'returning_after_a_break', 'time_zone', 'uses_heart_rate', 'weeks_before'],
  'the reply holds these keys and no heart rate');
select is((select array_agg(key order by key) from mcptl, jsonb_object_keys(v -> 'now') key where k = 'load'),
  array['date', 'fatigue', 'fitness', 'form'], 'a point holds no day''s stress');

update user_settings set prefs = prefs || '{"exclude_gym_from_readiness":true}' where user_id = '32030000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
insert into mcptl values ('load_no_gym', mcp_training_load());
reset role;
select is((select v -> 'gym_included' from mcptl where k = 'load_no_gym'), 'false'::jsonb, 'gym sessions the runner excluded are out');
select ok((select (a.v -> 'now' ->> 'fatigue')::numeric < (b.v -> 'now' ->> 'fatigue')::numeric
             from mcptl a, mcptl b where a.k = 'load_no_gym' and b.k = 'load'), 'and the load is lower without them');

-- ── 4a. Streaks, badges and challenges with nothing hidden ──
set local role authenticated;
insert into mcptl select 'app_streak', to_jsonb(s) from run_streaks_for_user('UTC') s;
insert into mcptl select 'app_challenge', to_jsonb(c) from my_active_challenges() c where c.id = '32030000-0000-4000-8000-000000000301';
reset role;
select is((select v ->> 'current_streak_days' from mcptl where k = 'badges'),
          (select v ->> 'current_streak' from mcptl where k = 'app_streak'), 'the current streak is the app''s');
select is((select v ->> 'best_streak_days' from mcptl where k = 'badges'), '3', 'three days in a row');
select is((select jsonb_array_length(v -> 'badges') from mcptl where k = 'badges'), 4, 'every badge shows when nothing is hidden');
select is((select v -> 'badges' -> 3 ->> 'badge' from mcptl where k = 'badges'), 'park_collection', 'newest first, the collection unnamed');
select ok((select v::text not like '%secret-valley%' from mcptl where k = 'badges'), 'a collection''s name is nowhere in the reply');
select is((select v -> 'challenges' -> 0 ->> 'value' from mcptl where k = 'challenges')::numeric,
          (select v ->> 'my_value' from mcptl where k = 'app_challenge')::numeric, 'a challenge''s value is the app''s');
select is((select v -> 'challenges' -> 0 ->> 'rank' from mcptl where k = 'challenges'), '2', 'and so is the place');
select is((select array_agg(c ->> 'challenge_id' order by n) from mcptl, jsonb_array_elements(v -> 'challenges') with ordinality e(c, n) where k = 'challenges'),
  array['32030000-0000-4000-8000-000000000301', '32030000-0000-4000-8000-000000000302', '32030000-0000-4000-8000-000000000304'],
  'joined challenges only, a coming one included, soonest to end first');
select ok((select v::text not like '%Rival%' and v::text not like '%0000000000b2%' from mcptl where k = 'challenges'),
  'no other runner''s name or id');
select is((select v -> 'challenges' -> 1 -> 'title' from mcptl where k = 'challenges'), 'null'::jsonb, 'a title that mentions heart rate is withheld');
select is((select v -> 'challenges' -> 1 -> 'text_withheld' from mcptl where k = 'challenges'), 'true'::jsonb, 'and the reply says so');

-- ── 2 and 3. A hidden activity ──
insert into runs (user_id, started_at, distance_m, duration_s, source, activity_type)
values ('32030000-0000-4000-8000-0000000000a1', now() - interval '4 days', 22000, 8000, 'strava', 'run');
delete from achievements where user_id = '32030000-0000-4000-8000-0000000000a1' and badge_key in ('distance_lifetime', 'streak', 'pr');
set local role mcp_connector;
insert into mcptl values ('load_hidden', mcp_training_load()), ('badges_hidden', mcp_badges_and_streaks()), ('challenges_hidden', mcp_challenges());
reset role;
select is((select v -> 'now' from mcptl where k = 'load_hidden'), (select v -> 'now' from mcptl where k = 'load_no_gym'),
  'a hidden activity does not move the load');
select is((select v -> 'activities_left_out' from mcptl where k = 'load_hidden'), 'true'::jsonb, 'and the reply says one was left out');
select is((select array_agg(v -> 'returning_after_a_break' order by k) from mcptl where k in ('load', 'load_hidden')), array['false', 'null']::jsonb[],
  'and a break is neither claimed nor denied, since a hidden run could fill it');
select is((select array[v -> 'best_streak_days', v -> 'activities_left_out'] from mcptl where k = 'badges_hidden'), array['3', 'true']::jsonb[],
  'nor the streak, which says so too');
select is((select v -> 'withheld_badges' from mcptl where k = 'badges_hidden'), '1'::jsonb, 'the half marathon badge rests on it and is only counted');
select is((select v -> 'challenges' -> 0 from mcptl where k = 'challenges_hidden') @> '{"value":null,"rank":null,"completed_at":null,"figures_withheld":true}',
  true, 'a challenge it counts toward keeps its figures back');
select is((select v -> 'challenges' -> 1 -> 'figures_withheld' from mcptl where k = 'challenges_hidden'), 'false'::jsonb,
  'a challenge for another activity type does not');

-- ── 5. A new runner ──
select pg_temp.act_as('new');
set local role mcp_connector;
select is(mcp_training_load() -> 'now', 'null'::jsonb, 'no activity: no load');
select is(mcp_badges_and_streaks() - 'time_zone',
  '{"current_streak_days":0,"best_streak_days":0,"badges":[],"withheld_badges":0,"activities_left_out":false}'::jsonb, 'no badges or streaks');
select is(mcp_challenges() -> 'challenges', '[]'::jsonb, 'no challenges');

-- ── 1b. Consent ──
reset role;
update user_profiles set health_data_consent_at = null where id = '32030000-0000-4000-8000-0000000000c3';
set local role mcp_connector;
select throws_ok($$ select mcp_training_load() $$, 'MCPF1', 'Turn on health data consent in Threkir to share readiness and training load.',
  'no consent: no load, and the reply names the setting');
select lives_ok($$ select mcp_badges_and_streaks() $$, 'badges and streaks need no health-data consent');

-- ── 6. The same workout, logged by an app and typed in the app ──
reset role;
select set_config('request.jwt.claims', '', true);
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('32030000-0000-4000-8000-0000000000d4', 'authenticated', 'authenticated', 'd@mcptl.local', '', now(), now()),
  ('32030000-0000-4000-8000-0000000000e5', 'authenticated', 'authenticated', 'e@mcptl.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now()
 where id in ('32030000-0000-4000-8000-0000000000d4', '32030000-0000-4000-8000-0000000000e5');
insert into user_settings (user_id, prefs) values
  ('32030000-0000-4000-8000-0000000000d4', '{"time_zone":"UTC"}'),
  ('32030000-0000-4000-8000-0000000000e5', '{"time_zone":"UTC"}')
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('32030000-0000-4000-8000-00000000005d', '32030000-0000-4000-8000-0000000000d4', now(), now()),
  ('32030000-0000-4000-8000-00000000005e', '32030000-0000-4000-8000-0000000000e5', now(), now());
insert into private.feature_flags (name, enabled) values ('mcp_gym_log_write', true)
  on conflict (name) do update set enabled = true, testers = false;

select pg_temp.act_as('logs');
set local role mcp_connector;
select lives_ok($$ select mcp_log_gym_workout(jsonb_build_object(
  'request_id', 'pgtap-load-0001', 'started_at', date_trunc('second', now() - interval '3 days'), 'duration_s', 3000, 'unit', 'lb',
  'exercises', '[{"name": "Back squat", "sets": [{"set_type": "warmup", "reps": 10, "load": 45}, {"reps": 5, "load": 185.5, "rpe": 9.5}]},
                 {"name": "Plank", "sets": [{"duration_s": 60}]}]'::jsonb)) $$, 'an app logs a workout in pounds');
reset role;
select pg_temp.act_as('types');
set local role authenticated;
insert into gym_workouts (id, user_id, started_at, duration_s) values
  ('32030000-0000-4000-8000-000000000202', '32030000-0000-4000-8000-0000000000e5', date_trunc('second', now() - interval '3 days'), 3000);
insert into gym_sets (workout_id, set_index, exercise_name, set_type, reps, weight_kg, rpe, duration_s) values
  ('32030000-0000-4000-8000-000000000202', 0, 'Back squat', 'warmup', 10, 45 / 2.2046226218, null, null),
  ('32030000-0000-4000-8000-000000000202', 1, 'Back squat', 'working', 5, 185.5 / 2.2046226218, 9.5, null),
  ('32030000-0000-4000-8000-000000000202', 2, 'Plank', 'working', null, null, null, 60);
reset role;
select is((select count(distinct user_id)::int from gym_workouts
            where user_id in ('32030000-0000-4000-8000-0000000000d4', '32030000-0000-4000-8000-0000000000e5')), 2,
  'another runner types the same workout');

create function pg_temp.series(p_user uuid) returns jsonb language sql as $$
  select private.training_load_series(jsonb_build_object('time_zone', 'UTC', 'today', (now() at time zone 'UTC')::date,
    'lifts', (select jsonb_agg(jsonb_build_object('started_at', g.started_at,
                'sets', (select jsonb_agg(jsonb_build_object('reps', s.reps, 'weight_kg', s.weight_kg, 'rpe', s.rpe))
                           from gym_sets s where s.workout_id = g.id)))
                from gym_workouts g where g.user_id = p_user))) -> 'points';
$$;
select ok((pg_temp.series('32030000-0000-4000-8000-0000000000d4') -> -1 ->> 'fatigue')::numeric > 0, 'the logged workout adds training load');
select is(pg_temp.series('32030000-0000-4000-8000-0000000000d4'), pg_temp.series('32030000-0000-4000-8000-0000000000e5'),
  'on every day the same as the typed one');
select pg_temp.act_as('logs');
set local role mcp_connector;
insert into mcptl values ('load_logged', mcp_training_load());
reset role;
select pg_temp.act_as('types');
set local role mcp_connector;
insert into mcptl values ('load_typed', mcp_training_load());
reset role;
select is((select v from mcptl where k = 'load_logged'), (select v from mcptl where k = 'load_typed'), 'and so is what get_training_load answers');

-- ── 7. Gates ──
reset role;
update private.feature_flags set enabled = false where name = 'mcp_training_load_read';
select pg_temp.act_as('reader');
set local role mcp_connector;
select throws_ok($$ select mcp_training_load() $$, 'MCPF1',
  'Reading training load, badges, streaks and challenges from a connected app is not switched on.', 'the switch off refuses the load');
select throws_ok($$ select mcp_badges_and_streaks(), mcp_challenges() $$, 'MCPF1', null, 'and the badges and challenges');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_training_load_read';
delete from auth.sessions where id = '32030000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok($$ select mcp_challenges() $$, 'MCPF1', null, 'a revoked session reads nothing');
reset role;
select is(
  array(select f || ' ' || r
          from unnest(array['anon', 'authenticated']) r,
               unnest(array['public.mcp_training_load()', 'public.mcp_badges_and_streaks()', 'public.mcp_challenges()']) f
         where has_function_privilege(r, f, 'execute')),
  '{}'::text[], 'neither anon nor authenticated can call any of them');

select * from finish();
rollback;
