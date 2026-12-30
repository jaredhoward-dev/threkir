-- Pins migration 20280605100000 (issue #1684 P4.7; decisions § 3284): a
-- connected app asks to correct or delete a food log entry the runner logged,
-- and only the runner's answer does it. What every kind shares (who may ask
-- and answer, limits, purge) is change_requests_test.sql's.
--
--   1. Asking: nothing changes, and the runner is shown before and after.
--   2. Approve and undo: the day's total follows, and the row is back exactly.
--   3. A change on the phone meanwhile is refused and not overwritten.
--   4. Delete: to the trash, the day's total follows, and the undo restores it.
--   5. What may be asked: another runner's entry, one the app logged, an old
--      one, values the forms refuse, the switches and the level.
--   6. Refused, expired, sent again and a stale delete change nothing.
--   7. Withdrawing health-data consent stops it at once.
begin;
select plan(55);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7e000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@foodasks.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '7e000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@foodasks.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'recently_deleted', 'mcp_food_log', 'mcp_food_write']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7e000000-0000-4000-8000-00000000005a', '7e000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '7e000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '7e000000-0000-4000-8000-0000000000a1', '7e000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '7e000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '7e000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('7e000000-0000-4000-8000-00000000' || p)::uuid $$;
create function pg_temp.app(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'mcp_connector',
    'session_id', pg_temp.id('005a'), 'client_id', pg_temp.id('00e1'))::text, true);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.runner(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'authenticated')::text, true);
  set local role authenticated;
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
create sequence pg_temp.n;
create function pg_temp.edit(p_entry text, p_change jsonb, p_request text default null) returns text language sql as $$
  select format('mcp_request_food_entry_edit(%L)', jsonb_build_object(
    'request_id', coalesce(p_request, 'pgtap-food-' || nextval('pg_temp.n')), 'entry_id', pg_temp.id(p_entry)) || p_change);
$$;
create function pg_temp.del(p_entry text) returns text language sql as $$
  select format('mcp_request_food_entry_delete(%L, %L)', pg_temp.id(p_entry), 'pgtap-food-' || nextval('pg_temp.n'));
$$;
create function pg_temp.answer(p jsonb, p_yes boolean default true) returns text language sql as $$
  select pg_temp.runner(format('answer_change_request(%L, %L)', p ->> 'change_id', p_yes)) #>> '{}';
$$;
create function pg_temp.undo(p jsonb) returns text language sql as $$
  select pg_temp.runner(format('undo_change_request(%L)', p ->> 'change_id')) #>> '{}';
$$;
create function pg_temp.listed() returns jsonb language sql as $$
  select pg_temp.runner('(select coalesce(jsonb_agg(l), ''[]'') from list_change_requests() l)');
$$;
create function pg_temp.entry(p text) returns jsonb language sql as $$
  select to_jsonb(f) - 'last_modified_at' from public.food_log f where f.id = pg_temp.id(p);
$$;
-- The runner's day as the diary adds it up.
create function pg_temp.day_kcal() returns numeric language sql as $$
  select coalesce(sum(f.calories), 0) from public.food_log f
   where f.user_id = pg_temp.id('00a1') and f.started_at >= now() - interval '2 hours';
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

insert into food_log (id, user_id, item_name, meal_slot, started_at, calories, protein_g, carbs_g, fat_g, logged_by_connector) values
  (pg_temp.id('0f01'), pg_temp.id('00a1'), 'Porridge', 'breakfast', now() - interval '1 hour', 300, 10, 50, 6, false),
  (pg_temp.id('0f02'), pg_temp.id('00a1'), 'Banana', 'snack', now() - interval '30 minutes', 100, null, null, null, false),
  (pg_temp.id('0f03'), pg_temp.id('00b2'), 'Their toast', null, now() - interval '1 hour', 200, null, null, null, false),
  (pg_temp.id('0f04'), pg_temp.id('00a1'), 'App logged', null, now() - interval '3 days', 150, null, null, null, true),
  (pg_temp.id('0f05'), pg_temp.id('00a1'), 'Old soup', null, now() - interval '31 days', 250, null, null, null, false);
insert into t select 'entry0', pg_temp.entry('0f01');

