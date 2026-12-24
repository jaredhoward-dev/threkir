-- Pins migration 20280606100000 (issue #1684 P5.8, decisions § 3275): the
-- nutrition plan read and set, and a body weight saved and never read back,
-- by a connected app.
--
--   1. A plan is made and followed from today, read back as the app has it,
--      replaced only at the edit level, within the plan form's bounds, and a
--      plan someone else wrote is refused.
--   2. A weight entry is saved once per request id, in kg or lb, within the
--      app's bounds, and the settings mirror follows. The targets follow it
--      exactly as they follow a weight saved in the app.
--   3. No reply and no error of the weight function holds a weight, and no
--      stored request does.
--   4. The switches, the consent, the page and the session are all needed.
begin;
select plan(56);
select tests.connector_on_newest_page();
create or replace function private.mcp_app_level() returns text
  language sql stable security definer set search_path = '' as $$ select current_setting('test.level') $$;
set local test.level = 'add';

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5d100000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@appweight.local', '', now(), now()),
  ('5d100000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@appweight.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now(), date_of_birth = date '1990-01-01', height_cm = 175, gender = 'male'
 where id::text like '5d100000-%';
insert into user_settings (user_id, prefs) values
  ('5d100000-0000-4000-8000-0000000000a1', '{"time_zone": "UTC", "locale": "en"}'),
  ('5d100000-0000-4000-8000-0000000000b2', '{"time_zone": "UTC"}')
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled) values ('mcp_food_write', true), ('mcp_food_log', true)
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('5d100000-0000-4000-8000-00000000005a', '5d100000-0000-4000-8000-0000000000a1', now(), now()),
  ('5d100000-0000-4000-8000-00000000005b', '5d100000-0000-4000-8000-0000000000b2', now(), now());
grant usage on schema extensions to mcp_connector;

create function pg_temp.as_app(p_who text default 'a1', p_client text default 'app-one') returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', '5d100000-0000-4000-8000-0000000000' || p_who, 'role', 'mcp_connector',
    'session_id', '5d100000-0000-4000-8000-00000000005' || left(p_who, 1), 'client_id', p_client)::text, true);
$$;
create function pg_temp.as_phone(p_who text default 'a1') returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', '5d100000-0000-4000-8000-0000000000' || p_who, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.today() returns date language sql as $$ select (now() at time zone 'UTC')::date $$;
-- The newest weight and the mirror, as the owner of the tables sees them.
create function pg_temp.held(p_who text default 'a1') returns text language sql security definer as $$
  select coalesce((select b.weight_kg::text from public.body_metrics b
                    where b.user_id = ('5d100000-0000-4000-8000-0000000000' || p_who)::uuid
                    order by b.recorded_at desc, b.created_at desc limit 1), 'none')
      || '/' || (select count(*) from public.body_metrics b where b.user_id = ('5d100000-0000-4000-8000-0000000000' || p_who)::uuid)
      || '/' || coalesce((select s.prefs ->> 'body_weight_kg' from public.user_settings s
                           where s.user_id = ('5d100000-0000-4000-8000-0000000000' || p_who)::uuid), 'none');
$$;
create function pg_temp.forget_weights() returns void language sql security definer as $$
  delete from public.body_metrics where user_id = '5d100000-0000-4000-8000-0000000000a1';
$$;
-- What a refused call says, to be searched for the weight it was sent.
create function pg_temp.refusal(p_payload jsonb) returns text language plpgsql as $$
declare
  v_message text; v_detail text; v_hint text; v_context text;
begin
  perform public.mcp_log_body_weight(p_payload);
  return 'saved';
exception when others then
  get stacked diagnostics v_message = message_text, v_detail = pg_exception_detail, v_hint = pg_exception_hint,
                          v_context = pg_exception_context;
  return concat_ws(' ', sqlstate, v_message, v_detail, v_hint, v_context);
end;
$$;
grant execute on all functions in schema pg_temp to public;

-- ── 1. The plan ──
select pg_temp.as_app();
set local role mcp_connector;
select is(mcp_nutrition_plan(), jsonb_build_object('date', pg_temp.today(), 'following', false, 'plan', null,
    'following_since', null, 'written_by_runner', null), 'with no plan followed the read says so');
select is(mcp_set_nutrition_plan('{"title":"  Base  ","target_calories":2400,"target_protein_g":140.04}'),
  '{"created":true,"changed":true,"previous":null,"plan":{"title":"Base","notes":null,"goal_phase":"maintain","target_calories":2400.0,"target_protein_g":140.0,"target_carbs_g":null,"target_fat_g":null,"training_calories":null,"training_carbs_g":null}}'::jsonb,
  'the first save makes a plan from the form''s fields');
