-- Pins migrations 20280304100000 / 20280304100100 (decisions § 3108): the same
-- catalogue product can be logged any number of times, and external_id is only
-- the key of one write.
--
--   1. product_ref repeats, on one day and across days.
--   2. A client that still sends the product in external_id can repeat it too:
--      the row stores it in product_ref and keeps no key.
--   3. A saved meal holding one product twice logs in one statement.
--   4. An old backup row restores over the same upsert, beside a row that
--      already has the product; a product_ref that was sent wins.
--   5. A write key is still unique per runner, so the connector's retry
--      protection holds.
--   6. The health-consent gate, the owner-only read, the connector's column
--      grant and the public view are unchanged.
begin;
select plan(17);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@prodref.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@prodref.local', '', now(), now());

select tests.confirm_consent();

update user_profiles set health_data_consent_at = now()
 where id = '3f000000-0000-4000-8000-0000000000a1';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

-- ── 1. product_ref repeats ──
select lives_ok(
  $$ insert into food_log (user_id, item_name, started_at, product_ref) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Oats', now(), 'off:111') $$,
  'a catalogue food logs');
select lives_ok(
  $$ insert into food_log (user_id, item_name, started_at, product_ref) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Oats', now(), 'off:111') $$,
  'the same food logs again the same day');
select lives_ok(
  $$ insert into food_log (user_id, item_name, started_at, product_ref) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Oats', now() - interval '1 day', 'off:111') $$,
  'the same food logs on another day');

-- ── 2. Installed clients ──
select lives_ok(
  $$ insert into food_log (user_id, item_name, started_at, external_id) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Banana', now(), 'usda:222') $$,
  'a client sending the product in external_id logs it');
select lives_ok(
  $$ insert into food_log (user_id, item_name, started_at, external_id) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Banana', now(), 'usda:222') $$,
  'and logs it again the same day');
select lives_ok(
  $$ insert into food_log (user_id, item_name, started_at, external_id) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Banana', now() - interval '3 days', 'usda:222') $$,
  'and on another day');
select is(
  (select count(*)::int from food_log
    where item_name = 'Banana' and product_ref = 'usda:222' and external_id is null), 3,
  'each of those rows holds the product in product_ref and no key');

-- ── 3. A saved meal ──
select lives_ok(
  $$ insert into food_log (user_id, item_name, started_at, external_id) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Toast', now(), 'off:333'),
       ('3f000000-0000-4000-8000-0000000000a1', 'Toast', now(), 'off:333') $$,
  'one statement may hold the same product twice');

-- ── 4. Restore ──
select lives_ok(
  $$ insert into food_log (id, user_id, item_name, started_at, external_id) values
       ('3f000000-0000-4000-8000-00000000f001', '3f000000-0000-4000-8000-0000000000a1', 'Old oats', now() - interval '40 days', 'off:111')
     on conflict (id) do update set external_id = excluded.external_id $$,
  'an old backup row restores beside later logs of its product');
select is(
  (select product_ref from food_log where id = '3f000000-0000-4000-8000-00000000f001'), 'off:111',
  'and keeps its product');
insert into food_log (id, user_id, item_name, external_id, product_ref) values
  ('3f000000-0000-4000-8000-00000000f002', '3f000000-0000-4000-8000-0000000000a1', 'Both', 'off:old', 'off:new');
select is(
  (select product_ref || '/' || coalesce(external_id, '-') from food_log where id = '3f000000-0000-4000-8000-00000000f002'),
  'off:new/-', 'a product_ref the writer sent is kept');

-- ── 5. Write keys ──
insert into food_log (user_id, item_name, external_id) values
  ('3f000000-0000-4000-8000-0000000000a1', 'Soup', 'mcp:req-0001:1');
select is((select external_id from food_log where item_name = 'Soup'), 'mcp:req-0001:1',
  'a write key stays in external_id');
select throws_ok(
  $$ insert into food_log (user_id, item_name, external_id) values
       ('3f000000-0000-4000-8000-0000000000a1', 'Soup', 'mcp:req-0001:1') $$,
  '23505', null, 'the same write key is refused a second time');

-- ── 6. Privacy ──
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is((select count(*)::int from food_log), 0, 'another runner reads none of it');
select throws_ok(
  $$ insert into food_log (user_id, item_name, product_ref) values
       ('3f000000-0000-4000-8000-0000000000b2', 'Oats', 'off:111') $$,
  '42501', 'food_log: logging food needs health-data consent',
  'a runner without health-data consent still cannot log');
reset role;
select ok(not has_column_privilege('mcp_connector', 'public.food_log', 'product_ref', 'select'),
  'the connector role cannot read product_ref');
select hasnt_column('public', 'public_food_log', 'product_ref', 'the public view does not project product_ref');

select * from finish();
rollback;
