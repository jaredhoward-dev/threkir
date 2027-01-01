-- Pins migration 20280219100000 (decisions § 3036): a Claude connector's
-- OAuth token runs as `mcp_connector`, which reads only the connector's
-- columns of its own user's rows while the grant's session lives.
--
--   1. The custom access token hook gives a token carrying `client_id` the
--      role, and returns a first-party token's event untouched.
--   2. With a live session, the role reads its user's rows in every table it
--      holds columns of, and none of another user's, even an athlete it
--      coaches, a public run, a public session plan or a public gym workout.
--      It holds no column of the three plan tables (20280810100100), of
--      food_log (20280810100300), or of gym_workouts and personal_records
--      (20280817100400), whose policies still close the rows.
--   3. It writes nothing, reads no column outside the grants, nothing in
--      Storage, no settings bag and no gym_workouts.metadata; its preferences
--      come through mcp_training_prefs() and its follow-along sessions through
--      mcp_session_workouts(), which returns only its own session-linked
--      workouts and only the four session keys, the check-in score only
--      while the runner's health-data consent stands (20280220100000).
--   4. mcp_list_food_log needs the `mcp_food_log` flag on, even with consent, and the
--      runner's health-data consent, even with the flag on.
--   5. Once the session row is gone (the grant revoked) every read is empty.
--   6. No SECURITY DEFINER function in `public` but the connector's own is
--      callable by the role, none in `public` or `private` is open through
--      PUBLIC, and it holds no write privilege on any table.
begin;
select plan(69);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

-- A: the connector's user. B: an athlete A coaches.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3c000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcp.local', '', now(), now()),
  ('3c000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcp.local', '', now(), now());

select tests.confirm_consent();

-- On here whatever seed.sql says; section 4 turns it off.
insert into private.feature_flags (name, enabled) values ('mcp_food_log', true)
  on conflict (name) do update set enabled = true;

update user_profiles set health_data_consent_at = now()
 where id in ('3c000000-0000-4000-8000-0000000000a1', '3c000000-0000-4000-8000-0000000000b2');

insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values
  ('3c000000-0000-4000-8000-0000000000a1', '3c000000-0000-4000-8000-0000000000b2', 'active', 'mcp-role-coach', now());

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3c000000-0000-4000-8000-00000000005a', '3c000000-0000-4000-8000-0000000000a1', now(), now());

insert into user_settings (user_id, prefs) values
  ('3c000000-0000-4000-8000-0000000000a1',
   '{"week_start_day":"sunday","time_zone":"Europe/London","body_weight_kg":70}'::jsonb);

-- 5 km runs, so the personal_records trigger caches a 5k for each user.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, is_public, metadata) values
  ('3c000000-0000-4000-8000-000000000a01', '3c000000-0000-4000-8000-0000000000a1', now() - interval '1 day', 5000, 1500, 'app', false, '{"activity_type":"run"}'),
  ('3c000000-0000-4000-8000-000000000b01', '3c000000-0000-4000-8000-0000000000b2', now() - interval '1 day', 5000, 1400, 'app', true, '{"activity_type":"run"}');

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template) values
  ('3c000000-0000-4000-8000-000000000a02', '3c000000-0000-4000-8000-0000000000a1', 'A plan', 'distance_10k', 10000, current_date - 7, current_date + 30, 4, 'active', false),
  ('3c000000-0000-4000-8000-000000000b02', '3c000000-0000-4000-8000-0000000000b2', 'B plan', 'distance_10k', 10000, current_date - 7, current_date + 30, 4, 'active', false);

insert into plan_weeks (id, plan_id, week_index, phase) values
  ('3c000000-0000-4000-8000-000000000a03', '3c000000-0000-4000-8000-000000000a02', 0, 'base'),
  ('3c000000-0000-4000-8000-000000000b03', '3c000000-0000-4000-8000-000000000b02', 0, 'base');

insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m) values
  ('3c000000-0000-4000-8000-000000000a04', '3c000000-0000-4000-8000-000000000a03', current_date, 'easy', 5000),
  ('3c000000-0000-4000-8000-000000000b04', '3c000000-0000-4000-8000-000000000b03', current_date, 'easy', 5000);

