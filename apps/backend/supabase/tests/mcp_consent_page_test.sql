-- Pins 20280410100000 (issue #1684 P0.6, decisions § 3189): a connected
-- app gets only what the consent page it was approved on listed, by calling the
-- database with its token as well as through the tools.
--
--   1. No version on record is the oldest page.
--   2. Only the runner's own session records one, for a request Auth has
--      approved for them, and only a version that exists.
--   3. The newer page opens the rest, for that app and that runner alone.
--   4. A revoked, re-granted, too-new or older-page approval opens nothing new.
--   5. Every table and function the role can reach asks the page, by the
--      catalogue, so one added later without it fails here.
--
-- And 20280729400000 (decisions § 3571): page 5 is the newest, an app approved
-- on page 4 keeps what page 4 listed, and Threkir's question in the chat is
-- for an app approved on page 5 alone.
begin;
select plan(50);

-- A connects two apps; B connects the first of them too.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5c000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcppage.local', '', now(), now()),
  ('5c000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcppage.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now()
 where id in ('5c000000-0000-4000-8000-0000000000a1', '5c000000-0000-4000-8000-0000000000b2');
insert into private.feature_flags (name, enabled)
select n, true from unnest(array['mcp_food_log', 'mcp_food_write', 'mcp_goal_write', 'mcp_gym_write', 'mcp_plan_write',
                                 'mcp_training_write']) n
  on conflict (name) do update set enabled = true, testers = false;

insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('5c000000-0000-4000-8000-00000000005a', '5c000000-0000-4000-8000-0000000000a1', now(), now()),
  ('5c000000-0000-4000-8000-00000000005b', '5c000000-0000-4000-8000-0000000000b2', now(), now());

insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', c.id, 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Claude',
         'client_type', 'public', 'token_endpoint_auth_method', 'none',
         'created_at', now(), 'updated_at', now()))).*
  from unnest(array['5c000000-0000-4000-8000-0000000000c1', '5c000000-0000-4000-8000-0000000000c2']) as c(id);
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at) values
  ('5c000000-0000-4000-8000-0000000000d1', '5c000000-0000-4000-8000-0000000000a1', '5c000000-0000-4000-8000-0000000000c1', 'openid', now() - interval '1 day'),
  ('5c000000-0000-4000-8000-0000000000d2', '5c000000-0000-4000-8000-0000000000a1', '5c000000-0000-4000-8000-0000000000c2', 'openid', now() - interval '1 day'),
  ('5c000000-0000-4000-8000-0000000000d3', '5c000000-0000-4000-8000-0000000000b2', '5c000000-0000-4000-8000-0000000000c1', 'openid', now() - interval '1 day');
insert into auth.oauth_authorizations (id, authorization_id, client_id, user_id, redirect_uri, scope, status)
select gen_random_uuid(), r.name, '5c000000-0000-4000-8000-0000000000c1', r.owner::uuid,
       'https://claude.ai/api/mcp/auth_callback', 'openid', r.status::auth.oauth_authorization_status
  from (values
    ('a-approved', '5c000000-0000-4000-8000-0000000000a1', 'approved'),
    ('a-pending', '5c000000-0000-4000-8000-0000000000a1', 'pending'),
    ('a-denied', '5c000000-0000-4000-8000-0000000000a1', 'denied'),
    ('b-approved', '5c000000-0000-4000-8000-0000000000b2', 'approved')
  ) as r(name, owner, status);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  ('5c000000-0000-4000-8000-000000000001', '5c000000-0000-4000-8000-0000000000a1', now() - interval '1 day', 5000, 1500, 'app',
   '{"manual_entry":"true","laps":[{"index":1,"start_offset_s":0,"distance_m":5000,"duration_s":1500}]}'),
  ('5c000000-0000-4000-8000-000000000002', '5c000000-0000-4000-8000-0000000000a1', now() - interval '2 days', 5000, 1400, 'strava', '{}');
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, goal_time_seconds, start_date, end_date, days_per_week, status, is_template) values
  ('5c000000-0000-4000-8000-000000000010', '5c000000-0000-4000-8000-0000000000a1', 'Ten', 'distance_10k', 10000, 3000,
   current_date - 14, current_date + 30, 4, 'active', false);
insert into plan_weeks (id, plan_id, week_index, phase) values
  ('5c000000-0000-4000-8000-000000000011', '5c000000-0000-4000-8000-000000000010', 0, 'base');
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, notes) values
  ('5c000000-0000-4000-8000-000000000012', '5c000000-0000-4000-8000-000000000011', current_date - 10, 'easy', 5000, 'Past'),
  ('5c000000-0000-4000-8000-000000000013', '5c000000-0000-4000-8000-000000000011', current_date + 3, 'easy', 6000, 'Bring gels');
