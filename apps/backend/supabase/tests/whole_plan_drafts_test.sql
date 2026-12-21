-- Whole training plans: graded in SQL, drafted by a connected app, started
-- only by the runner in the app (migration 20280312100000, decisions § 3115,
-- issue #1672 C3 and J3).
begin;
select plan(43);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@wholeplan.local', '', now(), now()),
  ('3e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@wholeplan.local', '', now(), now()),
  ('3e000000-0000-4000-8000-0000000000c3', 'authenticated', 'authenticated', 'coach@wholeplan.local', '', now(), now());
select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_training_write', true)
  on conflict (name) do update set enabled = true;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('3e000000-0000-4000-8000-00000000005a', '3e000000-0000-4000-8000-0000000000a1', now(), now()),
  ('3e000000-0000-4000-8000-00000000005b', '3e000000-0000-4000-8000-0000000000b2', now(), now());
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at)
values ('3e000000-0000-4000-8000-0000000000c3', '3e000000-0000-4000-8000-0000000000a1', 'active', 'wholeplan-tok', now());

-- Four weeks at 10 km.
insert into runs (user_id, started_at, duration_s, distance_m, source, activity_type)
select '3e000000-0000-4000-8000-0000000000a1', now() - make_interval(days => 7 * w + d), 1800, 5000, 'app', 'run'
  from generate_series(0, 3) w, unnest(array[1, 3]) d;

-- The coach's plan runs through the next month.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, assigned_by_coach_id)
values ('3e000000-0000-4000-8000-000000000001', '3e000000-0000-4000-8000-0000000000a1', 'Coach block', 'distance_10k', 10000,
        current_date - 7, current_date + 30, 3, 'active', '3e000000-0000-4000-8000-0000000000c3');

-- B has no running history and a plan whose name mentions heart rate.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status)
values ('3e000000-0000-4000-8000-000000000002', '3e000000-0000-4000-8000-0000000000b2', 'Heart rate base', 'distance_10k', 10000,
        current_date - 3, current_date + 30, 3, 'active');

create temporary table t (k text primary key, r jsonb) on commit drop;
grant all on t to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;

-- Two weeks from `start`, two easy runs a week of `metres` / 2 each.
create function pg_temp.payload(p_name text, p_start date, p_metres numeric) returns jsonb
language sql as $$
  select jsonb_build_object(
    'plan', jsonb_build_object('name', p_name, 'goal_event', 'distance_10k', 'goal_distance_m', 10000,
                               'start_date', p_start, 'end_date', p_start + 13, 'days_per_week', 3),
    'weeks', (select jsonb_agg(jsonb_build_object(
                'week_index', w, 'phase', 'base', 'target_volume_m', p_metres,
                'workouts', jsonb_build_array(
                  jsonb_build_object('scheduled_date', p_start + 7 * w, 'kind', 'easy', 'target_distance_m', p_metres / 2),
                  jsonb_build_object('scheduled_date', p_start + 7 * w + 3, 'kind', 'easy', 'target_distance_m', p_metres / 2)))
                order by w)
                from generate_series(0, 1) w));
$$;
insert into t values
  ('big', pg_temp.payload('Too big', current_date + 1, 40000)),
  ('new', pg_temp.payload('New block', current_date + 1, 10000)),
  ('later', pg_temp.payload('Later', current_date + 40, 10000)),
  ('trim', pg_temp.payload('Trim', current_date + 5, 10000)),
  ('tossed', pg_temp.payload('Tossed', current_date + 60, 10000)),
  ('b_new', pg_temp.payload('B block', current_date + 1, 10000)),
  ('far', pg_temp.payload('Far', current_date + 100, 10000));
-- Seven 40 km days a week, and a week with a session nobody can measure.
insert into t select 'huge', jsonb_set(r, '{weeks}', (
  select jsonb_agg(w || jsonb_build_object('workouts', (
           select jsonb_agg(jsonb_build_object('scheduled_date', current_date + 100 + 7 * (w ->> 'week_index')::int + d,
                                               'kind', 'easy', 'target_distance_m', 40000))
             from generate_series(0, 6) d)))
    from jsonb_array_elements(r -> 'weeks') w)) from t where k = 'far';
insert into t select 'vague', jsonb_set(r, '{weeks,0,workouts,0}', jsonb_build_object('scheduled_date', current_date + 100, 'kind', 'tempo', 'notes', 'Run hard'))
  from t where k = 'far';

