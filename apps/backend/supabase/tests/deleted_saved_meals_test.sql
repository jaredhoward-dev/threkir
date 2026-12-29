-- Pins 20280727200000 and 20280727200100 (issue #1684, decisions § 3555):
-- saved meals and recipes in Recently deleted.
--
--   1. Another runner reaches neither a live meal nor one in the trash.
--   2. A delete takes the meal and its foods off their tables; a restore puts
--      back identical rows under the same ids.
--   3. The export's role reads the whole item from the trash.
--   4. A restore over a meal saved since with the same external id overwrites
--      nothing, and Delete for good removes the copy.
--   5. A consent withdrawal takes a food entry out of the trash and leaves a
--      saved meal, there and on its table.
--   6. Expiry at 28 days and not before.
--   7. The list of child tables matches the foreign keys in the catalogue, and
--      the CHECK is validated.
--   8. Account deletion leaves nothing.
begin;
select plan(41);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('6d000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mealtrash.local', '', now(), now()),
  ('6d000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mealtrash.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '6d000000-%';

insert into meal_templates (id, user_id, name, meal_slot, item_count, external_id, last_modified_at, created_at) values
  ('6d000000-0000-4000-8000-000000000e01', '6d000000-0000-4000-8000-0000000000a1', 'Race breakfast', 'breakfast', 2, 'ext-meal',
   '2031-03-02 07:00:00.000123+00', '2031-03-01 07:00+00');
insert into meal_template_items (id, template_id, position, item_name, meal_slot, calories, protein_g, carbs_g, fat_g, external_id) values
  ('6d000000-0000-4000-8000-000000000e11', '6d000000-0000-4000-8000-000000000e01', 0, 'Porridge', 'breakfast', 350.5, 12.5, 55.1, 7, 'off:123'),
  ('6d000000-0000-4000-8000-000000000e12', '6d000000-0000-4000-8000-000000000e01', 1, 'Banana', null, 105, null, 27, null, null);

insert into recipes (id, user_id, name, servings, meal_slot, ingredient_count, external_id, last_modified_at, created_at) values
  ('6d000000-0000-4000-8000-000000000c01', '6d000000-0000-4000-8000-0000000000a1', 'Rice bowl', 2.5, 'dinner', 2, 'ext-recipe',
   '2031-03-02 18:00:00.000456+00', '2031-03-01 18:00+00');
insert into recipe_ingredients (id, recipe_id, position, item_name, quantity, calories, protein_g, carbs_g, fat_g, external_id) values
  ('6d000000-0000-4000-8000-000000000c11', '6d000000-0000-4000-8000-000000000c01', 0, 'Rice', 1.5, 260, 5.4, 57, 0.6, 'off:456'),
  ('6d000000-0000-4000-8000-000000000c12', '6d000000-0000-4000-8000-000000000c01', 1, 'Egg', 2, 78, 6.3, null, 5.3, null);

create or replace function pg_temp.stored(p_kind text) returns jsonb language sql security definer as $$
  select case p_kind
    when 'saved_meal' then (select jsonb_build_array(
      (select jsonb_agg(to_jsonb(t)) from public.meal_templates t where t.id = '6d000000-0000-4000-8000-000000000e01'),
      (select jsonb_agg(to_jsonb(i) order by i.id) from public.meal_template_items i where i.template_id = '6d000000-0000-4000-8000-000000000e01')))
    when 'recipe' then (select jsonb_build_array(
      (select jsonb_agg(to_jsonb(r)) from public.recipes r where r.id = '6d000000-0000-4000-8000-000000000c01'),
      (select jsonb_agg(to_jsonb(i) order by i.id) from public.recipe_ingredients i where i.recipe_id = '6d000000-0000-4000-8000-000000000c01')))
  end;
$$;
create temporary table before_delete on commit drop as
  select k as kind, pg_temp.stored(k) as rows from unnest(array['saved_meal', 'recipe']) k;
grant select on before_delete to authenticated;

delete from private.feature_flags where name = 'recently_deleted';
insert into private.feature_flags (name, enabled) values ('recently_deleted', true);

-- ── 1a. Another runner cannot delete ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"6d000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is(move_to_trash('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'not_found', 'another runner cannot trash a saved meal');
select is(move_to_trash('recipe', '6d000000-0000-4000-8000-000000000c01'), 'not_found', 'nor a recipe');
reset role;
select is((select jsonb_agg(pg_temp.stored(kind) order by kind) from before_delete), (select jsonb_agg(rows order by kind) from before_delete),
  'and every row is as it was');

-- ── 2. Delete ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"6d000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(move_to_trash('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'moved', 'a saved meal goes to the trash');
select is(move_to_trash('recipe', '6d000000-0000-4000-8000-000000000c01'), 'moved', 'a recipe does');
select is(move_to_trash('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'not_found', 'a meal already gone is not found');
reset role;
select is(
  (select count(*)::int from meal_templates where id = '6d000000-0000-4000-8000-000000000e01')
    + (select count(*)::int from meal_template_items where template_id = '6d000000-0000-4000-8000-000000000e01'),
  0, 'the saved meal and its foods are off their tables');
select is(
  (select count(*)::int from recipes where id = '6d000000-0000-4000-8000-000000000c01')
    + (select count(*)::int from recipe_ingredients where recipe_id = '6d000000-0000-4000-8000-000000000c01'),
  0, 'the recipe and its ingredients are off theirs');
set local role authenticated;
select is(
  (select jsonb_object_agg(item_kind, jsonb_build_array(name, item_date)) from list_deleted_items()),
  '{"saved_meal": ["Race breakfast", null], "recipe": ["Rice bowl", null]}'::jsonb, 'both are listed by name, with no day');
select throws_ok($$ select count(*) from deleted_items $$, '42501', null, 'the table itself is closed to the runner');

-- ── 1b. Another runner and the trash ──
set local "request.jwt.claims" = '{"sub":"6d000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is((select count(*)::int from list_deleted_items()), 0, 'another runner is not shown them');
select is(restore_deleted_item('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'not_found', 'cannot restore one');
select is(delete_for_good('recipe', '6d000000-0000-4000-8000-000000000c01'), false, 'and cannot delete one for good');
reset role;

-- ── 3. The export ──
set local role service_role;
select is(
  (select jsonb_array_length(content -> 'meal_template_items') from deleted_items
    where item_kind = 'saved_meal' and item_id = '6d000000-0000-4000-8000-000000000e01'),
  2, 'the export''s role reads the saved meal with its foods');
select is(
  (select jsonb_build_array(content #>> '{recipes,0,name}', jsonb_array_length(content -> 'recipe_ingredients')) from deleted_items
    where item_kind = 'recipe' and item_id = '6d000000-0000-4000-8000-000000000c01'),
  '["Rice bowl", 2]'::jsonb, 'and the recipe with its ingredients');
reset role;

-- ── 2. Restore ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"6d000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(restore_deleted_item('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'restored', 'the saved meal is restored');
select is(restore_deleted_item('recipe', '6d000000-0000-4000-8000-000000000c01'), 'restored', 'the recipe is restored');
reset role;
select is(pg_temp.stored('saved_meal'), (select rows from before_delete where kind = 'saved_meal'), 'the saved meal has identical rows under the same ids');
select is(pg_temp.stored('recipe'), (select rows from before_delete where kind = 'recipe'), 'and so has the recipe');
set local role authenticated;
select is(restore_deleted_item('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'already_restored', 'a restore sent twice says so');
select is((select count(*)::int from list_deleted_items()), 0, 'and the trash is empty');

-- ── 4. A meal saved since, and Delete for good ──
select is(move_to_trash('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'moved', 'the saved meal is deleted again');
reset role;
insert into meal_templates (id, user_id, name, external_id) values
  ('6d000000-0000-4000-8000-000000000e02', '6d000000-0000-4000-8000-0000000000a1', 'Race breakfast again', 'ext-meal');
set local role authenticated;
select is(restore_deleted_item('saved_meal', '6d000000-0000-4000-8000-000000000e01'), 'conflict', 'a meal saved since under the same external id is not overwritten');
select is((select array_agg(item_kind) from list_deleted_items()), array['saved_meal'], 'and the deleted one stays in the trash');
select is(delete_for_good('saved_meal', '6d000000-0000-4000-8000-000000000e01'), true, 'Delete for good removes it');
select is((select count(*)::int from list_deleted_items()), 0, 'from the list');

-- ── 5. Consent withdrawn ──
select is(move_to_trash('recipe', '6d000000-0000-4000-8000-000000000c01'), 'moved', 'the recipe is deleted again');
insert into food_log (id, user_id, item_name, meal_slot) values
  ('6d000000-0000-4000-8000-000000000f01', '6d000000-0000-4000-8000-0000000000a1', 'Soup', 'dinner');
select is(move_to_trash('food', '6d000000-0000-4000-8000-000000000f01'), 'moved', 'a food entry is in the trash beside it');
select withdraw_health_data_consent();
reset role;
select is(
  (select array_agg(item_kind) from deleted_items where user_id = '6d000000-0000-4000-8000-0000000000a1'),
  array['recipe'], 'withdrawal takes the food entry and leaves the recipe, which is a plan and not intake');
select is((select count(*)::int from meal_templates where user_id = '6d000000-0000-4000-8000-0000000000a1'), 1,
  'as it leaves a saved meal on its table');
set local role authenticated;
select is(restore_deleted_item('recipe', '6d000000-0000-4000-8000-000000000c01'), 'restored', 'the recipe comes back without consent');
reset role;
select is(pg_temp.stored('recipe'), (select rows from before_delete where kind = 'recipe'), 'whole');

-- ── 6. Expiry ──
insert into deleted_items (user_id, item_kind, item_id, name, content, deleted_at) values
  ('6d000000-0000-4000-8000-0000000000b2', 'saved_meal', '6d000000-0000-4000-8000-000000000101', 'Day 27',
   '{"meal_templates": [], "meal_template_items": []}', now() - interval '28 days' + interval '1 minute'),
  ('6d000000-0000-4000-8000-0000000000b2', 'recipe', '6d000000-0000-4000-8000-000000000102', 'Day 28',
   '{"recipes": [], "recipe_ingredients": []}', now() - interval '28 days');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"6d000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is((select array_agg(name) from list_deleted_items()), array['Day 27'], 'an expired recipe is not listed, purged or not');
select is(restore_deleted_item('recipe', '6d000000-0000-4000-8000-000000000102'), 'not_found', 'nor restored');
reset role;
select is(private.purge_deleted_items(), 1, 'the purge takes what is 28 days old');
select is((select array_agg(name) from deleted_items where user_id = '6d000000-0000-4000-8000-0000000000b2'), array['Day 27'], 'and not a minute sooner');

-- ── 7. No child table forgotten, and the CHECK ──
select is_empty($$
  with recursive kinds as (
    select k, private.deleted_item_tables(k) as named from unnest(array['saved_meal', 'recipe']) k
  ), reached as (
    select k, format('public.%I', named[1])::regclass::oid as rel from kinds
    union
    select r.k, c.conrelid from reached r join pg_constraint c on c.confrelid = r.rel and c.contype = 'f' and c.confdeltype = 'c'
  )
  (select k, rel::regclass::text from reached except select k, unnest(named) from kinds)
  union all
  (select k, unnest(named) from kinds except select k, rel::regclass::text from reached)
$$, 'every table that cascades from a saved meal or recipe is kept with it');
select is_empty($$
  select c.conrelid::regclass::text from pg_constraint c
   where c.contype = 'f' and c.confdeltype <> 'c'
     and c.confrelid in ('public.meal_templates'::regclass, 'public.meal_template_items'::regclass,
                         'public.recipes'::regclass, 'public.recipe_ingredients'::regclass)
$$, 'and nothing else points at one, so a restore has nothing to link again');
select throws_ok(
  $$insert into deleted_items (user_id, item_kind, item_id, content)
    values ('6d000000-0000-4000-8000-0000000000a1', 'meal', gen_random_uuid(), '{}')$$,
  '23514', null, 'a kind the trash does not know is refused');
select ok((select convalidated from pg_constraint where conname = 'deleted_items_item_kind_check'), 'and the CHECK is validated');

-- ── 8. Account deletion ──
delete from auth.users where id = '6d000000-0000-4000-8000-0000000000b2';
select is((select count(*)::int from deleted_items where user_id = '6d000000-0000-4000-8000-0000000000b2'), 0, 'the account takes its trash with it');

select * from finish();
rollback;