insert into gym_workouts (user_id, started_at, duration_s, title, metadata) values
  ('5c000000-0000-4000-8000-0000000000a1', now() - interval '3 days', 900, 'Legs', '{}'),
  ('5c000000-0000-4000-8000-0000000000a1', now() - interval '4 days', 900, 'Flow',
   '{"session_plan_id":"5c000000-0000-4000-8000-000000000020"}');
insert into session_plans (id, author_id, title) values
  ('5c000000-0000-4000-8000-000000000020', '5c000000-0000-4000-8000-0000000000a1', 'Hips');
insert into food_log (user_id, item_name, meal_slot, calories, started_at) values
  ('5c000000-0000-4000-8000-0000000000a1', 'Oats', 'breakfast', 350, now());

-- What one token reaches, in one row: what every page listed, then what only
-- page 2 did.
create function pg_temp.reach()
returns jsonb
language sql
as $$
  select jsonb_build_object(
    'runs', (select count(*) from public.runs),
    'plans', (select count(*) from public.mcp_training_plans()),
    'sessions', (select count(*) from public.mcp_session_workouts()),
    'session_plans', (select count(*) from public.session_plans),
    'upcoming', (select count(*) from public.mcp_plan_workouts(array['5c000000-0000-4000-8000-000000000010'::uuid], current_date, current_date + 30)),
    'past', (select count(*) from public.mcp_plan_workouts(array['5c000000-0000-4000-8000-000000000010'::uuid], current_date - 30, current_date - 5)),
    'notes', (select count(w.notes) from public.mcp_plan_workouts(array['5c000000-0000-4000-8000-000000000010'::uuid], current_date, current_date + 30) w),
    'goal_time', (select count(p.goal_time_seconds) from public.mcp_training_plans() p),
    'laps', (select count(*) from public.mcp_run_laps('5c000000-0000-4000-8000-000000000001')),
    'typed_in', (select count(*) from public.mcp_hand_entered_runs(array['5c000000-0000-4000-8000-000000000001'::uuid])),
    'left_out', (select count(*) from public.mcp_hidden_run_counts(current_date - 30, current_date + 1)),
    'record_marks', (select count(r.faster_hidden) from public.mcp_personal_records() r),
    'gym', (select count(*) from public.mcp_gym_workouts(now() - interval '30 days', now())),
    'food', (select count(*) from public.mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 1000)),
    'water', (select count(public.mcp_water_intake(current_date)))
  );
$$;
grant execute on function pg_temp.reach() to mcp_connector;
create temporary table expected (page integer primary key, reach jsonb not null);
insert into expected values
  (1, '{"runs":1,"plans":1,"sessions":1,"session_plans":1,"upcoming":1,"past":0,"notes":0,"goal_time":0,"laps":0,"typed_in":0,"left_out":0,"record_marks":0,"gym":0,"food":0,"water":0}'),
  (2, '{"runs":1,"plans":1,"sessions":1,"session_plans":1,"upcoming":1,"past":1,"notes":1,"goal_time":1,"laps":1,"typed_in":1,"left_out":1,"record_marks":1,"gym":1,"food":1,"water":1}');
grant select on expected to mcp_connector;
grant usage on schema extensions to mcp_connector;

-- ── 1. Nothing on record ──
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
set local role mcp_connector;
select is(mcp_consent_page(), 1, 'an app with no version on record counts as approved on the oldest page');
select is(pg_temp.reach(), (select reach from expected where page = 1), 'and reaches what that page listed and nothing else');
select throws_ok($$ select mcp_get_goals() $$, 'MCPF1', null, 'goals are refused');
select throws_ok($$ select mcp_set_goals('{}') $$, 'MCPF1', null, 'and changing them');
select throws_ok($$ select mcp_create_gym_routine('{}') $$, 'MCPF1', null, 'and gym routines');
select throws_ok($$ select mcp_log_food('{}') $$, 'MCPF1', null, 'and logging food');
select throws_ok($$ select mcp_log_manual_run('{}') $$, 'MCPF1', null, 'and logging a run');
select throws_ok($$ select mcp_draft_plan_change('[]') $$,
  'MCPF1', 'The Threkir page the runner approved this app on did not list this. They can connect the app again and choose Allow on the Threkir page that opens.',
  'and changing the plan, saying what the runner can do about it');
select throws_ok($$ select mcp_create_session_plan('{}') $$, 'MCPV1', null, 'a session plan write, which page 1 listed, gets past the page to its own checks');

