-- Pins 20280426100000 and 20280508100000 (issue #1684 P3.2, decisions § 3216): the runner sets how
-- much each connected app may change, and the database holds the app to it.
--
--   1. An app nobody chose for reads as 'add', and an old connection cannot be
--      given 'edit'.
--   2. Only the runner's own session sets a level, for an app of theirs.
--   3. Every write the role can call, found in the catalogue, refuses a
--      read-only app; 'add' is refused only the edits, and 'edit' nothing.
--   4. Connecting again never raises a level, and removing the app clears it.
--   5. A read-only choice is kept before Auth holds the approval, so an app
--      approved by a page that then stopped is read-only (§ 3236).
--   6. With the switch off nothing can be set, and 'edit' does not count.
begin;
select plan(55);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcplevel.local', '', now(), now()),
  ('5e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcplevel.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id = '5e000000-0000-4000-8000-0000000000a1';

-- Every connector switch any function reads, so no write is refused for that.
insert into private.feature_flags (name, enabled)
select distinct m.name[1], true
  from pg_proc p, lateral regexp_matches(p.prosrc, '''(mcp_[a-z_]+)'', auth\.uid\(\)', 'g') as m(name)
 where p.pronamespace = 'private'::regnamespace and p.proname ~ '_enabled$'
union select 'connected_app_levels', true
  on conflict (name) do update set enabled = true, testers = false;

insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('5e000000-0000-4000-8000-00000000005a', '5e000000-0000-4000-8000-0000000000a1', now(), now()),
  ('5e000000-0000-4000-8000-00000000005b', '5e000000-0000-4000-8000-0000000000b2', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', c.id, 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Claude',
         'client_type', 'public', 'token_endpoint_auth_method', 'none',
         'created_at', now(), 'updated_at', now()))).*
  from unnest(array['5e000000-0000-4000-8000-0000000000c1', '5e000000-0000-4000-8000-0000000000c2',
                    '5e000000-0000-4000-8000-0000000000c3']) as c(id);
-- c1 was approved on the newest page, c2 before pages were recorded. c3 is B's.
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at) values
  ('5e000000-0000-4000-8000-0000000000d1', '5e000000-0000-4000-8000-0000000000a1', '5e000000-0000-4000-8000-0000000000c1', 'openid', now() - interval '1 day'),
  ('5e000000-0000-4000-8000-0000000000d2', '5e000000-0000-4000-8000-0000000000a1', '5e000000-0000-4000-8000-0000000000c2', 'openid', now() - interval '1 day'),
  ('5e000000-0000-4000-8000-0000000000d3', '5e000000-0000-4000-8000-0000000000b2', '5e000000-0000-4000-8000-0000000000c3', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select g.user_id, g.client_id, private.mcp_newest_consent_page(), g.granted_at
  from auth.oauth_consents g where g.id = '5e000000-0000-4000-8000-0000000000d1';

grant usage on schema extensions to mcp_connector;

create function pg_temp.act_as(p_who text, p_client text default null)
returns void
language sql
as $$
  select set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object(
    'sub', '5e000000-0000-4000-8000-0000000000' || p_who,
    'role', case when p_client is null then 'authenticated' else 'mcp_connector' end,
    'session_id', '5e000000-0000-4000-8000-00000000005' || left(p_who, 1),
    'client_id', '5e000000-0000-4000-8000-0000000000' || p_client))::text, true);
$$;

-- Every volatile function the role can call, bar the call ceiling and the call
-- record, sent nothing. Answers the ones whose reply was, or was not, that the
-- runner's level refuses them.
create function pg_temp.writes(p_refused_for_level boolean)
returns setof text
language plpgsql
as $$
declare
  f record;
  v_refused boolean;
begin
  for f in
    select p.oid, p.proname::text as name, p.pronargs - p.pronargdefaults as needs, p.proargtypes::oid[] as types
      from pg_proc p
     where p.pronamespace = 'public'::regnamespace
       and p.provolatile = 'v'
       and p.prosecdef
       and p.prokind = 'f'
       and has_function_privilege('mcp_connector', p.oid, 'execute')
       and p.proname not in ('mcp_spend_tool_call', 'mcp_record_tool_call')
  loop
    v_refused := false;
    begin
      execute format('select public.%I(%s)', f.name,
        (select string_agg('null::' || format_type(t.type, null), ', ' order by t.n)
           from unnest(f.types) with ordinality as t(type, n) where t.n <= f.needs));
    exception when others then
      v_refused := sqlstate = 'MCPF1' and sqlerrm like 'The runner has not allowed this app%';
    end;
    if v_refused = p_refused_for_level then
      return next f.name;
    end if;
  end loop;
end;
$$;

-- ── 1. Nobody has chosen ──
select pg_temp.act_as('a1');
set local role authenticated;
select results_eq(
  $$ select client_id, level, page_version, page_is_current from list_connector_levels() $$,
  $$ values ('5e000000-0000-4000-8000-0000000000c1'::uuid, 'add', 5, true),
            ('5e000000-0000-4000-8000-0000000000c2'::uuid, 'add', 1, false) $$,
  'every app the runner has connected is listed at add, with the page it was approved on, and nobody else''s');
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c2', 'edit') $$, '55000', null,
  'an old connection cannot be given edit and delete');
select is(set_connector_level('5e000000-0000-4000-8000-0000000000c2', 'read'), 'read', 'but it can be made read-only');
select is(set_connector_level('5e000000-0000-4000-8000-0000000000c2', 'add'), 'add', 'and put back');
reset role;
select pg_temp.act_as('a1', 'c2');
select is(private.mcp_app_level(), 'add', 'the old connection reads as add');
select throws_ok($$ select private.mcp_require_level('edit') $$, 'MCPF1', null, 'so an edit is refused');
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where id = '5e000000-0000-4000-8000-0000000000d2'
  on conflict (user_id, client_id) do update set level = 'edit';
select is(private.mcp_app_level(), 'add', 'even with an edit row that got there some other way');
delete from private.connector_app_levels where client_id = '5e000000-0000-4000-8000-0000000000c2';

-- ── 2. Who sets one, and for what ──
select pg_temp.act_as('a1', 'c1');
set local role authenticated;
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'edit') $$, '42501', null,
  'a token that names a client cannot set a level');
select throws_ok($$ select * from list_connector_levels() $$, '42501', null, 'nor list them');
reset role;
set local role mcp_connector;
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'edit') $$, '42501', null,
  'and the connector''s role cannot call it at all');
reset role;
select pg_temp.act_as('a1');
set local role authenticated;
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c3', 'read') $$, '42501', null,
  'another runner''s app is refused');
select throws_ok($$ select set_connector_level(null, 'read') $$, '42501', null, 'and no app');
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'all') $$, '22023', null,
  'and a level that does not exist');
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c1', null) $$, '22023', null,
  'and no level');
select throws_ok($$ select count(*) from private.connector_app_levels $$, '42501', null, 'the table is out of reach');
reset role;
select is((select count(*)::int from private.connector_app_levels where user_id::text like '5e000000-%'), 0,
  'and none of that left a row');
select ok(
  not has_function_privilege('anon', 'public.set_connector_level(uuid, text)', 'execute')
    and not has_function_privilege('anon', 'public.list_connector_levels()', 'execute')
    and not has_function_privilege('mcp_connector', 'public.set_connector_level(uuid, text)', 'execute')
    and not has_function_privilege('mcp_connector', 'public.list_connector_levels()', 'execute')
    and not has_table_privilege('mcp_connector', 'private.connector_app_levels', 'select, insert, update, delete'),
  'neither function nor the table is open to anon or the connector');

-- ── 3. Each level against each tool ──
select pg_temp.act_as('a1', 'c1');
select ok(count(*) >= 17, 'the catalogue finds the connector''s writes') from pg_temp.writes(false);
select is(array(select w from pg_temp.writes(true) w order by w), '{mcp_answer_change_request,mcp_link_run_to_route,mcp_rename_saved_route,mcp_request_food_entry_delete,mcp_request_food_entry_edit,mcp_request_gym_routine_delete,mcp_request_gym_routine_edit,mcp_request_gym_workout_delete,mcp_request_gym_workout_edit,mcp_request_plan_end,mcp_request_run_delete,mcp_request_run_edit,mcp_request_saved_meal_delete,mcp_request_saved_meal_edit,mcp_request_setting_change,mcp_request_water_total,mcp_retire_gear,mcp_tag_run_gear}'::text[],
  'at add, only the two writes to saved routes, asking to change what the runner entered or to end a plan, retiring gear and tagging a run with it are refused for the level');
select throws_ok($$ select private.mcp_require_level('edit') $$, 'MCPF1', null, 'but an edit or a delete is');

select pg_temp.act_as('a1');
set local role authenticated;
select is(set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'read'), 'read', 'the runner makes the app read-only');
reset role;
select pg_temp.act_as('a1', 'c1');
select is_empty($$ select * from pg_temp.writes(false) $$,
  'every write the role can call refuses a read-only app, undo included; one that does not must call its gate or private.mcp_require_level() before anything else');
set local role mcp_connector;
select throws_ok($$ select mcp_set_goals('{}') $$, 'MCPF1',
  'The runner has not allowed this app to make this kind of change. Only they can change that, in Threkir under Settings, Integrations, Connected apps.',
  'and the refusal says who can change it');
select lives_ok($$ select mcp_get_goals() $$, 'reading goals still works');
select lives_ok($$ select * from mcp_gym_workouts(now() - interval '1 day', now()) $$, 'and the gym log');
select lives_ok($$ select mcp_training_load() $$, 'and training load');
reset role;
select is(
  (select array_agg(m.cap order by m.cap) from (
     select distinct r.c[1] as cap from pg_proc p,
            lateral regexp_matches(p.prosrc, 'mcp_page_lists\(''([a-z_]+)''', 'g') as r(c)
      where p.pronamespace = 'public'::regnamespace) m
    where not private.mcp_capability_reads(m.cap)),
  null, 'every capability a read function asks for counts as a read');

