-- Pins migration 20280619100000 (decisions § 3368): the connector's used food
-- request ids, and the names a change or a delete answers with.
--
--   1. With Recently deleted off, a retry after the runner deleted the meal in
--      the app is refused, from log_food and from log_saved_meal, and spends
--      none of the day's limit; an undo is used once a delete.
--   2. The record holds no food, no API role reaches it, and it goes after 30
--      days, on a consent withdrawal and with the account.
--   3. update_food_entry and delete_food_entry hold back a name that mentions
--      heart rate, an update neither replaces nor gives one, so its undo always
--      works, and a delete's undo puts it back while it is kept, then says it is
--      too late.
--
-- Two calls at once are serialised by the advisory lock both functions take
-- before they look; one session cannot show that here.
begin;
select plan(41);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpfoodids.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpfoodids.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now()
 where id in ('3f000000-0000-4000-8000-0000000000a1', '3f000000-0000-4000-8000-0000000000b2');
insert into private.feature_flags (name, enabled)
values ('mcp_food_log', true), ('mcp_food_write', true), ('mcp_saved_meals', true), ('recently_deleted', false)
  on conflict (name) do update set enabled = excluded.enabled, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now()),
       ('3f000000-0000-4000-8000-00000000005b', '3f000000-0000-4000-8000-0000000000b2', now(), now());

create function pg_temp.id(p_n text) returns uuid language sql immutable as $$ select ('3f000000-0000-4000-8000-00000000f' || p_n)::uuid $$;
insert into meal_templates (id, user_id, name, item_count, last_modified_at) values (pg_temp.id('301'), '3f000000-0000-4000-8000-0000000000a1', 'Breakfast', 0, now());
insert into meal_template_items (template_id, position, item_name, meal_slot, calories)
values (pg_temp.id('301'), 0, 'Heart rate gel', 'breakfast', 100);

create temporary table said (k text primary key, v jsonb) on commit drop;
grant all on said to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'app of b' then '{"sub":"3f000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005b","client_id":"c1"}'
    when 'a' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"authenticated"}'
    else ''
  end, true);
$$;
create function pg_temp.log(p_request text, p_entries jsonb default '[{"item_name":"Rice","calories":200,"is_estimate":false},{"item_name":"Beans","calories":150,"is_estimate":false}]')
returns jsonb language sql as $$
  select jsonb_build_object('entries', jsonb_agg(l.entry order by l.n), 'repeated', bool_or(l.repeated))
    from mcp_log_food(jsonb_build_object('request_id', p_request, 'entries', p_entries))
         with ordinality as l(entry, repeated, n);
$$;
create function pg_temp.log_saved(p_request text) returns jsonb language sql as $$
  select jsonb_build_object('entries', jsonb_agg(l.entry), 'repeated', bool_or(l.repeated))
    from mcp_log_saved_meal(jsonb_build_object('request_id', p_request, 'saved_meal_id', pg_temp.id('301'))) l;
$$;
create function pg_temp.undo_id(p_id uuid) returns text language sql immutable as $$ select 'undo-' || replace(p_id::text, '-', '') $$;
create function pg_temp.refusal(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'not refused';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;
create function pg_temp.entries() returns integer language sql as $$
  select count(*)::int from food_log where user_id = '3f000000-0000-4000-8000-0000000000a1' $$;
create function pg_temp.spent() returns integer language sql as $$
  select coalesce(sum(count), 0)::int from rate_limits
   where user_id = '3f000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day' $$;
create function pg_temp.runner_deletes_all() returns void language plpgsql as $$
begin
  perform pg_temp.act_as('a');
  set local role authenticated;
  delete from public.food_log where user_id = '3f000000-0000-4000-8000-0000000000a1';
  reset role;
  perform pg_temp.act_as('app');
end;
$$;

-- ── 1. A retry after the meal is gone ──
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said select 'meal', pg_temp.log('ids-req-0001');
insert into said select 'saved', pg_temp.log_saved('ids-req-0002');
reset role;
select is((select array[(select v ->> 'repeated' from said where k = 'meal'), (select v ->> 'repeated' from said where k = 'saved')]),
  array['false', 'false'], 'a meal and a saved meal are logged');
select pg_temp.runner_deletes_all();
select is(pg_temp.entries(), 0, 'the runner deletes both in the app');
select is((select count(*)::int from deleted_items where user_id = '3f000000-0000-4000-8000-0000000000a1'), 0, 'which keeps nothing in the trash');
insert into said select 'spent', to_jsonb(pg_temp.spent());
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.log('ids-req-0001') $$),
  '^MCPV1 this request_id already logged a meal, which was deleted since', 'a retry of log_food is refused');