-- ── 2. Who records a version, and for what ──
select throws_ok($$ select record_connector_consent('a-approved', 2) $$, '42501', null, 'the app itself cannot record one');
reset role;
set local role authenticated;
select throws_ok($$ select record_connector_consent('a-approved', 2) $$, '42501', null, 'nor can any token that names a client');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"authenticated","session_id":"5c000000-0000-4000-8000-00000000005a"}';
select throws_ok($$ select record_connector_consent('a-pending', 2) $$, '42501', null, 'a request not approved yet records nothing');
select throws_ok($$ select record_connector_consent('a-denied', 2) $$, '42501', null, 'nor a denied one');
select throws_ok($$ select record_connector_consent('b-approved', 2) $$, '42501', null, 'nor another runner''s');
select throws_ok($$ select record_connector_consent('nothing', 2) $$, '42501', null, 'nor an unknown one');
select throws_ok($$ select record_connector_consent('a-approved', 99) $$, '22023', null, 'a page this database does not know is refused');
select throws_ok($$ select record_connector_consent('a-approved', 0) $$, '22023', null, 'and so is page 0');
select throws_ok($$ select record_connector_consent('a-approved', null) $$, '22023', null, 'and no page at all');
select throws_ok($$ select count(*) from private.connector_consent_pages $$, '42501', null, 'the table itself is out of reach');
reset role;
select is((select count(*)::int from private.connector_consent_pages where user_id::text like '5c000000-%'), 0,
  'and none of that left a row');

-- ── 3. The runner approves the newer page ──
set local role authenticated;
select lives_ok($$ select record_connector_consent('a-approved', 2) $$, 'the runner''s own session records the page they approved');
reset role;
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
set local role mcp_connector;
select is(pg_temp.reach(), (select reach from expected where page = 2), 'and the app reaches what page 2 listed');
select lives_ok($$ select mcp_get_goals() $$, 'goals included');
select throws_ok($$ select mcp_log_manual_run('{}') $$, 'MCPV1', null, 'a run write gets past the page to its own checks');
select throws_ok($$ select mcp_undo_manual_run(gen_random_uuid()) $$, 'MCPF1', null, 'but taking one back does not: page 4 is the first that listed it');

set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c2"}';
select is(pg_temp.reach(), (select reach from expected where page = 1), 'the runner''s other app gains nothing');
-- The role holds no column of gym_workouts (20280817100400). Its policy asks
-- the page too, seen under a grant made for this check.
select throws_ok($$ select count(*) from gym_workouts $$, '42501', null, 'gym_workouts itself is refused to an app on page 1');
reset role;
grant select (id) on gym_workouts to mcp_connector;
set local role mcp_connector;
select is((select count(*)::int from gym_workouts), 0, 'and granted again, its policy would give that app no row');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
select is((select count(*)::int from gym_workouts), 2, 'while the app on page 2 would read the runner''s two');
reset role;
revoke select (id) on gym_workouts from mcp_connector;
set local role mcp_connector;
select throws_ok($$ select count(*) from gym_workouts $$, '42501', null, 'as it stands it is refused as well');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005b","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
select is(mcp_consent_page(), 1, 'nor does the same app on another runner''s account');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a"}';
select is(mcp_consent_page(), 1, 'nor a token that names no client');

-- ── 4. When an approval stops counting ──
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
reset role;
update auth.oauth_consents set revoked_at = now() where id = '5c000000-0000-4000-8000-0000000000d1';
select is(private.mcp_consent_page(), 1, 'a removed app''s version is dead');
select is(
  (select row(consent_page_version, consent_page_approved_at is not null)::text
     from export_connected_apps('5c000000-0000-4000-8000-0000000000a1') where id = '5c000000-0000-4000-8000-0000000000d1'),
  row(2, true)::text, 'though the data export still says which page it was approved on');
update auth.oauth_consents set revoked_at = null, granted_at = now() where id = '5c000000-0000-4000-8000-0000000000d1';
select is(private.mcp_consent_page(), 1, 'and connecting it again does not bring the version back by itself');
update private.connector_consent_pages c set granted_at = g.granted_at, page_version = 99
  from auth.oauth_consents g where g.id = '5c000000-0000-4000-8000-0000000000d1' and c.user_id = g.user_id and c.client_id = g.client_id;
select is(private.mcp_consent_page(), 1, 'a version this database does not know is not trusted');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select record_connector_consent('a-approved', 3);
select record_connector_consent('a-approved', 1);
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
select is(private.mcp_consent_page(), 1, 'the last page approved is the one that counts, an older one included');