-- a05: A's follow-along session (with a gym runner key the connector must not
-- see); a08: A's plain gym workout; b05: B's public session workout.
insert into gym_workouts (id, user_id, started_at, duration_s, is_public, metadata) values
  ('3c000000-0000-4000-8000-000000000a05', '3c000000-0000-4000-8000-0000000000a1', now() - interval '2 days', 1800, false,
   '{"session_plan_id":"3c000000-0000-4000-8000-000000000a06","session_adherence":{"completed":3},"session_step_results":[],"session_checkin":{"label":"Back?","score":4},"gym_step_results":[{"secret":1}],"gym_session_draft":{"x":1}}'),
  ('3c000000-0000-4000-8000-000000000a08', '3c000000-0000-4000-8000-0000000000a1', now() - interval '3 days', 900, false,
   '{"gym_step_results":[{"secret":1}]}'),
  ('3c000000-0000-4000-8000-000000000b05', '3c000000-0000-4000-8000-0000000000b2', now() - interval '2 days', 1800, true,
   '{"session_plan_id":"3c000000-0000-4000-8000-000000000b06"}');

insert into session_plans (id, author_id, title, is_public) values
  ('3c000000-0000-4000-8000-000000000a06', '3c000000-0000-4000-8000-0000000000a1', 'A flow', false),
  ('3c000000-0000-4000-8000-000000000b06', '3c000000-0000-4000-8000-0000000000b2', 'B flow', true);

insert into session_plan_blocks (id, plan_id, position, name) values
  ('3c000000-0000-4000-8000-000000000a07', '3c000000-0000-4000-8000-000000000a06', 0, 'Standing'),
  ('3c000000-0000-4000-8000-000000000b07', '3c000000-0000-4000-8000-000000000b06', 0, 'Standing');

insert into session_plan_items (plan_id, block_id, position, movement_name, kind, duration_s) values
  ('3c000000-0000-4000-8000-000000000a06', '3c000000-0000-4000-8000-000000000a07', 0, 'Warrior II', 'hold', 45),
  ('3c000000-0000-4000-8000-000000000b06', '3c000000-0000-4000-8000-000000000b07', 0, 'Warrior II', 'hold', 45);

insert into food_log (user_id, item_name, meal_slot, calories, started_at, is_public) values
  ('3c000000-0000-4000-8000-0000000000a1', 'Oats', 'breakfast', 350, now(), false),
  ('3c000000-0000-4000-8000-0000000000b2', 'Oats', 'breakfast', 350, now(), true);

-- ── 1. The hook ──
select is(
  private.custom_access_token_hook(
    '{"user_id":"x","claims":{"sub":"x","role":"authenticated","aud":"authenticated","client_id":"c1"}}'::jsonb
  ) -> 'claims' ->> 'role',
  'mcp_connector',
  'the hook gives a token carrying client_id the mcp_connector role');

select is(
  private.custom_access_token_hook(
    '{"user_id":"x","claims":{"sub":"x","role":"authenticated","aud":"authenticated","client_id":"c1"}}'::jsonb
  ) -> 'claims' ->> 'aud',
  'authenticated',
  'the hook leaves aud alone');

select is(
  private.custom_access_token_hook(
    '{"user_id":"x","claims":{"sub":"x","role":"authenticated","aud":"authenticated"}}'::jsonb),
  '{"user_id":"x","claims":{"sub":"x","role":"authenticated","aud":"authenticated"}}'::jsonb,
  'the hook returns a first-party token''s event untouched');

select is(
  private.custom_access_token_hook(
    '{"user_id":"x","claims":{"sub":"x","role":"authenticated","client_id":""}}'::jsonb) -> 'claims' ->> 'role',
  'authenticated',
  'an empty client_id is not a connector token');