select pg_temp.act_as('a1');
set local role authenticated;
select is(set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'edit'), 'edit', 'the runner allows editing and deleting');
reset role;
select pg_temp.act_as('a1', 'c1');
select is_empty($$ select * from pg_temp.writes(true) $$, 'at edit, no write is refused for the level');
select lives_ok($$ select private.mcp_require_level('edit') $$, 'and an edit or a delete is allowed');
select pg_temp.act_as('a1', 'c2');
select is(private.mcp_app_level(), 'add', 'the runner''s other app gains nothing');
select pg_temp.act_as('a1');
select is(
  (select row(change_level, change_level_set_at is not null)::text
     from export_connected_apps('5e000000-0000-4000-8000-0000000000a1') where id = '5e000000-0000-4000-8000-0000000000d1'),
  row('edit'::text, true)::text, 'the data export says what the runner chose');

-- ── 4. Connecting again ──
update auth.oauth_consents set granted_at = now() where id = '5e000000-0000-4000-8000-0000000000d1';
update private.connector_consent_pages set granted_at = now() where client_id = '5e000000-0000-4000-8000-0000000000c1';
select pg_temp.act_as('a1', 'c1');
select is(private.mcp_app_level(), 'add', 'a renewed approval does not carry edit and delete over');
update private.connector_app_levels set level = 'read' where client_id = '5e000000-0000-4000-8000-0000000000c1';
select is(private.mcp_app_level(), 'read', 'and does not lift read-only');
update auth.oauth_consents set revoked_at = now() where id = '5e000000-0000-4000-8000-0000000000d1';
select is((select count(*)::int from private.connector_app_levels where client_id = '5e000000-0000-4000-8000-0000000000c1'), 0,
  'removing the app clears its level');
