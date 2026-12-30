-- Pins migration 20280728100000 (issue #1684, decisions § 3562): a connected
-- app asks to delete a saved meal or a recipe, and only the runner's answer
-- moves it to Recently deleted. What every kind shares (who may answer,
-- limits, purge) is change_requests_test.sql's, and the trash's own handling
-- of the two kinds is deleted_saved_meals_test.sql's.
--
--   1. Asking changes nothing; the runner sees what the meal holds and the app
--      does not; approved, the meal is in Recently deleted with its foods, and
--      the undo puts every row back.
--   2. Refused, expired, sent again, replaced and stale change nothing.
--   3. Each kind closed each way: a meal's delete answered twice and stale, a
--      recipe's unanswered, refused, expired and sent again. None changes a
--      row, a request or the day's allowance.
--   4. What it needs: switches, Recently deleted, page, level, consent, the
--      app still connected, the runner's own meal.
begin;
select plan(58);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7e000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@mealgone.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '7e000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@mealgone.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'mcp_saved_meals', 'recently_deleted']) f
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
create function pg_temp.del(p_id text, p_request text default null) returns text language sql as $$
  select format('mcp_request_saved_meal_delete(%L, %L)', pg_temp.id(p_id), coalesce(p_request, 'pgtap-mealgone-' || nextval('pg_temp.n')));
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
create function pg_temp.trash() returns jsonb language sql as $$
  select pg_temp.runner('(select coalesce(jsonb_agg(jsonb_build_array(d.item_kind, d.name) order by d.item_kind), ''[]'') from list_deleted_items() d)');
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;
create function pg_temp.expire(p_k text) returns void language sql as $$
  update public.change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = p_k);
$$;

insert into meal_templates (id, user_id, name, meal_slot, item_count) values
  (pg_temp.id('0101'), pg_temp.id('00a1'), 'Oats', 'breakfast', 2), (pg_temp.id('0102'), pg_temp.id('00b2'), 'Theirs', null, 1);
insert into meal_template_items (id, template_id, position, item_name, meal_slot, calories, protein_g, carbs_g, fat_g, external_id) values
  (pg_temp.id('1101'), pg_temp.id('0101'), 0, 'Rolled oats', null, 303.5, 10.6, 54, 5.3, 'off:5000000000001'),
  (pg_temp.id('1102'), pg_temp.id('0101'), 1, 'Max heart rate gel', 'snack', 100, null, 25, null, 'off:5000000000009'),
  (pg_temp.id('1103'), pg_temp.id('0102'), 0, 'Private', null, 1, 1, 1, 1, null);
insert into recipes (id, user_id, name, servings, meal_slot, ingredient_count) values (pg_temp.id('0201'), pg_temp.id('00a1'), 'Stew', 2, 'dinner', 1);
insert into recipe_ingredients (id, recipe_id, position, item_name, quantity, calories, protein_g, carbs_g, fat_g, external_id) values
  (pg_temp.id('1201'), pg_temp.id('0201'), 0, 'Stew', 1.5, 42.8, 49, 12.6, 7.9, 'off:5000000000003');
create function pg_temp.saved() returns jsonb language sql as $$
  select jsonb_build_object(
    'meals', (select jsonb_agg(to_jsonb(m) - 'last_modified_at' order by m.id) from public.meal_templates m where m.user_id = pg_temp.id('00a1')),
    'items', (select jsonb_agg(to_jsonb(i) order by i.position) from public.meal_template_items i where i.template_id = pg_temp.id('0101')),
    'recipes', (select jsonb_agg(to_jsonb(r) - 'last_modified_at' order by r.id) from public.recipes r where r.user_id = pg_temp.id('00a1')),
    'ingredients', (select jsonb_agg(to_jsonb(i) order by i.position) from public.recipe_ingredients i where i.recipe_id = pg_temp.id('0201')));
$$;
insert into t values ('saved0', pg_temp.saved());
insert into t select 'stew read', pg_temp.app(format('mcp_get_saved_meal(%L)', pg_temp.id('0201')));