select is(mcp_nutrition_plan() - 'plan', jsonb_build_object('date', pg_temp.today(), 'following', true,
    'following_since', pg_temp.today(), 'written_by_runner', true), 'and the runner follows it from today');
select is((mcp_nutrition_targets(pg_temp.today()) ->> 'source'), 'nutrition_plan', 'the day''s targets come from it');
select is((mcp_nutrition_targets(pg_temp.today()) #>> '{targets,calories,target}')::numeric, 2400::numeric, 'with its calories');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2600}') $$, 'MCPF1', null,
  'changing a plan the runner follows needs the edit level');
reset role;
set local test.level = 'edit';
set local role mcp_connector;
select is(mcp_set_nutrition_plan('{"title":"Base","target_calories":2600,"goal_phase":"build","notes":"More on long days","training_calories":3000}')
    - 'plan', '{"created":false,"changed":true,"previous":{"title":"Base","notes":null,"goal_phase":"maintain","target_calories":2400.0,"target_protein_g":140.0,"target_carbs_g":null,"target_fat_g":null,"training_calories":null,"training_carbs_g":null}}'::jsonb,
  'at the edit level the plan is replaced and the reply holds what it was');
select is(mcp_nutrition_plan() -> 'plan',
  '{"title":"Base","notes":"More on long days","goal_phase":"build","target_calories":2600.0,"target_protein_g":null,"target_carbs_g":null,"target_fat_g":null,"training_calories":3000.0,"training_carbs_g":null}'::jsonb,
  'a field left out is cleared, as the form saves every field');
select is(mcp_set_nutrition_plan('{"title":"Base","target_calories":2600,"goal_phase":"build","notes":"More on long days","training_calories":3000}')
    -> 'changed', 'false'::jsonb, 'the same plan again changes nothing');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":1199}') $$, 'MCPV1', null, 'calories start where the form does');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":12001}') $$, 'MCPV1', null, 'and end there');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base"}') $$, 'MCPV1', null, 'calories are needed');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":"2400"}') $$, 'MCPV1', null, 'as a number');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2400,"target_fat_g":-1}') $$, 'MCPV1', null, 'grams are not negative');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2400,"target_carbs_g":2001}') $$, 'MCPV1', null, 'nor past the form''s most');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2400,"training_calories":900}') $$, 'MCPV1', null, 'training calories keep the same bounds');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"   ","target_calories":2400}') $$, 'MCPV1', null, 'a title is needed');
select throws_ok($$ select mcp_set_nutrition_plan(jsonb_build_object('title', repeat('a', 121), 'target_calories', 2400)) $$, 'MCPV1', null, 'of at most 120 characters');
select throws_ok($$ select mcp_set_nutrition_plan(jsonb_build_object('title', 'Base', 'target_calories', 2400, 'notes', repeat('a', 1001))) $$, 'MCPV1', null, 'notes of at most 1000');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2400,"goal_phase":"bulk"}') $$, 'MCPV1', null, 'a phase the form does not have is refused');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2400,"progression":"weight_trend"}') $$, 'MCPV1', null, 'and a field it does not have');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2400,"author_id":"5d100000-0000-4000-8000-0000000000b2"}') $$, 'MCPV1', null, 'the owner cannot be named');
select throws_ok($$ select mcp_set_nutrition_plan(null) $$, 'MCPV1', null, 'and a payload is needed');
reset role;
select is((select count(*)::int from nutrition_plans where author_id = '5d100000-0000-4000-8000-0000000000a1'), 1,
  'no refusal left a plan, and the change made no second one');

-- Runner b follows a plan runner a wrote.
insert into nutrition_plan_assignments (plan_id, client_id, assigned_by, start_date, status)
select n.id, '5d100000-0000-4000-8000-0000000000b2', '5d100000-0000-4000-8000-0000000000b2', pg_temp.today() - 3, 'active'
  from nutrition_plans n where n.author_id = '5d100000-0000-4000-8000-0000000000a1';
select pg_temp.as_app('b2');
set local role mcp_connector;
select is(mcp_nutrition_plan() -> 'written_by_runner', 'false'::jsonb, 'a plan someone else wrote is read as theirs');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Mine now","target_calories":2000}') $$, 'MCPN1', null, 'and is not changed from a connected app');
reset role;
select is((select title from nutrition_plans where author_id = '5d100000-0000-4000-8000-0000000000a1'), 'Base', 'it stands');
delete from nutrition_plan_assignments where client_id = '5d100000-0000-4000-8000-0000000000b2';