select matches(pg_temp.refusal($$ select pg_temp.log('ids-req-0001', '[{"item_name":"Tea","is_estimate":false}]') $$),
  '^MCPV1 this request_id already logged a meal, which was deleted since', 'with another meal too');
select matches(pg_temp.refusal($$ select pg_temp.log_saved('ids-req-0002') $$),
  '^MCPV1 this request_id already logged a meal, which was deleted since', 'so is one of log_saved_meal');
select matches(pg_temp.refusal($$ select pg_temp.log('ids-req-0002') $$),
  '^MCPV1 this request_id already logged a meal, which was deleted since', 'one request_id names one meal across both');
reset role;
select is(pg_temp.entries(), 0, 'nothing is logged again');
select is(pg_temp.spent(), (select v::int from said where k = 'spent'), 'and none of the day''s limit is spent');
select pg_temp.act_as('app of b');
set local role mcp_connector;
select is(pg_temp.log('ids-req-0001') -> 'repeated', 'false', 'another runner may use the same id');
select pg_temp.act_as('app');
select is(pg_temp.log('ids-req-0003') -> 'repeated', 'false', 'a new id logs the meal again');
select is(pg_temp.log('ids-req-0003') -> 'repeated', 'true', 'and its own retry answers the entries');
reset role;
select is(pg_temp.entries(), 2, 'the retried meal is in the log once');
select matches(pg_temp.refusal($$ select pg_temp.log('ids-req-0004', '[{"item_name":" ","is_estimate":false}]') $$), '^MCPV1', 'a refused meal');
select is((select count(*)::int from private.mcp_food_requests where request_id = 'ids-req-0004'), 0, 'leaves its id unused');

-- An undo is one use of the delete it came from.
insert into food_log (id, user_id, item_name, calories, logged_by_connector, external_id)
values (pg_temp.id('101'), '3f000000-0000-4000-8000-0000000000a1', 'Oats', 300, true, 'mcp:ids-req-0101:x:1');
set local role mcp_connector;
insert into said select 'gone', mcp_delete_food_entry(pg_temp.id('101'));
insert into said select 'copy', pg_temp.log(pg_temp.undo_id(pg_temp.id('101')), '[{"item_name":"Oats","calories":300,"is_estimate":false}]');
reset role;
select pg_temp.runner_deletes_all();
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.log(pg_temp.undo_id(pg_temp.id('101')), '[{"item_name":"Oats","calories":300,"is_estimate":false}]') $$),
  '^MCPV1 this request_id already logged a meal, which was deleted since', 'an undo sent again after the runner deleted its copy is refused');
reset role;
insert into food_log (id, user_id, item_name, calories, logged_by_connector, external_id)
values (pg_temp.id('101'), '3f000000-0000-4000-8000-0000000000a1', 'Oats', 300, true, 'mcp:ids-req-0101:x:1');
set local role mcp_connector;
insert into said select 'gone twice', mcp_delete_food_entry(pg_temp.id('101'));
select is(pg_temp.log(pg_temp.undo_id(pg_temp.id('101')), '[{"item_name":"Oats","calories":300,"is_estimate":false}]') -> 'repeated', 'false',
  'an entry that came back and was deleted again can be undone again');
reset role;

-- ── 2. The record ──
select is((select array_agg(column_name::text order by column_name::text) from information_schema.columns
            where table_schema = 'private' and table_name = 'mcp_food_requests'),
  array['created_at', 'request_id', 'user_id'], 'it holds whose the id is and when, and nothing of the meal');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'mcp_connector']) r, unnest(array['select', 'insert', 'update', 'delete']) p
            where has_table_privilege(r, 'private.mcp_food_requests', p)), 0, 'no client role and not the connector''s can reach it');