-- Page 5: the question in the chat.
select is(private.mcp_newest_consent_page(), 5, 'page 5 is the newest page');
insert into private.feature_flags (name, enabled) values ('mcp_chat_question', true)
  on conflict (name) do update set enabled = true, testers = false;
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select throws_ok($$ select record_connector_consent('a-approved', 6) $$, '22023', null, 'a page after the newest is refused');
select record_connector_consent('a-approved', 4);
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
select ok(private.mcp_page_lists('run_notes') and private.mcp_page_lists('manual_run_undo') and private.mcp_page_lists('own_data_write'),
  'an app approved on page 4 keeps what page 4 listed');
select is(private.mcp_chat_question_enabled(), false, 'but is not asked in the chat, which page 4 did not say');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select record_connector_consent('a-approved', 5);
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
select is(private.mcp_chat_question_enabled(), true, 'approved again on page 5, it can be');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c2"}';
select is(private.mcp_chat_question_enabled(), false, 'the runner''s other app is not');
set local "request.jwt.claims" = '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005a","client_id":"5c000000-0000-4000-8000-0000000000c1"}';
update private.feature_flags set enabled = false where name = 'mcp_chat_question';
select is(private.mcp_chat_question_enabled(), false, 'and page 5 alone does not switch the question on');
delete from auth.users where id = '5c000000-0000-4000-8000-0000000000a1';
select is((select count(*)::int from private.connector_consent_pages where user_id = '5c000000-0000-4000-8000-0000000000a1'), 0,
  'deleting the account deletes the versions');

-- ── 5. Coverage, from the catalogue ──
select is_empty(
  $$ select c.oid::regclass::text
       from pg_class c
      where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace, 'storage'::regnamespace)
        and c.relkind in ('r', 'p', 'v', 'm', 'f')
        and has_any_column_privilege('mcp_connector', c.oid, 'select')
        and not exists (
          select 1 from pg_policy p
           where p.polrelid = c.oid
             and not p.polpermissive
             and p.polcmd in ('r', '*')
             and 'mcp_connector'::regrole = any (p.polroles)
             and (pg_get_expr(p.polqual, p.polrelid) = 'false'
                  or pg_get_expr(p.polqual, p.polrelid) ~ '^\(\s*SELECT private\.mcp_page_lists\(''[a-z_]+''::text\) AS mcp_page_lists\)$')) $$,
  'every table the role can select from is closed to it or asks the consent page');

-- The exceptions carry no training data: who may connect, the switches, the
-- page itself, the consent flag, the call ceiling and the call record.
select is_empty(
  $$ select p.oid::regprocedure::text
       from pg_proc p
      where p.pronamespace = 'public'::regnamespace
        and p.prosecdef
        and has_function_privilege('mcp_connector', p.oid, 'execute')
        and p.proname not in ('connector_age_state', 'has_health_data_consent', 'mcp_tool_flags', 'mcp_consent_page',
                              'mcp_spend_tool_call', 'mcp_record_tool_call')
        and p.prosrc !~ 'private\.mcp_(page_lists|require_page)\(''[a-z_]+''\)'
        and p.prosrc !~ 'private\.mcp_[a-z_]+_gate\(\)' $$,
  'every function the role can call asks the consent page, itself or through its write gate');
select is_empty(
  $$ select p.proname::text
       from pg_proc p
      where p.pronamespace = 'private'::regnamespace
        and p.proname ~ '^mcp_[a-z_]+_gate$'
        and p.prosrc !~ 'perform private\.mcp_require_page\(''[a-z_]+''\)' $$,
  'and every gate does');
select is_empty(
  $$ select distinct m.cap[1]
       from (select prosrc as body from pg_proc where pronamespace in ('public'::regnamespace, 'private'::regnamespace)
             union all
             select pg_get_expr(polqual, polrelid) from pg_policy) s,
            lateral regexp_matches(s.body, 'mcp_(?:page_lists|require_page)\(''([a-z_]+)''', 'g') as m(cap)
      where private.mcp_first_page_listing(m.cap[1]) is null $$,
  'every capability asked about has a page that first listed it');
select ok(
  not has_table_privilege('mcp_connector', 'private.connector_consent_pages', 'select, insert, update, delete')
    and not has_function_privilege('mcp_connector', 'public.record_connector_consent(text, integer)', 'execute')
    and not has_function_privilege('anon', 'public.record_connector_consent(text, integer)', 'execute')
    and has_function_privilege('authenticated', 'public.record_connector_consent(text, integer)', 'execute'),
  'only a signed-in runner''s role may record a version');

select * from finish();
rollback;