-- ── 1. Asking ──
insert into t select 'ask', pg_temp.app(pg_temp.edit('0f01', '{"calories": 420, "meal_slot": "lunch", "item_name": "Porridge"}'));
select is((select v - array['change_id', 'expires_at', 'started_at'] from t where k = 'ask'),
  jsonb_build_object('kind', 'food', 'entry_id', pg_temp.id('0f01'), 'action', 'edit',
    'fields', '["calories", "meal_slot"]'::jsonb, 'status', 'waiting', 'repeated', false),
  'the app is told the entry, the fields that would change and that it is waiting');
select is(pg_temp.entry('0f01'), (select v from t where k = 'entry0'), 'asking changes nothing');
select is(pg_temp.day_kcal(), 400::numeric, 'nor the day''s total');
select is((pg_temp.listed() -> 0) - array['id', 'answered_in', 'created_at', 'expires_at', 'item_date'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'food', 'item_id', pg_temp.id('0f01'), 'item_name', 'Porridge', 'action', 'edit', 'status', 'waiting',
    'before', '{"calories": 300, "meal_slot": "breakfast"}'::jsonb,
    'after', '{"calories": 420, "meal_slot": "lunch"}'::jsonb),
  'the runner is shown before and after');
select is(pg_temp.app('mcp_waiting_changes()') -> 0 ->> 'change_id', (select v ->> 'change_id' from t where k = 'ask'), 'the app sees it waiting');

-- ── 2. Approve and undo ──
select is(pg_temp.answer((select v from t where k = 'ask')), 'applied', 'the runner approves it');
select is((select row(calories::int, meal_slot, item_name, protein_g::int, logged_by_connector)::text from food_log where id = pg_temp.id('0f01')),
  '(420,lunch,Porridge,10,f)', 'the fields asked about are as asked, and the rest of the entry is untouched');
select is(pg_temp.day_kcal(), 520::numeric, 'the day''s total follows');
select is(pg_temp.answer((select v from t where k = 'ask')), 'not_found', 'an answer cannot be used twice');
select is(pg_temp.undo((select v from t where k = 'ask')), 'undone', 'the runner undoes it');
select is(pg_temp.entry('0f01'), (select v from t where k = 'entry0'), 'and the row is back exactly');
select is(pg_temp.day_kcal(), 400::numeric, 'with the day''s total');

insert into t select 'clear', pg_temp.app(pg_temp.edit('0f01',
  jsonb_build_object('protein_g', null, 'started_at', to_char(now() - interval '2 days', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))));
select is((select v -> 'fields' from t where k = 'clear'), '["protein_g", "started_at"]'::jsonb, 'an amount can be cleared and the time moved');
select is(pg_temp.answer((select v from t where k = 'clear')), 'applied', 'which the runner approves');
select is((select row(protein_g is null, started_at < now() - interval '1 day')::text from food_log where id = pg_temp.id('0f01')), '(t,t)', 'and both are so');
select is(pg_temp.day_kcal(), 100::numeric, 'an entry moved to another day leaves this day''s total');
select is(pg_temp.undo((select v from t where k = 'clear')), 'undone', 'and comes back with the undo');

-- ── 3. Changed on the phone meanwhile ──
insert into t select 'late', pg_temp.app(pg_temp.edit('0f01', '{"calories": 500}'));
update food_log set fat_g = 9, last_modified_at = now() + interval '1 second' where id = pg_temp.id('0f01');
insert into t select 'entry1', pg_temp.entry('0f01');
select is(pg_temp.answer((select v from t where k = 'late')), 'stale', 'an entry changed on the phone since the app asked is refused');
select is(pg_temp.entry('0f01'), (select v from t where k = 'entry1'), 'and what the phone wrote is not overwritten');
insert into t select 'undo-late', pg_temp.app(pg_temp.edit('0f01', '{"calories": 500}'));
select is(pg_temp.answer((select v from t where k = 'undo-late')), 'applied', 'an edit is applied');
update food_log set calories = 480, last_modified_at = now() + interval '2 seconds' where id = pg_temp.id('0f01');
select is(pg_temp.undo((select v from t where k = 'undo-late')), 'stale', 'but not undone over a later change on the phone');
select is((select calories::int from food_log where id = pg_temp.id('0f01')), 480, 'which stands');

-- ── 4. Delete ──
insert into t select 'gone', pg_temp.app(pg_temp.del('0f02'));
select is((select v - array['change_id', 'expires_at', 'started_at'] from t where k = 'gone'),
  jsonb_build_object('kind', 'food', 'entry_id', pg_temp.id('0f02'), 'action', 'delete', 'fields', null, 'status', 'waiting', 'repeated', false),
  'asking to delete an entry waits for the runner');