select pg_temp.act_as('a1');
set local role authenticated;
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'read') $$, '42501', null,
  'and none can be set for it');
select is((select count(*)::int from list_connector_levels()), 1, 'or listed');
reset role;
update auth.oauth_consents set revoked_at = null, granted_at = now() where id = '5e000000-0000-4000-8000-0000000000d1';

-- ── 5. Kept before the approval ──
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '5e000000-0000-4000-8000-0000000000c4', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'New app',
         'client_type', 'public', 'token_endpoint_auth_method', 'none',
         'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_authorizations (id, authorization_id, client_id, user_id, redirect_uri, scope, status)
select gen_random_uuid(), r.name, '5e000000-0000-4000-8000-0000000000c4', r.owner::uuid,
       'https://claude.ai/api/mcp/auth_callback', 'openid', r.status::auth.oauth_authorization_status
  from (values
    ('lvl-waiting', '5e000000-0000-4000-8000-0000000000a1', 'pending'),
    ('lvl-denied', '5e000000-0000-4000-8000-0000000000a1', 'denied'),
    ('lvl-rival', '5e000000-0000-4000-8000-0000000000b2', 'pending')
  ) as r(name, owner, status);
select pg_temp.act_as('a1', 'c4');
set local role authenticated;
select throws_ok($$ select hold_connector_read_only('lvl-waiting') $$, '42501', null, 'a token that names a client cannot hold a level');
reset role;
select pg_temp.act_as('a1');
set local role authenticated;
select throws_ok($$ select hold_connector_read_only('lvl-denied') $$, '42501', null, 'a denied request holds nothing');
select throws_ok($$ select hold_connector_read_only('lvl-rival') $$, '42501', null, 'nor does another runner''s');
select throws_ok($$ select hold_connector_read_only(null) $$, '42501', null, 'nor does no request');
select lives_ok($$ select hold_connector_read_only('lvl-waiting') $$, 'the runner''s own waiting request holds read-only');
select is((select count(*)::int from list_connector_levels() where client_id = '5e000000-0000-4000-8000-0000000000c4'), 0,
  'which does not list an app that is not connected');