-- An older plan followed until today ends yesterday, as the app's Follow ends it.
update nutrition_plan_assignments set start_date = pg_temp.today() - 5, end_date = pg_temp.today() - 1, status = 'ended'
 where client_id = '5d100000-0000-4000-8000-0000000000a1';
select pg_temp.as_app();
set local test.level = 'add';
set local role mcp_connector;
select is(mcp_set_nutrition_plan('{"title":"Taper","target_calories":2200}') -> 'created', 'true'::jsonb,
  'with no plan governing today a new one is made at the add level');
reset role;
select is((select count(*)::int from nutrition_plan_assignments
            where client_id = '5d100000-0000-4000-8000-0000000000a1' and status = 'active' and start_date = pg_temp.today()), 1,
  'and it is the one active assignment, from today');

-- ── 2. The weight ──
select pg_temp.forget_weights();
select pg_temp.as_app();
set local role mcp_connector;
select is(mcp_log_body_weight('{"request_id":"weigh-0001","amount":73.6,"unit":"kg"}'),
  jsonb_build_object('saved', true, 'repeated', false, 'date', pg_temp.today()), 'a weight is saved, and the reply holds none');
select is(pg_temp.held(), '73.60/1/73.60', 'one entry, and the mirror every estimate reads follows it');
select is(mcp_log_body_weight('{"request_id":"weigh-0001","amount":73.6,"unit":"kg"}') -> 'repeated', 'true'::jsonb, 'the same request again is a repeat');
select is(pg_temp.held(), '73.60/1/73.60', 'and saves nothing');
select throws_like($$ select mcp_log_body_weight('{"request_id":"weigh-0001","amount":80,"unit":"kg"}') $$,
  'This request_id already saved a weight entry with another amount%', 'the same id for another amount is refused');
select is(mcp_log_body_weight('{"request_id":"weigh-0002","amount":187.3,"unit":"lb"}') -> 'repeated', 'false'::jsonb, 'pounds are taken');
select is(pg_temp.held(), '84.96/2/84.96', 'and kept as kilograms, a second entry in the series');
reset role;

-- Targets follow it exactly as they follow a weight saved in the app.
update nutrition_plan_assignments set status = 'ended', end_date = pg_temp.today() - 1, start_date = pg_temp.today() - 5
 where client_id = '5d100000-0000-4000-8000-0000000000a1';
create temp table seen (k text primary key, v jsonb);
grant all on seen to public;
select pg_temp.as_app();
set local role mcp_connector;
insert into seen select 'app', mcp_nutrition_targets(pg_temp.today()) -> 'targets';
reset role;
select pg_temp.forget_weights();
select pg_temp.as_phone();
set local role authenticated;
insert into body_metrics (user_id, weight_kg) values ('5d100000-0000-4000-8000-0000000000a1', 84.96);
reset role;
select pg_temp.as_app();
set local role mcp_connector;
insert into seen select 'phone', mcp_nutrition_targets(pg_temp.today()) -> 'targets';
select ok((select v from seen where k = 'app') is not null and (select v from seen where k = 'app') <> 'null'::jsonb,
  'with a weight saved by the app the day has targets from body metrics');
select is((select v from seen where k = 'app'), (select v from seen where k = 'phone'),
  'the same targets as for that weight saved in Threkir');