select ok(
  has_function_privilege('supabase_auth_admin', 'private.custom_access_token_hook(jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'private.custom_access_token_hook(jsonb)', 'execute')
  and not has_function_privilege('anon', 'private.custom_access_token_hook(jsonb)', 'execute'),
  'only Auth may call the hook');

select ok(pg_has_role('authenticator', 'mcp_connector', 'member'), 'PostgREST may switch to mcp_connector');

select ok(not pg_has_role('mcp_connector', 'authenticated', 'member'), 'mcp_connector inherits nothing of authenticated');

-- ── 2. Own rows, nobody else's ──
-- pgTAP lives in `extensions`, which the role is (rightly) not granted;
-- this grant lasts only for the test's own transaction.
grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3c000000-0000-4000-8000-00000000005a","client_id":"c1"}';

select is((select count(*)::int from runs), 1, 'reads only its own run (not the coached athlete''s, not a public one)');
select is((select id from runs), '3c000000-0000-4000-8000-000000000a01'::uuid, 'the run it reads is its own');
select throws_ok($$ select count(*) from training_plans $$, '42501', null,
  'cannot read training_plans directly: plans come through mcp_training_plans()');
select throws_ok($$ select count(*) from plan_weeks $$, '42501', null, 'cannot read plan_weeks directly');
select throws_ok($$ select count(*) from plan_workouts $$, '42501', null,
  'cannot read plan_workouts directly: workouts come through mcp_plan_workouts()');
select is((select count(*)::int from mcp_personal_records()), 1, 'reads only its own personal record');
select is((select count(*)::int from mcp_personal_records() pr
            join runs r on r.started_at = pr.achieved_at and r.duration_s = pr.best_time_s), 1,
  'the personal record is the run it reads');
select is((select count(*)::int from mcp_gym_workouts(now() - interval '30 days', now()))
        + (select count(*)::int from mcp_session_workouts()), 2, 'reads only its own gym workouts, not a public one');
select throws_ok($$ select count(*) from personal_records $$, '42501', null,
  'cannot read personal_records directly: records come through mcp_personal_records()');
select throws_ok($$ select count(*) from gym_workouts $$, '42501', null,
  'cannot read gym_workouts directly: they come through mcp_gym_workouts() and mcp_session_workouts()');
select is((select count(*)::int from session_plans), 1, 'reads only its own session plan, not a public one');
select is((select count(*)::int from session_plan_blocks), 1, 'reads only its own session plan blocks');
select is((select count(*)::int from session_plan_items), 1, 'reads only its own session plan items');
select is((select count(*)::int from mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)), 1,
  'mcp_list_food_log returns only its own food log, not another runner''s public entry, with consent');

select throws_ok(
  $$ select w.id from plan_workouts w
       join plan_weeks wk on wk.id = w.week_id
       join training_plans p on p.id = wk.plan_id
      where p.user_id = '3c000000-0000-4000-8000-0000000000a1' $$,
  '42501', null, 'nor a plan workout through its week and plan, as list_plan_workouts once embedded them');

select is(
  (select count(*)::int from runs where user_id = '3c000000-0000-4000-8000-0000000000b2')
  + (select count(*)::int from mcp_personal_records() where best_time_s = 1400)
  + (select count(*)::int from mcp_gym_workouts(now() - interval '30 days', now())
      where id = '3c000000-0000-4000-8000-000000000b05')
  + (select count(*)::int from mcp_session_workouts() where id = '3c000000-0000-4000-8000-000000000b05')
  + (select count(*)::int from session_plans where author_id = '3c000000-0000-4000-8000-0000000000b2'),
  0, 'reads none of the coached athlete''s rows');

select is((select week_start_day from mcp_training_prefs()), 'sunday', 'mcp_training_prefs returns the week start');
select is((select time_zone from mcp_training_prefs()), 'Europe/London', 'mcp_training_prefs returns the time zone');
select ok(has_health_data_consent(), 'has_health_data_consent answers for the token''s user');
select is(
  (select array_agg(id) from mcp_session_workouts(now() - interval '30 days', now(), null, null, 30)),
  array['3c000000-0000-4000-8000-000000000a05'::uuid],
  'mcp_session_workouts returns only its own session-linked workout, not a plain gym workout or a public one');
select is(
  (select to_jsonb(w) - 'started_at' from mcp_session_workouts(p_workout_id => '3c000000-0000-4000-8000-000000000a05') w),
  jsonb_build_object(
    'id', '3c000000-0000-4000-8000-000000000a05', 'title', null, 'title_withheld', false, 'duration_s', 1800,
    'plan_id', '3c000000-0000-4000-8000-000000000a06',
    'adherence', '{"completed":3}'::jsonb, 'step_results', '[]'::jsonb,
    'checkin', '{"label":"Back?","score":4}'::jsonb),
  'mcp_session_workouts returns only the session keys of the bag, the check-in with consent');
-- refusal: the token reads its own user's workouts only, whatever the row's is_public says
select is((select count(*)::int from mcp_session_workouts(p_workout_id => '3c000000-0000-4000-8000-000000000b05')), 0,
  'mcp_session_workouts does not return a public session workout of another user by id');
select is((select count(*)::int from mcp_session_workouts(p_plan_id => 'nope')), 0,
  'mcp_session_workouts filters on the plan id');