set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
set local role mcp_connector;

-- ── 1. The grader on a whole plan ──
insert into t select 'big_r', mcp_draft_training_plan((select r -> 'plan' from t where k = 'big'), (select r -> 'weeks' from t where k = 'big'), 'replace', 'req-big-0001');
select is((select r ->> 'verdict' from t where k = 'big_r'), 'refused', 'a first week four times the last four is refused');
select ok((select r -> 'draft_id' = 'null'::jsonb and r -> 'reasons' @> '[{"code":"week_load_high","week":1}]' from t where k = 'big_r'), 'nothing is stored, and the week is named');

insert into t select 'clash', mcp_draft_training_plan((select r -> 'plan' from t where k = 'new'), (select r -> 'weeks' from t where k = 'new'), 'refuse', 'req-clash-001');
select ok((select r ->> 'verdict' = 'refused' and r -> 'reasons' @> '[{"code":"overlaps_plan","name":"Coach block"}]' from t where k = 'clash'), 'an overlap the runner did not decide on is refused, naming the plan');

insert into t select 'replace', mcp_draft_training_plan((select r -> 'plan' from t where k = 'new'), (select r -> 'weeks' from t where k = 'new'), 'replace', 'req-replace-1');
select is((select r ->> 'verdict' from t where k = 'replace'), 'confirm', 'replacing a plan needs a clear yes');
select ok((select r -> 'reasons' @> '[{"code":"replaces_plan","coach":true}]' and r -> 'replaces' @> '[{"name":"Coach block","action":"replace","coach":true}]' from t where k = 'replace'), 'the draft says which plan it ends and that a coach set it');
select is((select (r ->> 'hidden_activities')::int from t where k = 'replace'), 0, 'with every run visible, it counts none hidden');
select is((select jsonb_array_length(r -> 'weeks') from t where k = 'replace'), 2, 'the reply lists each week');

-- ── 2. The connector cannot start it ──
select throws_ok(
  $$ select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'replace'), true, true) $$,
  '42501', null, 'the connector''s role cannot start a plan');
reset role;
select is((select count(*)::int from training_plans where user_id = '3e000000-0000-4000-8000-0000000000a1'), 1, 'drafting created no plan');
select ok((select status = 'open' and client_id = 'claude-a' and request_id = 'req-replace-1' from training_plan_drafts where id = (select (r ->> 'draft_id')::uuid from t where k = 'replace')), 'the draft is stored open, with the app that drafted it');

-- A token from a connected app is refused even with the authenticated role.
set local role authenticated;
select throws_ok(
  $$ select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'replace'), true, true) $$,
  '42501', null, 'a connected app''s token cannot start a plan');

-- ── 3. The runner starts it in the app ──
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select throws_ok(
  $$ select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'replace'), true) $$,
  'PLND1', 'start_drafted_plan: no plan draft of yours has that id', 'another runner cannot start it');
select is((select count(*)::int from training_plan_drafts), 0, 'or read it');

set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is((select count(*)::int from training_plan_drafts), 1, 'the runner reads their own draft');
select throws_ok(
  $$ select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'replace')) $$,
  'PLND1', 'start_drafted_plan: show the runner the warnings and ask for a yes first', 'a draft with a warning needs the yes');

insert into t select 'coach', start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'replace'), true);
select ok((select r ->> 'outcome' = 'sent_to_coach' and r -> 'plan_id' = 'null'::jsonb from t where k = 'coach'), 'replacing a coach''s plan goes to the coach first');
reset role;
select is((select status from training_plans where id = '3e000000-0000-4000-8000-000000000001'), 'active', 'and the coach''s plan stays');
select is((select count(*)::int from notifications where user_id = '3e000000-0000-4000-8000-0000000000c3' and kind = 'plan_ai_edit' and plan_id = '3e000000-0000-4000-8000-000000000001'), 1, 'the coach is told');

update notifications set read_at = now() where user_id = '3e000000-0000-4000-8000-0000000000c3';
set local role authenticated;
insert into t select 'started', start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'replace'), true, true);
select is((select r ->> 'outcome' from t where k = 'started'), 'started', 'the runner can start it themselves');
reset role;
select is((select status from training_plans where id = '3e000000-0000-4000-8000-000000000001'), 'abandoned', 'which ends the plan it said it would');
select is((select count(*)::int from notifications where user_id = '3e000000-0000-4000-8000-0000000000c3' and read_at is null), 0,
  'the coach, already sent it, is not notified a second time');