-- ── 1. Asked, approved, undone ──
insert into t select 'meal', pg_temp.app(pg_temp.del('0101'));
select is((select v - array['change_id', 'expires_at'] from t where k = 'meal'),
  jsonb_build_object('kind', 'saved_meal', 'saved_meal_id', pg_temp.id('0101'), 'action', 'delete', 'fields', null, 'status', 'waiting', 'repeated', false),
  'the app is told which saved meal and that it is waiting, and nothing the meal holds');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'asking changes nothing');
select is(pg_temp.trash(), '[]'::jsonb, 'and puts nothing in Recently deleted');
select is((pg_temp.listed() -> 0) - array['id', 'answered_in', 'created_at', 'expires_at'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'saved_meal', 'item_id', pg_temp.id('0101'), 'item_name', 'Oats', 'item_date', null,
    'action', 'delete', 'status', 'waiting', 'after', null,
    'before', '{"meal_slot": "breakfast", "per_serving": {"calories": 403.5, "protein_g": 10.6, "carbs_g": 79, "fat_g": 5.3}}'::jsonb),
  'the runner sees the meal''s name, its usual meal and one serving');
select unalike(pg_temp.app('mcp_waiting_changes()')::text, '%403.5%', 'the list the app reads holds no amount');
select unalike(pg_temp.app('mcp_waiting_changes()')::text, '%Oats%', 'nor the name');
select is(pg_temp.answer((select v from t where k = 'meal')), 'applied', 'the runner approves');
select is((select count(*)::int from meal_templates where id = pg_temp.id('0101')) + (select count(*)::int from meal_template_items where template_id = pg_temp.id('0101')), 0,
  'the saved meal and its foods are off their tables');
select is(pg_temp.trash(), '[["saved_meal", "Oats"]]'::jsonb, 'and in Recently deleted, not gone for good');
select is((select jsonb_array_length(d.content -> 'meal_template_items') from deleted_items d where d.item_id = pg_temp.id('0101')), 2, 'with both foods');
select is((pg_temp.listed() -> 0 ->> 'status'), 'applied', 'the runner is still shown it, with its undo');
select is((select row(r ->> 'status', r ->> 'repeated')::text from pg_temp.app(pg_temp.del('0101', 'pgtap-mealgone-1')) r), '(applied,true)',
  'the app sending it again is told it was approved and asks nothing new');
select is(pg_temp.undo((select v from t where k = 'meal')), 'undone', 'the runner undoes it');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'which puts back every row, ids and products included');
select is(pg_temp.trash(), '[]'::jsonb, 'and empties Recently deleted of it');

insert into t select 'recipe', pg_temp.app(pg_temp.del('0201'));
select is((select v ->> 'kind' from t where k = 'recipe'), 'recipe', 'a recipe is asked about by the same id');
select is(pg_temp.listed() -> 0 -> 'before',
  jsonb_build_object('meal_slot', 'dinner', 'servings', 2, 'per_serving', (select v -> 'per_serving' from t where k = 'stew read')),
  'and the runner sees its servings and the serving the app reads');