-- ── 3. No writes, no other columns, no Storage ──
select throws_ok(
  $$ insert into runs (user_id, started_at, distance_m, duration_s, source, metadata)
     values ('3c000000-0000-4000-8000-0000000000a1', now(), 1000, 300, 'app', '{"activity_type":"run"}') $$,
  '42501', null, 'cannot insert a run');
select throws_ok(
  $$ update runs set distance_m = 1 where id = '3c000000-0000-4000-8000-000000000a01' $$,
  '42501', null, 'cannot update a run');
select throws_ok(
  $$ delete from runs where id = '3c000000-0000-4000-8000-000000000a01' $$,
  '42501', null, 'cannot delete a run');
select throws_ok(
  $$ delete from food_log $$,
  '42501', null, 'cannot delete food log rows');
select throws_ok($$ select id from food_log $$, '42501', null, 'cannot read food_log directly: food comes through mcp_list_food_log()');
select throws_ok($$ select track_url from runs $$, '42501', null, 'cannot read runs.track_url');
select throws_ok($$ select metadata from runs $$, '42501', null, 'cannot read runs.metadata (heart rate lives there)');
select throws_ok($$ select notes from plan_workouts $$, '42501', null, 'cannot read plan workout notes');
select throws_ok($$ select structure from plan_workouts $$, '42501', null, 'cannot read plan workout structure');
select throws_ok($$ select prefs from user_settings $$, '42501', null, 'cannot read the settings bag');
select throws_ok($$ select metadata from gym_workouts $$, '42501', null, 'cannot read gym_workouts.metadata (gym step results and drafts live there)');
select throws_ok($$ select count(*) from storage.objects $$, '42501', null, 'cannot read storage.objects');
select throws_ok($$ select health_data_consent_at from user_profiles $$, '42501', null, 'cannot read user_profiles.health_data_consent_at');

-- The policies on the two closed tables, under grants made for this check.
reset role;
grant select (id, user_id) on gym_workouts to mcp_connector;
grant select (user_id, run_id) on personal_records to mcp_connector;
set local role mcp_connector;
select is((select count(*)::int from gym_workouts), 2, 'granted a column again, the role would read only its own gym workouts');
select is((select count(*)::int from personal_records pr join runs r on r.id = pr.run_id), 1,
  'and only its own personal record');
select is((select count(*)::int from gym_workouts where user_id <> '3c000000-0000-4000-8000-0000000000a1')
        + (select count(*)::int from personal_records where user_id <> '3c000000-0000-4000-8000-0000000000a1'), 0,
  'and nobody else''s');
reset role;
revoke select (id, user_id) on gym_workouts from mcp_connector;
revoke select (user_id, run_id) on personal_records from mcp_connector;
set local role mcp_connector;

-- ── 4. mcp_list_food_log needs the flag, then consent ──
reset role;
update private.feature_flags set enabled = false where name = 'mcp_food_log';
set local role mcp_connector;
select is((select count(*)::int from mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)), 0,
  'no food log with the mcp_food_log flag off, even with consent');
select is(mcp_tool_flags() -> 'food_log', 'false'::jsonb, 'mcp_tool_flags says food_log is off with the flag off');

reset role;
delete from private.feature_flags where name = 'mcp_food_log';
set local role mcp_connector;
select is((select count(*)::int from mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)), 0,
  'no food log with no mcp_food_log row at all');

reset role;
insert into private.feature_flags (name, enabled) values ('mcp_food_log', true);
set local role mcp_connector;
select is((select count(*)::int from mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)), 1,
  'the food log reads again with the flag back on');
select is(mcp_tool_flags() -> 'food_log', 'true'::jsonb, 'mcp_tool_flags says food_log is on with the flag on');
select throws_ok($$ select count(*) from private.feature_flags $$, '42501', null, 'cannot read the feature flags table');

-- Withdrawing through the profile trigger erases the food log, which would
-- prove nothing about the function, so the stamp is cleared with user triggers
-- off for this one update.
reset role;
alter table public.user_profiles disable trigger user;
update user_profiles set health_data_consent_at = null where id = '3c000000-0000-4000-8000-0000000000a1';
alter table public.user_profiles enable trigger user;
select is((select count(*)::int from food_log where user_id = '3c000000-0000-4000-8000-0000000000a1'), 1,
  'the food row is still stored (superuser read)');

set local role mcp_connector;
select is((select count(*)::int from mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)), 0,
  'no food log without health-data consent');