select ok(not has_function_privilege('mcp_connector', 'private.purge_stale_mcp_food_requests()', 'execute')
  and not has_function_privilege('authenticated', 'private.purge_stale_mcp_food_requests()', 'execute')
  and not has_function_privilege('service_role', 'private.purge_stale_mcp_food_requests()', 'execute')
  and not has_function_privilege('authenticated', 'private.mcp_food_shown(jsonb)', 'execute'), 'nor run its purge');
update private.mcp_food_requests set created_at = now() - interval '31 days' where request_id = 'ids-req-0001';
update private.mcp_food_requests set created_at = now() - interval '29 days' where request_id = 'ids-req-0002';
select is(private.purge_stale_mcp_food_requests() || ' ' || (select command from cron.job where jobname = 'purge-stale-mcp-food-requests'),
  '2 select private.purge_stale_mcp_food_requests()', 'ids go after 30 days, both runners'' of that name, on the purge''s own schedule');
select is((select count(*)::int from private.mcp_food_requests where request_id = 'ids-req-0002'), 1, 'and not before');

-- ── 3. Names ──
set local role mcp_connector;
insert into said select 'gel', pg_temp.log_saved('ids-req-0301') -> 'entries' -> 0;
insert into said select 'changed', mcp_update_food_entry((select (v ->> 'id')::uuid from said where k = 'gel'), '{"calories": 110}');
select is((select array[v #> '{entry,item_name}', v #> '{previous,item_name}', v #> '{entry,calories}'] from said where k = 'changed'),
  array['null'::jsonb, 'null', '110'], 'an entry from a saved meal is changed without its name coming back');
select matches(pg_temp.refusal($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from said where k = 'gel'), '{"item_name": "Gel"}') $$),
  '^MCPV1 This entry''s name mentions heart rate', 'the name cannot be replaced, since the undo could not put it back');
insert into said select 'gel gone', mcp_delete_food_entry((select (v ->> 'id')::uuid from said where k = 'gel'));
insert into said select 'gel gone again', mcp_delete_food_entry((select (v ->> 'id')::uuid from said where k = 'gel'));
select is((select jsonb_agg(v -> 'item_name') from said where k in ('gel gone', 'gel gone again')), '[null, null]'::jsonb,
  'nor does it come back from a delete, or from its retry');
