-- Pins migration 20280613100000 (decisions § 3338): the connector's food
-- tools after the runner's own edit, after a delete, and around a name that
-- mentions heart rate.
--
--   1. A log_food retry answers with the first entries after the runner
--      corrected them, writes nothing, and holds back a name that now mentions
--      heart rate.
--   2. The undo of a delete logs the entry again with its product, from the
--      kept delete or from the trash, and only for the same food.
--   3. mcp_list_food_log returns the caller's own entries newest first with
--      such a name null, as the caller, and to the connector's role only.
begin;
select plan(20);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpfoodretry.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpfoodretry.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now()
 where id in ('3f000000-0000-4000-8000-0000000000a1', '3f000000-0000-4000-8000-0000000000b2');
insert into private.feature_flags (name, enabled)
values ('mcp_food_log', true), ('mcp_food_write', true), ('recently_deleted', false)
  on conflict (name) do update set enabled = excluded.enabled, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now());

create function pg_temp.id(p_n text) returns uuid language sql immutable as $$ select ('3f000000-0000-4000-8000-00000000f' || p_n)::uuid $$;

create temporary table said (k text primary key, v jsonb) on commit drop;
grant all on said to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'revoked' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-0000000000ff","client_id":"c1"}'
    when 'a' then '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"authenticated"}'
    else ''
  end, true);
$$;
create function pg_temp.log(
  p_request text,
  p_entries jsonb default '[{"item_name":"Rice","calories":200,"is_estimate":false},{"item_name":"Beans","calories":150,"is_estimate":false}]'
) returns jsonb language sql as $$
  select jsonb_build_object('entries', jsonb_agg(l.entry order by l.n), 'repeated', bool_or(l.repeated))
    from mcp_log_food(jsonb_build_object('request_id', p_request, 'entries', p_entries))
         with ordinality as l(entry, repeated, n);
$$;
create function pg_temp.undo(p_n text, p_name text) returns jsonb language sql as $$
  select pg_temp.log('undo-' || replace(pg_temp.id(p_n)::text, '-', ''),
    jsonb_build_array(jsonb_build_object('item_name', p_name, 'calories', 300, 'is_estimate', false)));
$$;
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

-- ── 1. A retry after the runner's own edit ──
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said select 'meal', pg_temp.log('retry-req-0001');
reset role;
select pg_temp.act_as('a');
set local role authenticated;
update food_log
   set calories = calories + 1,
       item_name = case when item_name = 'Rice' then 'Rice, heart rate 150' else item_name end
 where user_id = '3f000000-0000-4000-8000-0000000000a1' and external_id like 'mcp:retry-req-0001:%';
