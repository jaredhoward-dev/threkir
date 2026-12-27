-- Pins migration 20280604100100 (issue #1684 P4.6; decisions § 3283): a
-- connected app may ask to change or delete a finished follow-along session.
--
--   1. Its sets cannot be asked for: they come from the plan.
--   2. A new title waits for the runner, and their yes changes the title and
--      nothing else of the session.
--   3. A delete waits too; their yes puts the session in Recently deleted, and
--      a restore brings back the same row, session keys included.
--   4. Another runner's session is not found.
begin;
select plan(11);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('6d400000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@sessionchanges.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@sessionchanges.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'recently_deleted', 'connected_app_levels']) f
  on conflict (name) do update set enabled = true, testers = false;

insert into auth.sessions (id, user_id, created_at, updated_at)
select ('6d400000-0000-4000-8000-00000000005' || left(k, 1))::uuid, ('6d400000-0000-4000-8000-0000000000' || k)::uuid, now(), now()
  from unnest(array['a1', 'b2']) k;
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '6d400000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic',
         'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
select gen_random_uuid(), id, '6d400000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day'
  from auth.users where email like '%@sessionchanges.local';
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '6d400000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '6d400000-%';
grant usage on schema extensions to mcp_connector;

-- One finished session each, as the follow-along runner logs it.
insert into gym_workouts (id, user_id, title, started_at, duration_s, last_modified_at, metadata)
select ('6d400000-0000-4000-8000-0000000001' || k)::uuid, ('6d400000-0000-4000-8000-0000000000' || k)::uuid, 'pilates',
       date_trunc('day', now()) - interval '2 days' + interval '7 hours', 900, now() - interval '1 hour',
       '{"session_plan_id": "6d400000-0000-4000-8000-000000000301", "session_adherence": "partial",
         "session_step_results": [{"item_id": "6d400000-0000-4000-8000-00000000030a", "movement_name": "Side plank", "kind": "hold", "target_duration_s": 30, "status": "completed"}]}'
  from unnest(array['a1', 'b2']) k;
insert into gym_sets (workout_id, set_index, exercise_name, set_type, duration_s)
select ('6d400000-0000-4000-8000-0000000001' || k)::uuid, 0, 'Side plank', 'working', 30 from unnest(array['a1', 'b2']) k;

create function pg_temp.act_as(p_who text, p_app boolean) returns void language sql as $$
  select set_config('request.jwt.claims', (jsonb_build_object(
    'sub', '6d400000-0000-4000-8000-0000000000' || p_who,
    'role', case when p_app then 'mcp_connector' else 'authenticated' end)
    || case when p_app then jsonb_build_object(
         'session_id', '6d400000-0000-4000-8000-00000000005' || left(p_who, 1),
         'client_id', '6d400000-0000-4000-8000-0000000000e1') else '{}'::jsonb end)::text, true);
$$;
create function pg_temp.app(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.act_as('a1', true);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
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
create function pg_temp.runner(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.act_as('a1', false);
  set local role authenticated;
  execute 'select to_jsonb(' || p_sql || ')' into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.session_row() returns jsonb language sql as $$
  select to_jsonb(g) - 'title' - 'last_modified_at' - 'updated_at'
         || jsonb_build_object('sets', (select jsonb_agg(to_jsonb(s) order by s.set_index) from public.gym_sets s where s.workout_id = g.id))
    from public.gym_workouts g where g.id = '6d400000-0000-4000-8000-0000000001a1';
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;
insert into t values ('before', pg_temp.session_row());

-- ── 1. Sets stay the plan's ──
select alike(pg_temp.app_error($$mcp_request_gym_workout_edit('{"request_id": "pgtap-schange-01", "workout_id": "6d400000-0000-4000-8000-0000000001a1", "unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 5}]}]}')$$),
  'MCPV1 change: this is a follow-along session%', 'the sets of a session cannot be asked for');

-- ── 2. A new title ──
insert into t select 'edit', pg_temp.app($$mcp_request_gym_workout_edit('{"request_id": "pgtap-schange-02", "workout_id": "6d400000-0000-4000-8000-0000000001a1", "title": "Morning pilates"}')$$);
select is((select row(v ->> 'kind', v ->> 'action', v ->> 'status', v -> 'fields')::text from t where k = 'edit'),
  '(gym_workout,edit,waiting,"[""title""]")', 'a new title for a session waits for the runner');
select is((select title from gym_workouts where id = '6d400000-0000-4000-8000-0000000001a1'), 'pilates', 'and changes nothing yet');
select is(pg_temp.runner(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'edit'))) #>> '{}',
  'applied', 'the runner says yes');
select is((select title from gym_workouts where id = '6d400000-0000-4000-8000-0000000001a1'), 'Morning pilates', 'the title is the new one');
select is(pg_temp.session_row(), (select v from t where k = 'before'), 'and its steps, adherence and sets are as logged');

-- ── 3. Delete and restore ──
insert into t select 'delete', pg_temp.app($$mcp_request_gym_workout_delete('6d400000-0000-4000-8000-0000000001a1', 'pgtap-schange-03')$$);
select is((select row(v ->> 'action', v ->> 'status')::text from t where k = 'delete'), '(delete,waiting)', 'a delete waits too');
select is(pg_temp.runner(format('answer_change_request(%L, true)', (select v ->> 'change_id' from t where k = 'delete'))) #>> '{}',
  'applied', 'the runner says yes to the delete');
select is((select count(*)::integer from gym_workouts where id = '6d400000-0000-4000-8000-0000000001a1'), 0, 'the session is gone from the log');
select pg_temp.runner($$restore_deleted_item('gym_workout', '6d400000-0000-4000-8000-0000000001a1')$$);
select is(pg_temp.session_row(), (select v from t where k = 'before'), 'a restore brings back the same session');

-- ── 4. Another runner's ──
select alike(pg_temp.app_error($$mcp_request_gym_workout_delete('6d400000-0000-4000-8000-0000000001b2', 'pgtap-schange-04')$$),
  'MCPN1 The runner has no gym workout%', 'another runner''s session is not found');

select * from finish();
rollback;