select is(pg_temp.day_kcal(), 580::numeric, 'and deletes nothing');
select is(pg_temp.answer((select v from t where k = 'gone')), 'applied', 'the runner approves the delete');
create function pg_temp.closed(p_k text, p_item text) returns jsonb language sql as $$
  select jsonb_build_object(
    'log', (select jsonb_agg(to_jsonb(f) order by f.id) from public.food_log f where f.user_id = pg_temp.id('00a1')),
    'trash', (select jsonb_agg(to_jsonb(d)) from public.deleted_items d where d.item_kind = 'food' and d.item_id = pg_temp.id(p_item)),
    'request', (select to_jsonb(c) from public.change_requests c where c.id = (select (v ->> 'change_id')::uuid from t where k = p_k)));
$$;
insert into t values ('gone closed', pg_temp.closed('gone', '0f02'));
select is((select row(v #>> '{request,status}', jsonb_array_length(v -> 'trash'), jsonb_array_length(v -> 'log'))::text from t where k = 'gone closed'),
  '(applied,1,3)', 'which leaves an applied request, one row in the trash and the runner''s other three entries');
select is(pg_temp.answer((select v from t where k = 'gone')) || ' ' || pg_temp.answer((select v from t where k = 'gone'), false), 'not_found not_found',
  'a second yes to the delete finds nothing, nor does a no');
select is(pg_temp.closed('gone', '0f02'), (select v from t where k = 'gone closed'), 'and the trash row, the request and the rest of the food log are exactly as the first answer left them');
select is((select row((select count(*) from food_log where id = pg_temp.id('0f02')),
                      (select count(*) from deleted_items where item_kind = 'food' and item_id = pg_temp.id('0f02')))::text), '(0,1)',
  'the entry is in the trash');
select is(pg_temp.day_kcal(), 480::numeric, 'and the day''s total follows');
select is(pg_temp.undo((select v from t where k = 'gone')), 'undone', 'the runner undoes the delete');
select is(pg_temp.day_kcal(), 580::numeric, 'and the entry counts again');
update private.feature_flags set enabled = false where name = 'recently_deleted';
select alike(pg_temp.app_error(pg_temp.del('0f02')), 'MCPF1 Recently deleted is not switched on%', 'no delete is asked for when it could not be undone');
update private.feature_flags set enabled = true where name = 'recently_deleted';

-- ── 5. What may be asked ──
select alike(pg_temp.app_error(pg_temp.edit('0f03', '{"calories": 1}')) || pg_temp.app_error(pg_temp.del('0f03')),
  'MCPN1 There is no food log entry with that id%MCPN1 There is no food log entry with that id%', 'another runner''s entry is refused');
select alike(pg_temp.app_error(pg_temp.edit('0f04', '{"calories": 1}')) || pg_temp.app_error(pg_temp.del('0f04')),
  'MCPV1 %update_food_entry or delete_food_entry%MCPV1 %', 'an entry the app logged is sent to the tools that change it at once');
select alike(pg_temp.app_error(pg_temp.edit('0f05', '{"calories": 1}')), 'MCPN1 That entry is more than 30 days old%', 'an entry older than 30 days is refused');
select is(
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"calories": -1}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"calories": 9000, "protein_g": 1, "carbs_g": 1, "fat_g": 1}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"meal_slot": "brunch"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"item_name": null}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"started_at": "2026-12-20"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"is_public": true}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"logged_by_connector": true}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0f01', '{"calories": 480}')), 5),
  'MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1',
  'a negative amount, calories the macros cannot hold, an unknown meal, no name, a time with no offset, visibility, the source, no field and no change are refused');
create function pg_temp.refused(p_flag text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  update private.feature_flags set enabled = false where name = p_flag;
  r := pg_temp.app_error(p_sql);
  update private.feature_flags set enabled = true where name = p_flag;
  return r;
end;
$$;
select is((select string_agg(left(pg_temp.refused(f, q), 5), ' ') from (values
    ('mcp_own_data_write', pg_temp.edit('0f01', '{"calories": 1}')), ('mcp_food_write', pg_temp.edit('0f01', '{"calories": 1}')),
    ('mcp_food_log', pg_temp.edit('0f01', '{"calories": 1}')), ('mcp_own_data_write', pg_temp.del('0f01')),
    ('mcp_food_write', pg_temp.del('0f01')), ('mcp_food_log', pg_temp.del('0f01'))) v(f, q)),
  'MCPF1 MCPF1 MCPF1 MCPF1 MCPF1 MCPF1', 'each needs all three switches');
update private.connector_app_levels set level = 'add' where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.edit('0f01', '{"calories": 1}')) || pg_temp.app_error(pg_temp.del('0f01')), 'MCPF1 %MCPF1 %',
  'an app the runner lets only add is refused both');