reset role;
-- Auth approves, and the page stops there.
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at) values
  ('5e000000-0000-4000-8000-0000000000d4', '5e000000-0000-4000-8000-0000000000a1', '5e000000-0000-4000-8000-0000000000c4', 'openid', now());
select pg_temp.act_as('a1', 'c4');
select is(private.mcp_app_level(), 'read', 'an app approved by a page that saved nothing more is read-only');
select pg_temp.act_as('a1');
set local role authenticated;
select is((select level from list_connector_levels() where client_id = '5e000000-0000-4000-8000-0000000000c4'), 'read',
  'and any browser is told so');
select is(set_connector_level('5e000000-0000-4000-8000-0000000000c4', 'add'), 'add', 'the runner can still give it more');
reset role;
select ok(
  not has_function_privilege('anon', 'public.hold_connector_read_only(text)', 'execute')
    and not has_function_privilege('mcp_connector', 'public.hold_connector_read_only(text)', 'execute'),
  'neither anon nor the connector can hold a level');

-- ── 6. The switch ──
set local role authenticated;
select set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'edit');
reset role;
update private.feature_flags set enabled = false where name = 'connected_app_levels';
set local role authenticated;
select throws_ok($$ select * from list_connector_levels() $$, '0A000', null, 'switched off, the list is not supported');
select throws_ok($$ select set_connector_level('5e000000-0000-4000-8000-0000000000c1', 'read') $$, '0A000', null, 'nor is setting one');
select throws_ok($$ select hold_connector_read_only('lvl-waiting') $$, '0A000', null, 'nor is holding one');
reset role;
select pg_temp.act_as('a1', 'c1');
select is(private.mcp_app_level(), 'add', 'edit and delete stop counting');
update private.connector_app_levels set level = 'read' where client_id = '5e000000-0000-4000-8000-0000000000c1';
select is(private.mcp_app_level(), 'read', 'and an app made read-only stays so');
create or replace function private.connector_grants() returns table (client_id uuid, page_version integer, level text)
  language plpgsql stable security definer set search_path = '' as $$ begin raise undefined_table; end $$;
select is(private.mcp_app_level(), 'read', 'even when the grants cannot be read');
update private.connector_app_levels set level = 'edit' where client_id = '5e000000-0000-4000-8000-0000000000c1';
select is(private.mcp_app_level(), 'add', 'which never answers edit');

delete from auth.users where id = '5e000000-0000-4000-8000-0000000000a1';
select is((select count(*)::int from private.connector_app_levels where user_id = '5e000000-0000-4000-8000-0000000000a1'), 0,
  'deleting the account deletes the levels');

select * from finish();
rollback;