select is(pg_temp.answer((select v from t where k = 'recipe')), 'applied', 'approved');
select is(pg_temp.trash(), '[["recipe", "Stew"]]'::jsonb, 'it is in Recently deleted');
select is(pg_temp.runner(format('restore_deleted_item(%L, %L)', 'recipe', pg_temp.id('0201'))) #>> '{}', 'restored', 'where the runner restores it themselves');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'exactly as it was');

-- ── 2. Refused, expired, sent again, replaced, stale ──
insert into t select 'no', pg_temp.app(pg_temp.del('0101'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner refuses');
select is((select row(r ->> 'status', r ->> 'repeated')::text from pg_temp.app(pg_temp.del('0101', 'pgtap-mealgone-' || currval('pg_temp.n'))) r), '(refused,true)',
  'and the app sending it again is told so');
insert into t select 'old sql', to_jsonb(pg_temp.del('0101'));
insert into t select 'old', pg_temp.app((select v #>> '{}' from t where k = 'old sql'));
select pg_temp.expire('old');
select is(pg_temp.answer((select v from t where k = 'old')), 'expired', 'a delete unanswered for a day is not made');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'old sql')) r),
  (select row(v ->> 'change_id', 'expired', 'true')::text from t where k = 'old'), 'the app sending it again is told it expired and asks nothing new');
delete from change_requests where user_id = pg_temp.id('00a1');
insert into t select 'first', pg_temp.app(pg_temp.del('0201'));
insert into t select 'second', pg_temp.app(pg_temp.del('0201'));
select is(pg_temp.answer((select v from t where k = 'first')), 'not_found', 'a second request for one recipe replaces the first');
update recipes set servings = 3, last_modified_at = now() + interval '1 second' where id = pg_temp.id('0201');
select is(pg_temp.answer((select v from t where k = 'second')), 'stale', 'a recipe the runner changed since the app asked is not deleted');
update recipes set servings = 2 where id = pg_temp.id('0201');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'through all four the meal and the recipe are exactly as they were');
select is(pg_temp.trash(), '[]'::jsonb, 'and Recently deleted is empty');

-- ── 3. Each kind, closed each way ──
insert into t select 'twice', pg_temp.app(pg_temp.del('0101'));
select is(pg_temp.answer((select v from t where k = 'twice')), 'applied', 'a saved meal delete is approved once');
select is(pg_temp.answer((select v from t where k = 'twice')) || ' ' || pg_temp.answer((select v from t where k = 'twice'), false), 'not_found not_found',
  'a second yes and a no after it find nothing');
select is(pg_temp.trash(), '[["saved_meal", "Oats"]]'::jsonb, 'and the meal is in Recently deleted once');
select is(pg_temp.undo((select v from t where k = 'twice')), 'undone', 'the runner undoes the delete approved once');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'and the meal is back as it was');