select ok((select p.status = 'active' and p.name = 'New block' and p.start_date = current_date + 1
             and (select count(*) from plan_workouts wo join plan_weeks w on w.id = wo.week_id where w.plan_id = p.id) = 4
             from training_plans p where p.id = (select (r ->> 'plan_id')::uuid from t where k = 'started')), 'the new plan is written whole');
select ok((select status = 'started' and plan_id = (select (r ->> 'plan_id')::uuid from t where k = 'started') from training_plan_drafts where id = (select (r ->> 'draft_id')::uuid from t where k = 'replace')), 'the draft records the plan it became');
set local role authenticated;
select ok((select (r -> 'repeated')::boolean and r ->> 'plan_id' = (select r ->> 'plan_id' from t where k = 'started') from (select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'replace'), true, true) as r) x), 'starting it again answers the same plan');
reset role;
select is((select count(*)::int from training_plans where user_id = '3e000000-0000-4000-8000-0000000000a1'), 2, 'and writes no second one');

-- ── 4. Expired, changed and discarded drafts ──
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
set local role mcp_connector;
insert into t select 'later_r', mcp_draft_training_plan((select r -> 'plan' from t where k = 'later'), (select r -> 'weeks' from t where k = 'later'), 'refuse', 'req-later-001');
select is((select r ->> 'verdict' from t where k = 'later_r'), 'ok', 'a plan clear of other plans, within the runner''s volume, is ok');
reset role;
update training_plan_drafts set expires_at = now() - interval '1 second' where id = (select (r ->> 'draft_id')::uuid from t where k = 'later_r');
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
set local role authenticated;
select throws_ok(
  $$ select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'later_r'), true) $$,
  'PLND1', 'start_drafted_plan: this draft has expired', 'an expired draft cannot be started');

set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
set local role mcp_connector;
insert into t select 'trim_r', mcp_draft_training_plan((select r -> 'plan' from t where k = 'trim'), (select r -> 'weeks' from t where k = 'trim'), 'trim', 'req-trim-0001');
select ok((select r ->> 'verdict' = 'confirm' and r -> 'reasons' @> '[{"code":"trims_plan","name":"New block"}]' from t where k = 'trim_r'), 'ending a plan early needs a clear yes too');
reset role;
update training_plans set name = 'New block, renamed' where id = (select (r ->> 'plan_id')::uuid from t where k = 'started');
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
set local role authenticated;
select throws_ok(
  $$ select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'trim_r'), true) $$,
  'PLND1', 'start_drafted_plan: one of your plans changed since this was drafted', 'a plan that changed since the draft refuses it');

set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
set local role mcp_connector;
insert into t select 'tossed_r', mcp_draft_training_plan((select r -> 'plan' from t where k = 'tossed'), (select r -> 'weeks' from t where k = 'tossed'), 'refuse', 'req-tossed-01');
select is((select r ->> 'status' from (select mcp_discard_training_plan_draft((select (r ->> 'draft_id')::uuid from t where k = 'tossed_r')) as r) x), 'discarded', 'the connector can discard its draft');
select ok((select (r -> 'repeated')::boolean and r ->> 'draft_id' = (select r ->> 'draft_id' from t where k = 'tossed_r') from (select mcp_draft_training_plan((select r -> 'plan' from t where k = 'tossed'), (select r -> 'weeks' from t where k = 'tossed'), 'refuse', 'req-tossed-01') as r) x), 'a retried draft answers the first one');
select throws_ok(
  $$ select mcp_draft_training_plan((select r -> 'plan' from t where k = 'later'), (select r -> 'weeks' from t where k = 'later'), 'refuse', 'req-tossed-01') $$,
  'MCPV1', 'This request_id was used for a different plan; send a new request_id.', 'a request_id reused for another plan is refused');
select throws_ok(
  $$ select mcp_draft_training_plan((select r -> 'plan' from t where k = 'later'),
       jsonb_build_array(jsonb_build_object('week_index', 0, 'workouts', jsonb_build_array(jsonb_build_object(
         'scheduled_date', current_date + 41, 'kind', 'easy', 'target_hr_max_bpm', 150)))), 'refuse', 'req-hr-000001') $$,
  'MCPV1', 'A workout has no field "target_hr_max_bpm"; heart-rate targets are not set from here.', 'a heart-rate target is refused');