insert into seen select 'before', mcp_nutrition_targets(pg_temp.today()) #> '{targets,calories,target}';
select mcp_log_body_weight('{"request_id":"weigh-0003","amount":95,"unit":"kg"}');
select ok((mcp_nutrition_targets(pg_temp.today()) #>> '{targets,calories,target}')::numeric > (select (v #>> '{}')::numeric from seen where k = 'before'),
  'and a heavier entry moves the calorie target at once');

-- ── 3. No weight in any reply or error ──
select is((select string_agg(pg_temp.refusal(p.payload), ' | ') ~ '(73\.6|187\.3|9393|63\.7|0737|84\.9|33\.38)'
             from (values
               ('{"request_id":"weigh-0003","amount":187.3,"unit":"kg"}'::jsonb),
               ('{"request_id":"leak-00001","amount":9393.9,"unit":"kg"}'),
               ('{"request_id":"leak-00001","amount":-63.7,"unit":"kg"}'),
               ('{"request_id":"leak-00001","amount":0.0737,"unit":"lb"}'),
               ('{"request_id":"leak-00001","amount":"73.6","unit":"kg"}'),
               ('{"request_id":"leak-00001","amount":73.6,"unit":"stone"}'),
               ('{"request_id":"leak-00001","amount":73.6}'),
               ('{"request_id":"leak 73.6","amount":73.6,"unit":"kg"}'),
               ('{"amount":73.6,"unit":"kg"}'),
               ('{"request_id":"leak-00001","amount":73.6,"unit":"kg","weight_kg":73.6}'),
               ('{"request_id":"leak-00001","amount":1e400,"unit":"kg"}'),
               ('{"request_id":"leak-00001","amount":[73.6],"unit":"kg"}')) as p(payload)),
  false, 'no refusal says the weight it was sent, or one already held');
select is((select count(*)::int from (values
               ('{"request_id":"leak-00001","amount":19.99,"unit":"kg"}'::jsonb),
               ('{"request_id":"leak-00001","amount":250.01,"unit":"kg"}'),
               ('{"request_id":"leak-00001","amount":44,"unit":"lb"}'),
               ('{"request_id":"leak-00001","amount":552,"unit":"lb"}')) as p(payload)
            where pg_temp.refusal(p.payload) like 'MCPV1 amount must be a number within what Threkir keeps as a body weight%'), 4,
  'the bounds are the app''s own, 20 to 250 kg, in either unit');
reset role;
select is((select count(*)::int from information_schema.columns
            where table_schema = 'private' and table_name = 'mcp_body_weight_requests'
              and column_name not in ('user_id', 'client_id', 'request_id', 'body_metric_id', 'created_at')), 0,
  'a stored request holds which entry it made and no weight');
select ok(not has_table_privilege('mcp_connector', 'public.body_metrics', 'select')
  and not has_table_privilege('mcp_connector', 'private.mcp_body_weight_requests', 'select')
  and not has_table_privilege('authenticated', 'private.mcp_body_weight_requests', 'select'),
  'the connector reads neither the weights nor the requests');

-- The limit of a day.
select pg_temp.as_app();
set local role mcp_connector;
select is(mcp_log_body_weight('{"request_id":"weigh-0004","amount":95,"unit":"kg"}') -> 'repeated', 'false'::jsonb, 'a fourth entry');
select is(mcp_log_body_weight('{"request_id":"weigh-0005","amount":95,"unit":"kg"}') -> 'repeated', 'false'::jsonb, 'and a fifth');
select throws_ok($$ select mcp_log_body_weight('{"request_id":"weigh-0006","amount":95,"unit":"kg"}') $$, 'MCPL1', null, 'the sixth of a day is refused');
select is(mcp_log_body_weight('{"request_id":"weigh-0005","amount":95,"unit":"kg"}') -> 'repeated', 'true'::jsonb, 'a retry of a saved one still answers');

-- ── 4. What it needs ──
reset role;
select is((select count(*)::int from body_metrics where user_id = '5d100000-0000-4000-8000-0000000000a1'), 4,
  'each saved entry is a row of the series, and the refused sixth and the retry are not');
select ok(not has_function_privilege('authenticated', 'public.mcp_log_body_weight(jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'public.mcp_set_nutrition_plan(jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.mcp_nutrition_plan()', 'execute')
  and not has_function_privilege('service_role', 'private.purge_stale_mcp_body_weight_requests()', 'execute'),
  'the functions are the connector''s own');
update private.feature_flags set enabled = false where name = 'mcp_food_write';
set local role mcp_connector;
select throws_ok($$ select mcp_log_body_weight('{"request_id":"gate-00001","amount":70,"unit":"kg"}') $$, 'MCPF1',
  'Changing the nutrition plan or saving a weight entry from a connected app is not switched on.', 'the write switch is needed');
select throws_ok($$ select mcp_set_nutrition_plan('{"title":"Base","target_calories":2400}') $$, 'MCPF1', null, 'for the plan too');
select ok(mcp_nutrition_plan() is not null, 'while the plan is still read');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_food_write';
set local test.level = 'read';
set local role mcp_connector;
select throws_ok($$ select mcp_log_body_weight('{"request_id":"gate-00002","amount":70,"unit":"kg"}') $$, 'MCPF1', null, 'a read-only app saves no weight');
reset role;
set local test.level = 'add';
update private.mcp_body_weight_requests set created_at = now() - interval '31 days' where request_id = 'weigh-0001';
select is(private.purge_stale_mcp_body_weight_requests() || ' ' || (select command from cron.job where jobname = 'purge-stale-mcp-body-weight-requests'),
  '1 select private.purge_stale_mcp_body_weight_requests()', 'request ids are purged after 30 days');
update user_profiles set health_data_consent_at = null where id = '5d100000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select throws_ok($$ select mcp_log_body_weight('{"request_id":"gate-00003","amount":70,"unit":"kg"}') $$, 'MCPF1',
  'Turn on health data consent in Threkir to change the nutrition plan or save a weight entry from a connected app.',
  'without health data consent nothing is saved');
select is(mcp_nutrition_plan(), null::jsonb, 'and nothing is read');

select * from finish();
rollback;