select ok(not has_health_data_consent(), 'has_health_data_consent is false after withdrawal');
select is(
  (select to_jsonb(w) -> 'checkin' from mcp_session_workouts(p_workout_id => '3c000000-0000-4000-8000-000000000a05') w),
  'null'::jsonb,
  'mcp_session_workouts withholds the check-in score without health-data consent');
select is(
  (select (to_jsonb(w) -> 'step_results') from mcp_session_workouts(p_workout_id => '3c000000-0000-4000-8000-000000000a05') w),
  '[]'::jsonb,
  'mcp_session_workouts still returns the rest of the session without consent');

-- Heart rate is never sent, with or without consent: a session title that
-- names one is withheld as mcp_gym_workouts withholds a workout's. User
-- triggers are off so the update is the title and nothing else.
reset role;
alter table public.gym_workouts disable trigger user;
update gym_workouts set title = 'Recovery flow, HR under 120' where id = '3c000000-0000-4000-8000-000000000a05';
set local role mcp_connector;
select is(
  (select jsonb_build_object('title', w.title, 'title_withheld', w.title_withheld)
     from mcp_session_workouts(p_workout_id => '3c000000-0000-4000-8000-000000000a05') w),
  '{"title":null,"title_withheld":true}'::jsonb,
  'mcp_session_workouts withholds a session title that names a heart rate');
reset role;
update gym_workouts set title = 'Morning flow' where id = '3c000000-0000-4000-8000-000000000a05';
alter table public.gym_workouts enable trigger user;
set local role mcp_connector;
select is(
  (select jsonb_build_object('title', w.title, 'title_withheld', w.title_withheld)
     from mcp_session_workouts(p_workout_id => '3c000000-0000-4000-8000-000000000a05') w),
  '{"title":"Morning flow","title_withheld":false}'::jsonb,
  'mcp_session_workouts returns a session title that names no heart rate');

-- ── 5. A revoked grant reads nothing ──
reset role;
delete from auth.sessions where id = '3c000000-0000-4000-8000-00000000005a';
set local role mcp_connector;

-- refusal: a revoked grant is access control expressed as a lifecycle
select is(
  (select count(*)::int from runs)
  + (select count(*)::int from mcp_personal_records())
  + (select count(*)::int from mcp_gym_workouts(now() - interval '30 days', now()))
  + (select count(*)::int from session_plans) + (select count(*)::int from session_plan_blocks)
  + (select count(*)::int from session_plan_items),
  0, 'every read is empty once the session row is gone');
-- refusal: a revoked grant is access control expressed as a lifecycle
select is((select count(*)::int from mcp_training_prefs()), 0, 'mcp_training_prefs is empty once the session row is gone');
-- refusal: a revoked grant is access control expressed as a lifecycle
select is((select count(*)::int from mcp_session_workouts()), 0, 'mcp_session_workouts is empty once the session row is gone');

-- A token with no session_id claim is no better.
set local "request.jwt.claims" = '{"sub":"3c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","client_id":"c1"}';
select is((select count(*)::int from runs), 0, 'a token without session_id reads nothing');