insert into said select 'gel back', pg_temp.log(pg_temp.undo_id((select (v ->> 'id')::uuid from said where k = 'gel')), '[{"calories":110,"is_estimate":false}]');
select is((select v #> '{entries,0,item_name}' from said where k = 'gel back'), 'null'::jsonb, 'the undo, which has no name to send, logs it and still holds the name back');
select is(pg_temp.log(pg_temp.undo_id((select (v ->> 'id')::uuid from said where k = 'gel')), '[{"calories":110,"is_estimate":false}]') -> 'repeated', 'true', 'and that undo, sent again, answers what it did');
select matches(pg_temp.refusal($$ select pg_temp.log('ids-req-0302', '[{"calories":110,"is_estimate":false}]') $$),
  '^MCPV1 entry 1: needs item_name', 'any other meal still needs its names');
select matches(pg_temp.refusal($$ select pg_temp.log('undo-3f00000000004000800000000000abcd', '[{"calories":110,"is_estimate":false}]') $$),
  '^MCPV1 it is too late to undo this delete', 'an undo of nothing that was kept is too late');

insert into said select 'lentils', pg_temp.log('ids-req-0303', '[{"item_name":"Lentils","calories":110,"is_estimate":false}]') -> 'entries' -> 0;
select matches(pg_temp.refusal($$ select mcp_update_food_entry((select (v ->> 'id')::uuid from said where k = 'lentils'), '{"item_name": "Heart rate lentils", "calories": 5}') $$),
  '^MCPV1 Threkir reads that name as mentioning heart rate', 'an entry is not renamed to a name that would be held back');
insert into said select 'renamed', mcp_update_food_entry((select (v ->> 'id')::uuid from said where k = 'lentils'), '{"item_name": "Red lentils"}');
select is((select array[v #>> '{entry,item_name}', v #>> '{previous,item_name}', v #>> '{previous,calories}'] from said where k = 'renamed'),
  array['Red lentils', 'Lentils', '110.0'], 'the refusal wrote nothing, and another name is taken');
select is(mcp_update_food_entry((select (v ->> 'id')::uuid from said where k = 'lentils'), '{"item_name": "Lentils"}') #>> '{entry,item_name}',
  'Lentils', 'and undone');

-- The function code deployed before the migration sends a name held back as "null".
insert into said select 'old gel', pg_temp.log_saved('ids-req-0304') -> 'entries' -> 0;
insert into said select 'old gone', mcp_delete_food_entry((select (v ->> 'id')::uuid from said where k = 'old gel'));
insert into said select 'old back', pg_temp.log(pg_temp.undo_id((select (v ->> 'id')::uuid from said where k = 'old gel')), '[{"item_name":"null","calories":100,"is_estimate":false}]');
insert into said select 'late gel', pg_temp.log_saved('ids-req-0305') -> 'entries' -> 0;
insert into said select 'late gone', mcp_delete_food_entry((select (v ->> 'id')::uuid from said where k = 'late gel'));
reset role;
select is((select f.item_name from food_log f, said s where s.k = 'old back' and f.id = (s.v #>> '{entries,0,id}')::uuid), 'Heart rate gel',
  'an undo naming its food "null" gets the kept name back');
update private.mcp_food_deletions set deleted_at = now() - interval '25 hours' where user_id = '3f000000-0000-4000-8000-0000000000a1';
insert into said select 'count', to_jsonb(pg_temp.entries());
set local role mcp_connector;
select is((select count(*)::int from unnest(array['{}', '{"item_name":null}', '{"item_name":"null"}']::jsonb[]) n
            where pg_temp.refusal(format('select pg_temp.log(%L, %L)', pg_temp.undo_id((select (v ->> 'id')::uuid from said where k = 'late gel')),
              jsonb_build_array('{"calories":100,"is_estimate":false}'::jsonb || n)))
              ~ '^MCPV1 it is too late to undo this delete'), 3, 'a day later such an undo is told it is too late, however the name is missing');
select is(pg_temp.log(pg_temp.undo_id((select (v ->> 'id')::uuid from said where k = 'gel')), '[{"calories":110,"is_estimate":false}]') -> 'repeated', 'true',
  'but one already done still answers its entry');
select is(pg_temp.log('ids-req-0306', '[{"item_name":"null","calories":1,"is_estimate":false}]') #>> '{entries,0,item_name}', 'null',
  'outside an undo "null" is a name like any other');
reset role;
select is(pg_temp.entries(), (select v::int + 1 from said where k = 'count'), 'of these only the last logged anything');
update private.feature_flags set enabled = true where name = 'recently_deleted';
set local role mcp_connector;
insert into said select 'trash gel', pg_temp.log_saved('ids-req-0307') -> 'entries' -> 0;
insert into said select 'trash gone', mcp_delete_food_entry((select (v ->> 'id')::uuid from said where k = 'trash gel'));
reset role;
update private.mcp_food_deletions set deleted_at = now() - interval '25 hours' where user_id = '3f000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select is(pg_temp.log(pg_temp.undo_id((select (v ->> 'id')::uuid from said where k = 'trash gel')), '[{"calories":100,"is_estimate":false}]') -> 'repeated', 'false',
  'with the entry in the trash the undo still works after the day');
reset role;
select is((select f.item_name from food_log f, said s where s.k = 'gel back' and f.id = (s.v #>> '{entries,0,id}')::uuid), 'Heart rate gel',
  'the diary has the name in full');

update user_profiles set health_data_consent_at = null where id = '3f000000-0000-4000-8000-0000000000a1';
select is((select count(*)::int from private.mcp_food_requests where user_id = '3f000000-0000-4000-8000-0000000000a1'), 0,
  'a consent withdrawal erases the ids');
insert into private.mcp_food_requests (user_id, request_id) values ('3f000000-0000-4000-8000-0000000000b2', 'ids-req-0900');
delete from auth.users where id = '3f000000-0000-4000-8000-0000000000b2';
select is((select count(*)::int from private.mcp_food_requests where user_id = '3f000000-0000-4000-8000-0000000000b2'), 0, 'and so does deleting the account');

select * from finish();
rollback;