reset role;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
set local role authenticated;
select throws_ok(
  $$ select start_drafted_plan((select (r ->> 'draft_id')::uuid from t where k = 'tossed_r'), true) $$,
  'PLND1', 'start_drafted_plan: this draft was discarded', 'a discarded draft cannot be started');

-- ── 5. The app's own create is the runner's choice ──
select lives_ok(
  $$ select create_training_plan((select r -> 'plan' from t where k = 'big') || '{"name":"Chosen in the app","start_date":"2099-01-05","end_date":"2099-01-18"}',
       (select jsonb_agg(w || jsonb_build_object('workouts', (select jsonb_agg(wo || jsonb_build_object('scheduled_date', '2099-01-05'::date + (wo ->> 'scheduled_date')::date - (current_date + 1))) from jsonb_array_elements(w -> 'workouts') wo))) from jsonb_array_elements((select r -> 'weeks' from t where k = 'big')) w)) $$,
  'the app''s own create is not refused on load, which its ramp check shows');
select is((select r ->> 'verdict' from (select grade_training_plan((select r -> 'plan' from t where k = 'big'), (select r -> 'weeks' from t where k = 'big'), 'replace') as r) x), 'refused',
  'and grade_training_plan gives the app the same grade Claude''s draft gets');
select lives_ok(
  $$ select create_training_plan((select r -> 'plan' from t where k = 'trim'), (select r -> 'weeks' from t where k = 'trim'), 'replace') $$,
  'replace from the overlap dialog is the runner''s yes, as from older builds');
reset role;

-- ── 6. Caps, unmeasured load and heart rate (runner B, no history) ──
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005b","client_id":"claude-b"}';
set local role mcp_connector;
select ok((select r ->> 'verdict' = 'refused' and r -> 'reasons' @> '[{"code":"week_over_cap"}]'
             from (select mcp_draft_training_plan((select r -> 'plan' from t where k = 'huge'), (select r -> 'weeks' from t where k = 'huge'), 'refuse', 'req-huge-0001') as r) x),
  'with no history to compare, 280 km a week is still refused');
select ok((select r -> 'reasons' @> '[{"code":"untargeted_workout","level":"unknown"}]'
             from (select mcp_draft_training_plan((select r -> 'plan' from t where k = 'vague'), (select r -> 'weeks' from t where k = 'vague'), 'refuse', 'req-vague-001') as r) x),
  'a session with no distance, duration or steps is unknown load');
select throws_ok(
  $$ select mcp_draft_training_plan((select r -> 'plan' from t where k = 'far') || '{"name":"HR zone 2 block"}', (select r -> 'weeks' from t where k = 'far'), 'refuse', 'req-hrname-01') $$,
  'MCPV1', 'The plan''s name and notes cannot mention heart rate.', 'a plan name about heart rate is refused');
select throws_ok(
  $$ select mcp_draft_training_plan((select r -> 'plan' from t where k = 'far'),
       jsonb_set((select r -> 'weeks' from t where k = 'far'), '{0,workouts,0,structure}', '{"steady": {"distance_m": 5000, "pace": "keep HR under 150"}}'),
       'refuse', 'req-hrstep-01') $$,
  'MCPV1', 'A workout''s notes, race name and steps cannot set heart-rate targets.', 'a step label about heart rate is refused');
insert into t select 'b_replace', mcp_draft_training_plan((select r -> 'plan' from t where k = 'b_new'), (select r -> 'weeks' from t where k = 'b_new'), 'replace', 'req-bnew-0001');
select ok((select r -> 'replaces' -> 0 -> 'name' = 'null'::jsonb and (r -> 'replaces' -> 0 -> 'name_withheld')::boolean
                  and r::text !~* 'heart rate base' from t where k = 'b_replace'),
  'a plan it would end whose name mentions heart rate is named to Claude only as withheld');
reset role;

-- ── 6. Off is off ──
update private.feature_flags set enabled = false where name = 'mcp_training_write';
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
set local role mcp_connector;
select throws_ok(
  $$ select mcp_draft_training_plan((select r -> 'plan' from t where k = 'later'), (select r -> 'weeks' from t where k = 'later'), 'refuse', 'req-off-00001') $$,
  'MCPF1', null, 'with the switch off nothing is drafted');
reset role;

select * from finish();
rollback;