-- ── 6. Nothing else reachable ──
reset role;
select is_empty(
  $$ select p.oid::regprocedure::text
       from pg_proc p
      where p.pronamespace = 'public'::regnamespace
        and p.prosecdef
        and p.prorettype <> 'trigger'::regtype
        and p.proname not in ('mcp_training_prefs', 'has_health_data_consent', 'mcp_tool_flags', 'mcp_session_workouts',
                              'mcp_spend_tool_call', 'mcp_create_session_plan', 'mcp_update_session_plan', 'mcp_delete_session_plan',
                              'mcp_session_plan_usage', 'mcp_log_food', 'mcp_update_food_entry', 'mcp_delete_food_entry', 'mcp_nutrition_targets', 'mcp_log_manual_run', 'mcp_undo_manual_run', 'mcp_draft_plan_change', 'mcp_save_plan_change',
                              'mcp_draft_training_plan', 'mcp_discard_training_plan_draft',
                              'mcp_undo_plan_change', 'mcp_record_tool_call', 'connector_age_state',
                              'mcp_training_plans', 'mcp_plan_workouts',
                              'mcp_hidden_run_counts', 'mcp_personal_records', 'mcp_hand_entered_runs', 'mcp_run_laps', 'mcp_marked_done_workouts',
                              'mcp_water_intake', 'mcp_add_water', 'mcp_correct_added_water',
                              'mcp_nutrition_plan', 'mcp_set_nutrition_plan', 'mcp_log_body_weight',
                              'mcp_gym_workouts', 'mcp_gym_routines', 'mcp_create_gym_routine', 'mcp_delete_gym_routine',
                              'mcp_log_gym_workout', 'mcp_undo_gym_workout', 'mcp_log_session', 'mcp_undoable_runs', 'mcp_undoable_gym_workouts',
                              'mcp_request_gym_workout_edit', 'mcp_request_gym_workout_delete', 'mcp_waiting_changes',
                              'mcp_request_water_total', 'mcp_request_saved_meal_edit', 'mcp_request_saved_meal_delete', 'mcp_request_run_edit', 'mcp_request_run_delete',
                              'mcp_request_gym_routine_edit', 'mcp_request_gym_routine_delete',
                              'mcp_request_food_entry_edit', 'mcp_request_food_entry_delete',
                              'mcp_mark_planned_workout', 'mcp_pause_training_plan', 'mcp_resume_training_plan',
                              'mcp_rename_training_plan', 'mcp_request_plan_end',
                              'mcp_list_food_log', 'mcp_list_saved_meals', 'mcp_get_saved_meal', 'mcp_log_saved_meal',
                              'mcp_list_saved_routes', 'mcp_rename_saved_route', 'mcp_link_run_to_route',
                              'mcp_list_settings', 'mcp_request_setting_change', 'mcp_list_run_notes',
                              'mcp_change_question', 'mcp_answer_change_request', 'mcp_change_request_status',
                              'mcp_get_goals', 'mcp_set_goals', 'mcp_run_motion',
                              'mcp_search_races', 'mcp_draft_race_change',
                              'mcp_training_load', 'mcp_badges_and_streaks', 'mcp_challenges', 'mcp_consent_page',
                              'mcp_list_gear', 'mcp_add_gear', 'mcp_retire_gear', 'mcp_tag_run_gear')
        and has_function_privilege('mcp_connector', p.oid, 'execute') $$,
  'no other SECURITY DEFINER function in public is callable by mcp_connector');

select is(
  array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r,
           'public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)', 'execute')
         order by r),
  array['mcp_connector', 'service_role'],
  'mcp_session_workouts, re-created for the check-in, is callable by mcp_connector and service_role only');

select is_empty(
  $$ select p.oid::regprocedure::text
       from pg_proc p
      where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
        and p.prosecdef
        and p.prokind = 'f'
        and (p.proacl is null or exists (
              select 1 from aclexplode(p.proacl) a
               where a.grantee = 0 and a.privilege_type = 'EXECUTE')) $$,
  'no SECURITY DEFINER function in public or private is executable through PUBLIC');

select is_empty(
  $$ select p.oid::regprocedure::text
       from pg_proc p
      where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
        and p.prosecdef
        and p.prorettype in ('trigger'::regtype, 'event_trigger'::regtype)
        and has_function_privilege('mcp_connector', p.oid, 'execute') $$,
  'no SECURITY DEFINER trigger function is executable by mcp_connector');

select is_empty(
  $$ select c.oid::regclass::text
       from pg_class c
      where c.relnamespace in ('public'::regnamespace, 'storage'::regnamespace, 'private'::regnamespace)
        and c.relkind in ('r', 'p', 'v', 'm')
        and (has_table_privilege('mcp_connector', c.oid, 'insert')
          or has_table_privilege('mcp_connector', c.oid, 'update')
          or has_table_privilege('mcp_connector', c.oid, 'delete')
          or has_table_privilege('mcp_connector', c.oid, 'truncate')) $$,
  'mcp_connector holds no write privilege on any table or view');

select is_empty(
  $$ select c.oid::regclass::text
       from pg_class c
      where c.relnamespace = 'public'::regnamespace
        and c.relkind in ('r', 'p', 'v', 'm')
        and has_any_column_privilege('mcp_connector', c.oid, 'select')
        and c.oid not in (
          'public.runs'::regclass, 'public.session_plans'::regclass,
          'public.session_plan_blocks'::regclass, 'public.session_plan_items'::regclass)
        and not exists (
          select 1 from pg_policy pol
           where pol.polrelid = c.oid and pol.polname = 'mcp connector reads none'
             and pol.polpermissive = false) $$,
  'every other public relation the role can select from, the plan, gym and record tables and food_log included, is closed to it by a restrictive false policy');

select * from finish();
rollback;