reset role;
select is((select count(*)::int from food_log where user_id = '3f000000-0000-4000-8000-0000000000a1' and logged_by_connector), 0,
  'both entries are the runner''s once they corrected them');
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said select 'again', pg_temp.log('retry-req-0001');
reset role;
select is((select v -> 'repeated' from said where k = 'again'), 'true', 'the retry is still a repeat');
select is(pg_temp.entries(), 2, 'and logs nothing a second time');
select is((select array[v #>> '{entries,0,id}', v #>> '{entries,1,id}'] from said where k = 'again'),
  (select array[v #>> '{entries,0,id}', v #>> '{entries,1,id}'] from said where k = 'meal'),
  'it answers with the first entries, in their order');
select is((select array[v #> '{entries,0,item_name}', v #> '{entries,1,item_name}'] from said where k = 'again'),
  array['null'::jsonb, '"Beans"'::jsonb], 'a name the runner gave one that mentions heart rate is held back');
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.log('retry-req-0001', '[{"item_name":"Tea","is_estimate":false}]') $$),
  '^MCPV1 this request_id already logged a different meal', 'the same request_id with another meal is still refused');
reset role;
select is(pg_temp.entries(), 2, 'and writes nothing');

-- ── 2. The undo of a delete keeps the product ──
select pg_temp.act_as('none');
insert into food_log (id, user_id, item_name, calories, product_ref, logged_by_connector, external_id)
values
  (pg_temp.id('101'), '3f000000-0000-4000-8000-0000000000a1', 'Rolled oats', 300, 'off:5000000000001', true, 'mcp:retry-req-0101:x:1'),
  (pg_temp.id('102'), '3f000000-0000-4000-8000-0000000000a1', 'Yogurt', 300, 'off:5000000000002', true, 'mcp:retry-req-0102:x:1'),
  (pg_temp.id('103'), '3f000000-0000-4000-8000-0000000000a1', 'Granola', 300, 'usda:170000', true, 'mcp:retry-req-0103:x:1');
select pg_temp.act_as('app');
set local role mcp_connector;
select lives_ok($$ select mcp_delete_food_entry(pg_temp.id('101')), mcp_delete_food_entry(pg_temp.id('102')) $$, 'two entries with a product are deleted');
reset role;
select is((select product_ref from private.mcp_food_deletions where entry_id = pg_temp.id('101')), 'off:5000000000001',
  'the kept delete holds the product');
set local role mcp_connector;
insert into said select 'oats', pg_temp.undo('101', 'Rolled oats');
insert into said select 'cake', pg_temp.undo('102', 'Cake');
reset role;
select is((select f.product_ref from food_log f, said s where s.k = 'oats' and f.id = (s.v #>> '{entries,0,id}')::uuid), 'off:5000000000001',
  'the undo logs the entry again with its product');
select ok(not (select v #> '{entries,0}' ? 'product_ref' from said where k = 'oats'), 'which the reply does not carry');
select is((select f.product_ref from food_log f, said s where s.k = 'cake' and f.id = (s.v #>> '{entries,0,id}')::uuid), null,
  'an undo id sent with another food takes no product');

update private.feature_flags set enabled = true where name = 'recently_deleted';
set local role mcp_connector;
select lives_ok($$ select mcp_delete_food_entry(pg_temp.id('103')) $$, 'with Recently deleted on, the delete goes to the trash');
reset role;
-- The kept delete lasts a day; the trash outlives it.
delete from private.mcp_food_deletions where entry_id = pg_temp.id('103');
set local role mcp_connector;
insert into said select 'granola', pg_temp.undo('103', 'Granola');
reset role;
select is((select f.product_ref from food_log f, said s where s.k = 'granola' and f.id = (s.v #>> '{entries,0,id}')::uuid), 'usda:170000',
  'after the kept delete is purged the undo takes the product from the trash');

-- ── 3. The list ──
select pg_temp.act_as('none');
insert into food_log (id, user_id, item_name, calories, started_at)
values
  (pg_temp.id('201'), '3f000000-0000-4000-8000-0000000000a1', 'Max heart rate gel', 100, now() - interval '3 days 10 minutes'),
  (pg_temp.id('202'), '3f000000-0000-4000-8000-0000000000a1', 'Banana', 105, now() - interval '3 days 20 minutes'),
  (pg_temp.id('203'), '3f000000-0000-4000-8000-0000000000a1', 'Outside the window', 1, now() - interval '4 days'),
  (pg_temp.id('204'), '3f000000-0000-4000-8000-0000000000b2', 'Their entry', 1, now() - interval '3 days 15 minutes');
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said
select 'list', jsonb_agg(r order by o)
  from mcp_list_food_log(now() - interval '3 days 30 minutes', now() - interval '3 days', 1000) with ordinality as x(r, o);
insert into said
select 'one', jsonb_agg(r order by o)
  from mcp_list_food_log(now() - interval '3 days 30 minutes', now() - interval '3 days', 1) with ordinality as x(r, o);
reset role;
select is((select array(select r ->> 'id' from jsonb_array_elements(v) with ordinality as x(r, o) order by o) from said where k = 'list'),
  array[pg_temp.id('201')::text, pg_temp.id('202')::text],
  'the caller''s own entries inside the window, newest first, and nobody else''s');
select is((select array[v #> '{0,item_name}', v #> '{1,item_name}'] from said where k = 'list'),
  array['null'::jsonb, '"Banana"'::jsonb], 'a name that mentions heart rate is held back, the others are not');
select is((select array(select k.key from jsonb_object_keys(v -> 0) as k(key) order by k.key collate "C") from said where k = 'list'),
  array['calories', 'carbs_g', 'cholesterol_mg', 'fat_g', 'fiber_g', 'id', 'is_estimate', 'item_name', 'logged_by_connector',
        'meal_slot', 'protein_g', 'saturated_fat_g', 'sodium_mg', 'started_at', 'sugar_g'],
  'a row carries the columns list_food_log shows and no external_id, user_id or product');
select is((select array(select r ->> 'id' from jsonb_array_elements(v) r) from said where k = 'one'), array[pg_temp.id('201')::text],
  'the limit keeps the newest');
select pg_temp.act_as('revoked');
set local role mcp_connector;
select is((select count(*)::int from mcp_list_food_log(now() - interval '5 days', now(), 1000)), 0,
  'a revoked session reads nothing: the function checks the session itself');
reset role;
select ok(
  (select p.prosecdef from pg_proc p where p.oid = 'public.mcp_list_food_log(timestamptz, timestamptz, integer)'::regprocedure)
  and not has_function_privilege('authenticated', 'public.mcp_list_food_log(timestamptz, timestamptz, integer)', 'execute')
  and not has_function_privilege('anon', 'public.mcp_list_food_log(timestamptz, timestamptz, integer)', 'execute')
  and has_function_privilege('mcp_connector', 'public.mcp_list_food_log(timestamptz, timestamptz, integer)', 'execute'),
  'it runs as its owner like the other connector reads, and only the connector''s role may call it');

select * from finish();
rollback;