update private.connector_app_levels set level = 'edit' where user_id = pg_temp.id('00a1');

-- ── 6. Refused, expired, sent again ──
insert into t select 'gone-late', pg_temp.app(pg_temp.del('0f02'));
update food_log set calories = 110, last_modified_at = now() + interval '3 seconds' where id = pg_temp.id('0f02');
select is(pg_temp.answer((select v from t where k = 'gone-late')), 'stale', 'an entry changed on the phone since the app asked is not deleted');
select is((select calories::int from food_log where id = pg_temp.id('0f02')), 110, 'and stays as the phone left it');
insert into t select 'entry2', pg_temp.entry('0f01');
insert into t select 'banana0', pg_temp.entry('0f02');
insert into t select 'no', pg_temp.app(pg_temp.edit('0f01', '{"calories": 510}', 'pgtap-food-no'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner refuses an edit');
select is(pg_temp.answer((select v from t where k = 'no')), 'not_found', 'and a yes after the no finds nothing');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app(pg_temp.edit('0f01', '{"calories": 510}', 'pgtap-food-no')) r),
  (select row(v ->> 'change_id', 'refused', 'true')::text from t where k = 'no'), 'the app sending it again is told it was refused and asks nothing new');
insert into t select 'old', pg_temp.app(pg_temp.edit('0f01', '{"calories": 520}', 'pgtap-food-old'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
select is(pg_temp.answer((select v from t where k = 'old')), 'expired', 'an edit unanswered for a day is not applied');
select is(pg_temp.answer((select v from t where k = 'old'), false), 'expired', 'and a no comes too late as well');
select is(pg_temp.app(pg_temp.edit('0f01', '{"calories": 520}', 'pgtap-food-old')) ->> 'status', 'expired', 'the app is told it expired');
insert into t select 'no-gone', pg_temp.app(pg_temp.del('0f02'));
select is(pg_temp.answer((select v from t where k = 'no-gone'), false), 'refused', 'the runner refuses a delete');
insert into t select 'old-gone', pg_temp.app(format('mcp_request_food_entry_delete(%L, %L)', pg_temp.id('0f02'), 'pgtap-food-old-gone'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old-gone');
select is(pg_temp.answer((select v from t where k = 'old-gone')), 'expired', 'a delete unanswered for a day is not made');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app(format('mcp_request_food_entry_delete(%L, %L)', pg_temp.id('0f02'), 'pgtap-food-old-gone')) r),
  (select row(v ->> 'change_id', 'expired', 'true')::text from t where k = 'old-gone'), 'and the app sending the delete again is told it expired');
select is(pg_temp.entry('0f01'), (select v from t where k = 'entry2'), 'the entry the edits named is exactly as it was');
select is(pg_temp.entry('0f02'), (select v from t where k = 'banana0'), 'and so is the one the deletes named');
select is((select string_agg(c.status, ' ' order by t.k collate "C") from t join change_requests c on c.id = (t.v ->> 'change_id')::uuid
            where t.k in ('no', 'old', 'no-gone', 'old-gone')),
  'refused refused waiting waiting', 'none of the four is recorded as a change the app made');

-- ── 7. Consent withdrawn ──
insert into t select 'withdrawn', pg_temp.app(pg_temp.edit('0f01', '{"meal_slot": "dinner"}'));
update user_profiles set health_data_consent_at = null where id = pg_temp.id('00a1');
select is(pg_temp.answer((select v from t where k = 'withdrawn')), 'not_found', 'withdrawing health-data consent takes the waiting request, so no answer applies it');
select alike(pg_temp.app_error(pg_temp.edit('0f01', '{"calories": 1}')) || pg_temp.app_error(pg_temp.del('0f01')),
  'MCPF1 Turn on health data consent%MCPF1 Turn on health data consent%', 'and neither can be asked for without it');

select * from finish();
rollback;
