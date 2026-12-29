-- Pins migration 20280727100000 (issue #1684 P4.1b, decisions § 3550): a
-- connected app reads run titles and notes only while the switch is on and the
-- runner said yes for that app.
--
--   1. Who may set the choice: the runner's own session, never the app.
--   2. Reading: the runner's own runs, a hidden source left out, heart rate
--      held back and counted.
--   3. Off sends nothing: the switch, the choice, an older page, a renewed
--      approval and a removed app each refuse with a fixed sentence.
--   4. The export carries the choice.
begin;
select plan(31);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7f000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@runnotes.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled)
values ('mcp_run_notes', true)
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7f000000-0000-4000-8000-00000000005a', '7f000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '7f000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values ('7f000000-0000-4000-8000-0000000000d1', '7f000000-0000-4000-8000-0000000000a1', '7f000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 4, granted_at from auth.oauth_consents where user_id::text like '7f000000-%';

insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  ('7f000000-0000-4000-8000-0000000000c1', '7f000000-0000-4000-8000-0000000000a1', '2028-07-01 08:00+00', 5000, 1500, 'app',
   '{"title": "River loop", "notes": "Legs felt heavy after the flight"}'),
  ('7f000000-0000-4000-8000-0000000000c2', '7f000000-0000-4000-8000-0000000000a1', '2028-07-02 08:00+00', 8000, 2400, 'app',
   '{"title": "Tempo", "notes": "Held 152 bpm through the middle"}'),
  ('7f000000-0000-4000-8000-0000000000c3', '7f000000-0000-4000-8000-0000000000a1', '2028-07-03 08:00+00', 3000, 900, 'strava',
   '{"title": "Imported lunch run", "notes": "from the other service"}'),
  ('7f000000-0000-4000-8000-0000000000c4', '7f000000-0000-4000-8000-0000000000a1', '2028-07-04 08:00+00', 3000, 900, 'app',
   '{"title": "  ", "notes": 7}'),
  ('7f000000-0000-4000-8000-0000000000c5', '7f000000-0000-4000-8000-0000000000b2', '2028-07-05 08:00+00', 3000, 900, 'app',
   '{"title": "Somebody else", "notes": "not this runner"}');

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('7f000000-0000-4000-8000-00000000' || p)::uuid $$;
create function pg_temp.app(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'mcp_connector',
    'session_id', pg_temp.id('005a'), 'client_id', pg_temp.id('00e1'))::text, true);
  set local role mcp_connector;
  execute 'select to_jsonb(' || p_sql || ')' into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.app_error(p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.app(p_sql);
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;
create function pg_temp.runner(p_sql text, p_client text default null) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'authenticated',
    'client_id', p_client))::text, true);
  set local role authenticated;
  execute 'select to_jsonb((' || p_sql || '))' into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.runner_error(p_sql text, p_client text default null) returns text language plpgsql as $$
begin
  perform pg_temp.runner(p_sql, p_client);
  return null;
exception when others then
  return sqlstate;
end;
$$;
create function pg_temp.choose(p_allowed boolean) returns void language sql as $$
  select pg_temp.runner(format('select set_connector_run_notes(%L, %L) is null', pg_temp.id('00e1'), p_allowed));
$$;
create function pg_temp.chosen() returns jsonb language sql as $$
  select pg_temp.runner('select coalesce(jsonb_agg(l), ''[]'') from list_connector_run_notes() l');
$$;

-- ─────────────────────────── 1. Who may set the choice ───────────────────────────

select ok(
  not has_function_privilege('anon', 'public.set_connector_run_notes(uuid, boolean)', 'execute')
    and not has_function_privilege('mcp_connector', 'public.set_connector_run_notes(uuid, boolean)', 'execute')
    and not has_function_privilege('mcp_connector', 'public.list_connector_run_notes()', 'execute')
    and not has_function_privilege('anon', 'public.mcp_list_run_notes(integer, timestamptz)', 'execute')
    and not has_function_privilege('authenticated', 'public.mcp_list_run_notes(integer, timestamptz)', 'execute')
    and not has_table_privilege('mcp_connector', 'private.connector_run_notes', 'select, insert, update, delete')
    and not has_table_privilege('authenticated', 'private.connector_run_notes', 'select, insert, update, delete'),
  'the choice and its table are out of the app''s reach, and the read out of everyone else''s');
