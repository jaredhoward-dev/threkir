-- Pins migration 20280604100000 (issue #1684 P4.6; decisions § 3283): a
-- connected app logs a follow-along session the runner finished.
--
--   1. Adherence is the app's. The three figures below are the ones
--      functions/mcp/session_log_tools.test.ts gets out of the web's
--      computeSessionAdherence for this same plan.
--   2. The workout is the row the follow-along runner writes: private, titled by
--      the plan's discipline, with the session keys and one set per step done.
--   3. A repeated request_id returns the first session; other content is refused.
--   4. Each payload rule is refused and leaves nothing behind.
--   5. An overlap is refused, and undo_gym_workout takes a logged session back.
--   6. The switch off and a revoked connection refuse; only mcp_connector and
--      service_role may call it.
begin;
select plan(29);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3d400000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpsessionlog.local', '', now(), now()),
  ('3d400000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpsessionlog.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_gym_log_write', true)
  on conflict (name) do update set enabled = excluded.enabled;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3d400000-0000-4000-8000-00000000005a', '3d400000-0000-4000-8000-0000000000a1', now(), now());

insert into session_plans (id, author_id, title, discipline) values
  ('3d400000-0000-4000-8000-000000000301', '3d400000-0000-4000-8000-0000000000a1', 'Core, 15 min', ' pilates '),
  ('3d400000-0000-4000-8000-000000000401', '3d400000-0000-4000-8000-0000000000b2', 'Not mine', null);
insert into session_plan_blocks (id, plan_id, position, rounds, rest_between_s) values
  ('3d400000-0000-4000-8000-000000000302', '3d400000-0000-4000-8000-000000000301', 0, 2, 10);
insert into session_plan_items (id, plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, repeats, rest_s) values
  ('3d400000-0000-4000-8000-00000000030a', '3d400000-0000-4000-8000-000000000301', '3d400000-0000-4000-8000-000000000302', 0, 'Side plank', 'hold', 30, null, true, 3, 5),
  ('3d400000-0000-4000-8000-00000000030b', '3d400000-0000-4000-8000-000000000301', '3d400000-0000-4000-8000-000000000302', 1, '', 'rest', 20, null, false, 1, null),
  ('3d400000-0000-4000-8000-00000000030c', '3d400000-0000-4000-8000-000000000301', '3d400000-0000-4000-8000-000000000302', 2, 'Glute bridge', 'reps', null, 10, false, 1, null),
  ('3d400000-0000-4000-8000-00000000030d', '3d400000-0000-4000-8000-000000000301', null, 3, 'Cat cow', 'flow', 60, null, false, 1, null),
  ('3d400000-0000-4000-8000-00000000040a', '3d400000-0000-4000-8000-000000000401', null, 0, 'Pigeon', 'hold', 60, null, false, 1, null);

create temporary table ids (k text primary key, v uuid) on commit drop;
grant all on ids to mcp_connector, authenticated;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"3d400000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d400000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'revoked' then '{"sub":"3d400000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d400000-0000-4000-8000-0000000000ff","client_id":"c1"}'
  end, true);
$$;