insert into t select 'stale meal sql', to_jsonb(pg_temp.del('0101'));
insert into t select 'stale meal', pg_temp.app((select v #>> '{}' from t where k = 'stale meal sql'));
update meal_template_items set calories = 1 where id = pg_temp.id('1101');
select is(pg_temp.answer((select v from t where k = 'stale meal')), 'stale', 'a saved meal with one food changed since the app asked is not deleted');
update meal_template_items set calories = 303.5 where id = pg_temp.id('1101');
select is(pg_temp.answer((select v from t where k = 'stale meal')), 'not_found', 'and a yes once the food is put back finds nothing');

insert into t select 'no recipe sql', to_jsonb(pg_temp.del('0201'));
insert into t select 'no recipe', pg_temp.app((select v #>> '{}' from t where k = 'no recipe sql'));
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'asking to delete a recipe changes nothing');
select is(pg_temp.trash(), '[]'::jsonb, 'and asking about a recipe puts nothing in Recently deleted');
select is(pg_temp.answer((select v from t where k = 'no recipe'), false), 'refused', 'the runner refuses a recipe delete');
select is(pg_temp.answer((select v from t where k = 'no recipe')), 'not_found', 'and a yes after the no finds nothing');
insert into t select 'old recipe sql', to_jsonb(pg_temp.del('0201'));
insert into t select 'old recipe', pg_temp.app((select v #>> '{}' from t where k = 'old recipe sql'));
select pg_temp.expire('old recipe');
select is(pg_temp.answer((select v from t where k = 'old recipe')), 'expired', 'a recipe delete unanswered for a day is not made');
select is(pg_temp.answer((select v from t where k = 'old recipe'), false), 'expired', 'and a no comes too late as well');
create function pg_temp.closed() returns jsonb language sql as $$
  select jsonb_build_object(
    'saved', pg_temp.saved(),
    'trash', (select jsonb_agg(to_jsonb(d) order by d.item_kind, d.item_id) from public.deleted_items d where d.user_id = pg_temp.id('00a1')),
    'requests', (select jsonb_agg(to_jsonb(c) order by c.request_id) from public.change_requests c where c.user_id = pg_temp.id('00a1')),
    'spent', (select jsonb_agg(to_jsonb(l) order by l.bucket, l.window_start) from public.rate_limits l where l.user_id = pg_temp.id('00a1')));
$$;
insert into t values ('closed', pg_temp.closed());
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'no recipe sql')) r),
  (select row(v ->> 'change_id', 'refused', 'true')::text from t where k = 'no recipe'), 'the app sending the refused recipe delete again is told it was refused');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'old recipe sql')) r),
  (select row(v ->> 'change_id', 'expired', 'true')::text from t where k = 'old recipe'), 'sending the one a day old again that it expired');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app((select v #>> '{}' from t where k = 'stale meal sql')) r),
  (select row(v ->> 'change_id', 'stale', 'true')::text from t where k = 'stale meal'), 'and sending the stale meal delete again that the meal had changed');
select is(pg_temp.closed(), (select v from t where k = 'closed'),
  'the meal, the recipe, Recently deleted, every request and the day''s allowance are exactly as they were, with no request added');
select is(pg_temp.saved(), (select v from t where k = 'saved0'), 'the meal and the recipe are exactly as they were before any request');
select is(pg_temp.trash(), '[]'::jsonb, 'and Recently deleted is empty after every closed request was sent again');
select is((select string_agg(c.status, ' ' order by t.k collate "C") from t join change_requests c on c.id = (t.v ->> 'change_id')::uuid
            where t.k in ('no recipe', 'old recipe', 'stale meal')),
  'refused waiting stale', 'none of the three is recorded as a change the app made');

-- ── 4. What it needs ──
create function pg_temp.refused(p_flag text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  update private.feature_flags set enabled = false where name = p_flag;
  r := pg_temp.app_error(p_sql);
  update private.feature_flags set enabled = true where name = p_flag;
  return r;
end;
$$;
select is((select string_agg(left(pg_temp.refused(f, pg_temp.del('0101')), 5), ' ') from unnest(array['mcp_own_data_write', 'mcp_saved_meals', 'recently_deleted']) f),
  'MCPF1 MCPF1 MCPF1', 'it needs both switches and Recently deleted, so an approved delete can always be undone');
select alike(pg_temp.refused('recently_deleted', pg_temp.del('0101')), 'MCPF1 Recently deleted is not switched on%', 'and says which when it is the trash');
select alike(pg_temp.app_error(pg_temp.del('0102')), 'MCPN1 The runner has no saved meal%', 'another runner''s meal cannot be asked about');
select alike(pg_temp.app_error('mcp_request_saved_meal_delete(null, ''pgtap-mealgone-null'')'), 'MCPN1 The runner has no saved meal%', 'nor no id at all');
update private.connector_app_levels set level = 'add' where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.del('0101')), 'MCPF1%', 'an app the runner lets only add cannot ask');
update private.connector_app_levels set level = 'edit' where user_id = pg_temp.id('00a1');
update private.connector_consent_pages set page_version = 2 where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.del('0101')), 'MCPF1%', 'nor one approved before saved meals were on the consent page');
update private.connector_consent_pages set page_version = 3 where user_id = pg_temp.id('00a1');
insert into t select 'gone', pg_temp.app(pg_temp.del('0101'));
update auth.oauth_consents set revoked_at = now() where user_id = pg_temp.id('00a1');
select is(pg_temp.answer((select v from t where k = 'gone')), 'not_found', 'removing the app closes what it asked');
update auth.oauth_consents set revoked_at = null where user_id = pg_temp.id('00a1');
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id = pg_temp.id('00a1')
  on conflict do nothing;
update user_profiles set health_data_consent_at = null where id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.del('0101')), 'MCPF1 Turn on health data consent%', 'it cannot be asked for without health-data consent');
select is((select count(*)::int from meal_templates where user_id = pg_temp.id('00a1')) + (select count(*)::int from recipes where user_id = pg_temp.id('00a1')), 2,
  'and the withdrawal leaves both saved meals where they were');

select * from finish();
rollback;