select ok(not has_column_privilege('mcp_connector', 'public.runs', 'metadata', 'select'),
  'the connector''s role still cannot select runs.metadata');
select is(pg_temp.chosen(), jsonb_build_array(jsonb_build_object('client_id', pg_temp.id('00e1'), 'run_notes_allowed', false)),
  'an app nobody chose for reads as not allowed');
select is(pg_temp.app_error('mcp_list_run_notes()'),
  'MCPF1 The runner has not allowed this app to read the titles and notes of their runs. Only they can change that, in Threkir under Settings, Integrations, Connected apps.',
  'and it is refused with the switch on');
select is(left(pg_temp.app_error(format('set_connector_run_notes(%L, true) is null', pg_temp.id('00e1'))), 5), '42501',
  'the app cannot allow itself');
select is(pg_temp.runner_error(format('select set_connector_run_notes(%L, true) is null', pg_temp.id('00e1')), pg_temp.id('00e1')::text), '42501',
  'nor can its token under the signed-in role');
select is(pg_temp.runner_error(format('select set_connector_run_notes(%L, true) is null', pg_temp.id('00e9'))), '42501',
  'an app that is not connected takes no choice');
select is(pg_temp.runner_error(format('select set_connector_run_notes(%L, null) is null', pg_temp.id('00e1'))), '22023',
  'the choice is yes or no');
select is((select count(*)::int from private.connector_run_notes), 0, 'none of that stored anything');

-- ─────────────────────────── 2. Reading ───────────────────────────

select pg_temp.choose(true);
select is(pg_temp.chosen() -> 0 -> 'run_notes_allowed', 'true'::jsonb, 'the runner allows it');
create temp table reply as select pg_temp.app('mcp_list_run_notes()') as body;
grant select on reply to public;
select is(
  (select jsonb_agg(r -> 'run_id') from reply, jsonb_array_elements(body -> 'runs') r),
  jsonb_build_array(pg_temp.id('00c2'), pg_temp.id('00c1')),
  'the runner''s own worded runs, newest first: no hidden source, no run without words, nobody else''s');
select is(
  (select body -> 'runs' -> 1 from reply) - 'run_id' - 'started_at',
  '{"title": "River loop", "title_held_back": false, "notes": "Legs felt heavy after the flight", "notes_held_back": false, "notes_cut_short": false}'::jsonb,
  'a title and a note as written');
select is(
  (select body -> 'runs' -> 0 from reply) - 'run_id' - 'started_at',
  '{"title": "Tempo", "title_held_back": false, "notes": null, "notes_held_back": true, "notes_cut_short": false}'::jsonb,
  'a note that mentions heart rate is held back');
select is((select body -> 'held_back' from reply), '1'::jsonb, 'and counted');
select ok((select body::text !~ '152|Imported|Somebody|from the other service|not this runner' from reply),
  'nothing held back or left out is anywhere in the reply');
select is(pg_temp.app('mcp_list_run_notes(1)') -> 'more', 'true'::jsonb, 'a shorter page says there is more');
select is(pg_temp.app(format('mcp_list_run_notes(5, %L)', '2028-07-02 08:00+00')) #> '{runs,0,run_id}', to_jsonb(pg_temp.id('00c1')),
  'and the next page starts before a time');
insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  ('7f000000-0000-4000-8000-0000000000c6', '7f000000-0000-4000-8000-0000000000a1', '2028-07-02 08:00+00', 4000, 1200, 'app',
   '{"title": "Same minute"}');