-- `p_over` replaces top-level fields of a session every rule accepts.
create function pg_temp.session(p_request text, p_over jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object(
    'request_id', p_request, 'plan_id', '3d400000-0000-4000-8000-000000000301',
    'started_at', '2024-03-04T07:00:00Z', 'duration_s', 900,
    'steps', '[{"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 12}]'::jsonb) || p_over;
$$;

create function pg_temp.workouts_of_a() returns integer language sql as $$
  select count(*)::integer from public.gym_workouts where user_id = '3d400000-0000-4000-8000-0000000000a1';
$$;

grant usage on schema extensions to mcp_connector;

-- ── 1. Adherence ──
select pg_temp.act_as('app');
set local role mcp_connector;
select is((select row(completed_steps, total_steps, adherence)::text from mcp_log_session(pg_temp.session('pgtap-slog-0001', '{
  "started_at": "2024-03-01T07:00:00Z",
  "steps": [{"item_id": "3d400000-0000-4000-8000-00000000030d", "completed": 1},
            {"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 12},
            {"item_id": "3d400000-0000-4000-8000-00000000030c", "completed": 2}]}'))),
  '(15,15,completed)', 'every step done: two rounds, three repeats and both sides are all counted');
insert into ids select 'eighty', id from mcp_log_session(pg_temp.session('pgtap-slog-0002', '{"started_at": "2024-03-02T07:00:00Z"}'));
select is((select row(completed_steps, total_steps, adherence)::text
             from mcp_log_session(pg_temp.session('pgtap-slog-0002', '{"started_at": "2024-03-02T07:00:00Z"}'))),
  '(12,,completed)', 'a repeat reads the session back without the plan''s total');
reset role;
select is((select row(count(*) filter (where r ->> 'status' = 'completed'), 15, g.metadata ->> 'session_adherence')::text
             from gym_workouts g, jsonb_array_elements(g.metadata -> 'session_step_results') r
            where g.id = (select v from ids where k = 'eighty') group by g.id),
  '(12,15,completed)', 'exactly 80 % of the steps reads as completed');
set local role mcp_connector;
select is((select row(completed_steps, total_steps, adherence)::text from mcp_log_session(pg_temp.session('pgtap-slog-0003', '{
  "started_at": "2024-03-03T07:00:00Z",
  "steps": [{"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 11, "skipped": 1}]}'))),
  '(11,15,partial)', 'one step short of 80 % reads as partial');
reset role;

-- ── 2. The row the follow-along runner writes ──
select is((select row(title, is_public, duration_s, set_count)::text from gym_workouts where id = (select v from ids where k = 'eighty')),
  '(pilates,f,900,12)', 'private, titled by the discipline, one set per step done');
select is((select metadata - 'session_step_results' from gym_workouts where id = (select v from ids where k = 'eighty')),
  '{"session_plan_id": "3d400000-0000-4000-8000-000000000301", "session_adherence": "completed", "session_discipline": "pilates"}'::jsonb,
  'the session keys are the app''s');
select is((select metadata -> 'session_step_results' -> 0 from gym_workouts where id = (select v from ids where k = 'eighty')),
  '{"item_id": "3d400000-0000-4000-8000-00000000030a", "movement_name": "Side plank", "kind": "hold", "target_duration_s": 30, "status": "completed"}'::jsonb,
  'a step result names its item, as the app writes it');
select is((select row(count(*), count(*) filter (where r ->> 'status' = 'skipped'))::text
             from gym_workouts g, jsonb_array_elements(g.metadata -> 'session_step_results') r
            where g.user_id = '3d400000-0000-4000-8000-0000000000a1' and g.started_at = '2024-03-03T07:00:00Z'),
  '(12,1)', 'a skipped step is recorded as skipped and logs no set');
select is((select row(exercise_name, duration_s, reps, set_type)::text from gym_sets
            where workout_id = (select v from ids where k = 'eighty') and set_index = 0),
  '("Side plank",30,,working)', 'a set carries the movement and its time');

-- ── 3. Retry ──
select is(pg_temp.workouts_of_a(), 3, 'the repeat logged nothing new');
select pg_temp.act_as('app');
set local role mcp_connector;
select throws_ok($$ select mcp_log_session(pg_temp.session('pgtap-slog-0002')) $$,
  'MCPV1', 'this request_id already logged something else; send a new request_id for a new session',
  'the same request_id with other content is refused');

-- ── 4. Payload rules ──
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"adherence": "completed"}')) $$,
  'session: unknown field "adherence"%', 'adherence cannot be sent');
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"steps": [{"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 1, "status": "completed"}]}')) $$,
  'steps[1]: unknown field "status"%', 'nor a status on a step');
select throws_ok($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"plan_id": "3d400000-0000-4000-8000-000000000401"}')) $$,
  'MCPN1', null, 'another runner''s plan is refused');
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"steps": [{"item_id": "3d400000-0000-4000-8000-00000000030b", "completed": 1}]}')) $$,
  'session: steps[1].item_id is not a movement of this plan%', 'a rest is not a step that counts');
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"steps": [{"item_id": "3d400000-0000-4000-8000-00000000040a", "completed": 1}]}')) $$,
  'session: steps[1].item_id is not a movement of this plan%', 'nor an item of another plan');
select throws_ok($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"steps": [{"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 13}]}')) $$,
  'MCPV1', null, 'more steps than the item makes are refused');
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"steps": [{"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 8, "skipped": 5}]}')) $$,
  'session: steps[1] must count between 1 and 12 step(s)%', 'done and skipped together cannot pass the item''s steps');
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"steps": [{"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 1}, {"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 1}]}')) $$,
  'session: steps[2] repeats an item%', 'an item listed twice is refused');
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0010', '{"steps": [{"item_id": "3d400000-0000-4000-8000-00000000030a", "completed": 0, "skipped": 12}]}')) $$,
  'session: no step was done%', 'a session with nothing done is not logged');

-- ── 5. Overlap and undo ──
select throws_like($$ select mcp_log_session(pg_temp.session('pgtap-slog-0020', '{"started_at": "2024-03-02T07:05:00Z"}')) $$,
  'a workout or session is already logged at that time%', 'an overlap with a logged session is refused');
reset role;
select is(pg_temp.workouts_of_a(), 3, 'no refused log left a workout behind');
select is((select count from rate_limits where user_id = '3d400000-0000-4000-8000-0000000000a1' and bucket = 'mcp_gym_workout_create_day'),
  3, 'or spent one of the day''s logs, which gym workouts share');
select pg_temp.act_as('app');
set local role mcp_connector;
select is((select workout_id from mcp_undoable_gym_workouts(array(select v from ids where k = 'eighty'))), (select v from ids where k = 'eighty'),
  'the app is told it can take back a session it logged');
select lives_ok($$ select mcp_undo_gym_workout((select v from ids where k = 'eighty')) $$, 'undo_gym_workout takes a logged session back');
reset role;
select is((select count(*)::integer from gym_workouts where id = (select v from ids where k = 'eighty')), 0, 'and it is gone from the log');

-- ── 6. Switch, revoked connection, grants ──
update private.feature_flags set enabled = false where name = 'mcp_gym_log_write';
select pg_temp.act_as('app');
set local role mcp_connector;
select throws_ok($$ select mcp_log_session(pg_temp.session('pgtap-slog-0041')) $$, 'MCPF1',
  'Logging gym workouts from a connected app is not switched on.', 'the gym log switch off refuses a session');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_gym_log_write';
select pg_temp.act_as('revoked');
set local role mcp_connector;
select throws_ok($$ select mcp_log_session(pg_temp.session('pgtap-slog-0042')) $$, 'MCPF1',
  'Access to Threkir was revoked or has expired; reconnect the connector.', 'a revoked connection cannot log');
reset role;
select is(
  array(select r::text from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r, 'public.mcp_log_session(jsonb)', 'execute') order by 1),
  array['mcp_connector', 'service_role'], 'only the connector and the service role may call it');

select * from finish();
rollback;