select is(
  (select jsonb_agg(r -> 'run_id') from jsonb_array_elements(pg_temp.app('mcp_list_run_notes(1)') -> 'runs') r),
  jsonb_build_array(pg_temp.id('00c2'), pg_temp.id('00c6')),
  'a page never ends between two runs that started at the same instant');
select is(
  (select jsonb_build_object('more', body -> 'more', 'ids', (select jsonb_agg(r -> 'run_id') from jsonb_array_elements(body -> 'runs') r))
     from (select pg_temp.app(format('mcp_list_run_notes(1, %L)', '2028-07-02 08:00+00')) as body) p),
  jsonb_build_object('more', false, 'ids', jsonb_build_array(pg_temp.id('00c1'))),
  'so the page before that time holds only older runs and none is skipped');
delete from runs where id = pg_temp.id('00c6');
select is((select key from jsonb_each(pg_temp.app('mcp_tool_flags()')) where key = 'run_notes' and value = 'true'), 'run_notes',
  'the tool flags carry the switch');

-- ─────────────────────────── 3. Off sends nothing ───────────────────────────

update private.feature_flags set enabled = false where name = 'mcp_run_notes';
select is(pg_temp.app_error('mcp_list_run_notes()'), 'MCPF1 Run titles and notes are not switched on for connected apps.',
  'with the switch off the read is refused, whatever the runner chose');
select is(pg_temp.runner_error('select count(*) from list_connector_run_notes()'), '0A000',
  'and the runner''s list says switched off, as the levels do');
select is(pg_temp.runner_error(format('select set_connector_run_notes(%L, false) is null', pg_temp.id('00e1'))), '0A000',
  'and so does setting the choice');
update private.feature_flags set enabled = true where name = 'mcp_run_notes';

select pg_temp.choose(false);
select is(pg_temp.app_error('mcp_list_run_notes()'),
  'MCPF1 The runner has not allowed this app to read the titles and notes of their runs. Only they can change that, in Threkir under Settings, Integrations, Connected apps.',
  'the runner takes it back and the read is refused');
select pg_temp.choose(true);

update private.connector_consent_pages set page_version = 3 where user_id = pg_temp.id('00a1');
select ok(pg_temp.app_error('mcp_list_run_notes()') like 'MCPF1 The Threkir page the runner approved this app on did not list this.%',
  'an app approved on an older page is refused');
update private.connector_consent_pages set page_version = 4 where user_id = pg_temp.id('00a1');
select is(jsonb_array_length(pg_temp.app('mcp_list_run_notes()') -> 'runs'), 2, 'and reads again on the newest');

-- ─────────────────────────── 4. Export ───────────────────────────

select is(
  (select run_notes_allowed::text || ' ' || (run_notes_set_at is not null)::text
     from export_connected_apps(pg_temp.id('00a1')) where id = pg_temp.id('00d1')),
  'true true', 'the export carries the choice and when it was made');

-- ─────────────────────────── 3, continued: a renewed approval and a removal ───────────────────────────

update auth.oauth_consents set granted_at = now() where id = pg_temp.id('00d1');
update private.connector_consent_pages set granted_at = (select granted_at from auth.oauth_consents where id = pg_temp.id('00d1'))
 where user_id = pg_temp.id('00a1');
select is(pg_temp.chosen() -> 0 -> 'run_notes_allowed', 'false'::jsonb, 'an approval renewed without a removal does not carry the yes');
select ok(pg_temp.app_error('mcp_list_run_notes()') like 'MCPF1 The runner has not allowed this app to read%',
  'so the read is refused until the runner says yes again');

select pg_temp.choose(true);
update auth.oauth_consents set revoked_at = now() where id = pg_temp.id('00d1');
select is((select count(*)::int from private.connector_run_notes where user_id = pg_temp.id('00a1')), 0,
  'removing the app clears the choice');
select is(left(pg_temp.app_error('mcp_list_run_notes()'), 5), 'MCPF1', 'and the removed app reads nothing');

select * from finish();
rollback;
