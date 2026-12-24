-- Pins migration 20280506100000 (issue #1690, decisions § 3231): repeats,
-- rest_s and side_order on session_plan_items.
--
--   1. The defaults are what a saved plan already does; the values are bounded
--      and a rest item carries none of them.
--   2. The editor's save, the club-template copy, the trash and the connector's
--      write keep all three, and a writer that does not name them leaves them.
--   3. private.session_item_seconds adds up what expandSessionSteps does. The
--      same rows are in session_steps.test.ts and session_steps_test.dart
--      ("a movement's time").
begin;
select plan(41);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('7a000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@spir.local', '', now(), now());
insert into session_plans (id, author_id, title, updated_at)
values ('7a000000-0000-4000-8000-000000000001', '7a000000-0000-4000-8000-0000000000a1', 'Core', '2026-12-01T10:00:00Z');
insert into session_plan_blocks (id, plan_id, position, name)
values ('7a000000-0000-4000-8000-0000000000b1', '7a000000-0000-4000-8000-000000000001', 0, 'Main');

-- ─────────────────────────── 1. Columns ───────────────────────────

insert into session_plan_items (id, plan_id, block_id, position, movement_name, kind, duration_s)
values ('7a000000-0000-4000-8000-0000000000c1', '7a000000-0000-4000-8000-000000000001',
        '7a000000-0000-4000-8000-0000000000b1', 0, 'Curl-up', 'hold', 10);
select results_eq(
  $$ select repeats, rest_s, side_order from session_plan_items where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  $$ values (1, null::integer, 'alternate'::text) $$, 'an item that names none is done once, sides alternating');

select throws_ok($$ update session_plan_items set repeats = 0 where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  '23514', null, 'zero repeats is rejected');
select throws_ok($$ update session_plan_items set repeats = 21 where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  '23514', null, 'twenty-one repeats is rejected');
select throws_ok($$ update session_plan_items set rest_s = 0 where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  '23514', null, 'a rest of no seconds is rejected');
select throws_ok($$ update session_plan_items set rest_s = 601 where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  '23514', null, 'a rest over ten minutes is rejected');
select throws_ok($$ update session_plan_items set side_order = 'random' where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  '23514', null, 'an unknown side order is rejected');
select throws_ok($$ insert into session_plan_items (plan_id, position, movement_name, kind, duration_s, repeats)
  values ('7a000000-0000-4000-8000-000000000001', 5, 'Rest', 'rest', 30, 2) $$,
  '23514', null, 'a rest item that repeats is rejected');
select throws_ok($$ insert into session_plan_items (plan_id, position, movement_name, kind, duration_s, rest_s)
  values ('7a000000-0000-4000-8000-000000000001', 5, 'Rest', 'rest', 30, 10) $$,
  '23514', null, 'a rest item with its own rest is rejected');
select is((select count(*)::int from pg_constraint
            where conrelid = 'public.session_plan_items'::regclass and contype = 'c' and not convalidated),
  0, 'every check on the table is validated');

-- ─────────────────────────── 3. Time ───────────────────────────

select is(private.session_item_seconds('hold', 30, true, 1, null, 'alternate'), 60, 'leg swings: 30 s each side, once');
select is(private.session_item_seconds('hold', 10, false, 3, 10, 'alternate'), 50, 'curl-up: 3 holds and 2 rests');
select is(private.session_item_seconds('hold', 10, true, 3, null, 'alternate'), 75, 'bird dog: 6 holds and 5 switches');
select is(private.session_item_seconds('hold', 10, true, 3, 10, 'alternate'), 89, 'alternate with rest: 6 holds, 2 rests, 3 switches');
select is(private.session_item_seconds('hold', 10, true, 3, 10, 'halfway'), 103, 'halfway with rest: 6 holds, 4 rests, 1 switch');
select is(private.session_item_seconds('hold', 10, true, 3, null, 'halfway'), 63, 'halfway: 6 holds and 1 switch');
select is(private.session_item_seconds('reps', null, true, 3, 20, 'alternate'), 40, 'counted reps add only their rests');
select is(private.session_item_seconds('hold', 10, false, 1, 10, 'halfway'), 10, 'a rest with nothing to sit between adds nothing');

-- ─────────────────────────── 2. Writers ───────────────────────────

update session_plan_items set repeats = 3, rest_s = 10, side_order = 'halfway', per_side = true
 where id = '7a000000-0000-4000-8000-0000000000c1';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"7a000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

create temporary table saved_as on commit drop as
  select clone_session_template('7a000000-0000-4000-8000-000000000001') as clone_id;
select results_eq(
  $$ select repeats, rest_s, side_order from session_plan_items where plan_id = (select clone_id from saved_as) $$,
  $$ values (3, 10, 'halfway'::text) $$, 'a copy of a template keeps all three');

-- A web tab opened before the columns existed names none of them.
select results_eq(
  $$ select status from save_session_plan('7a000000-0000-4000-8000-000000000001', '2026-12-01T10:00:00Z', $j${
    "title": "Core", "is_public": false, "wait_between_steps": true,
    "blocks": [{"id": "7a000000-0000-4000-8000-0000000000b1", "name": "Main", "rounds": 1}],
    "items": [{"id": "7a000000-0000-4000-8000-0000000000c1", "movement_name": "Curl-up", "kind": "hold", "duration_s": 12, "per_side": true, "block_index": 0}]
  }$j$) $$, $$ values ('saved'::text) $$, 'a save that names none of the three is accepted');
select results_eq(
  $$ select duration_s, repeats, rest_s, side_order from session_plan_items where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  $$ values (12, 3, 10, 'halfway'::text) $$, 'and leaves them as they were');

select results_eq(
  $$ select status from save_session_plan('7a000000-0000-4000-8000-000000000001', now(), $j${
    "title": "Core", "is_public": false, "wait_between_steps": true,
    "blocks": [{"id": "7a000000-0000-4000-8000-0000000000b1", "name": "Main", "rounds": 1}],
    "items": [{"id": "7a000000-0000-4000-8000-0000000000c1", "movement_name": "Curl-up", "kind": "hold", "duration_s": 12, "per_side": false, "repeats": 4, "rest_s": null, "side_order": "alternate", "block_index": 0},
              {"movement_name": "Bird dog", "kind": "hold", "duration_s": 10, "per_side": true, "repeats": 5, "rest_s": 15, "side_order": "halfway", "block_index": 0}]
  }$j$) $$, $$ values ('saved'::text) $$, 'a save that names them is accepted');
select results_eq(
  $$ select movement_name, repeats, rest_s, side_order from session_plan_items
      where plan_id = '7a000000-0000-4000-8000-000000000001' order by position $$,
  $$ values ('Curl-up'::text, 4, null::integer, 'alternate'::text), ('Bird dog', 5, 15, 'halfway') $$,
  'and writes them on a kept item and a new one');

select results_eq(
  $$ select status from save_session_plan('7a000000-0000-4000-8000-000000000001', now(), $j${
    "title": "Core", "is_public": false, "wait_between_steps": true,
    "blocks": [{"id": "7a000000-0000-4000-8000-0000000000b1", "name": "Main", "rounds": 1}],
    "items": [{"id": "7a000000-0000-4000-8000-0000000000c1", "movement_name": "", "kind": "rest", "duration_s": 12, "per_side": false, "block_index": 0},
              {"movement_name": "Bird dog", "kind": "hold", "duration_s": 10, "per_side": true, "repeats": 5, "rest_s": 15, "side_order": "halfway", "block_index": 0}]
  }$j$) $$, $$ values ('saved'::text) $$, 'an old tab may turn a repeating item into a rest');
select results_eq(
  $$ select repeats, rest_s from session_plan_items where id = '7a000000-0000-4000-8000-0000000000c1' $$,
  $$ values (1, null::integer) $$, 'and the rest carries no repeats');

select lives_ok($$ select move_to_trash('session_plan', '7a000000-0000-4000-8000-000000000001') $$, 'the plan goes to the trash');
select is((select restore_deleted_item('session_plan', '7a000000-0000-4000-8000-000000000001')), 'restored', 'and comes back');
select results_eq(
  $$ select repeats, rest_s, side_order from session_plan_items
      where plan_id = '7a000000-0000-4000-8000-000000000001' and movement_name = 'Bird dog' $$,
  $$ values (5, 15, 'halfway'::text) $$, 'with all three');

select lives_ok($$ select move_to_trash('session_plan', '7a000000-0000-4000-8000-000000000001') $$, 'a plan goes to the trash again');
reset role;
update public.deleted_items d
   set content = jsonb_set(d.content, '{session_plan_items}',
         (select jsonb_agg(e - array['repeats', 'rest_s', 'side_order']) from jsonb_array_elements(d.content -> 'session_plan_items') e))
 where d.item_id = '7a000000-0000-4000-8000-000000000001';
set local role authenticated;
select is((select restore_deleted_item('session_plan', '7a000000-0000-4000-8000-000000000001')), 'restored', 'one trashed before the columns existed comes back');
reset role;
select results_eq(
  $$ select repeats, rest_s, side_order from session_plan_items
      where plan_id = '7a000000-0000-4000-8000-000000000001' and movement_name = 'Bird dog' $$,
  $$ values (1, null::integer, 'alternate'::text) $$, 'with the defaults');

-- The connector's write, below its gates: an item named by its id keeps what
-- the payload leaves out, and the plan's estimate counts every repeat.
update session_plan_items set repeats = 6, rest_s = 30, side_order = 'halfway'
 where plan_id = '7a000000-0000-4000-8000-000000000001' and movement_name = 'Bird dog';
create temporary table sent on commit drop as
  select jsonb_build_object('blocks', jsonb_build_array(jsonb_build_object('items', jsonb_build_array(
    jsonb_build_object('item_id', i.id, 'cue', 'Slow'),
    jsonb_build_object('movement_name', 'Curl-up', 'kind', 'hold', 'duration_s', 10, 'repeats', 3, 'rest_s', 10))))) as v
    from session_plan_items i
   where i.plan_id = '7a000000-0000-4000-8000-000000000001' and i.movement_name = 'Bird dog';
select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001', (select v from sent), false);
select results_eq(
  $$ select movement_name, repeats, rest_s, side_order from session_plan_items
      where plan_id = '7a000000-0000-4000-8000-000000000001' order by position $$,
  $$ values ('Bird dog'::text, 6, 30, 'halfway'::text), ('Curl-up', 3, 10, 'alternate') $$,
  'a connected app''s change keeps the repeats it did not name');
-- 12 holds of 10 s, 10 rests of 30 s, one switch, then 50 s of curl-ups: 473 s.
select is((select est_duration_min from session_plans where id = '7a000000-0000-4000-8000-000000000001'), 8,
  'the estimate counts repeats, rests and the switch');
select throws_ok(
  $$ select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001',
       '{"blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5,"side_order":"left"}]}]}', false) $$,
  'MCPV1', 'block 1, item 1: side_order must be alternate or halfway', 'the connector refuses an unknown side order by name');
select throws_ok(
  $$ select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001',
       '{"blocks":[{"items":[{"movement_name":"A","kind":"rest","duration_s":5,"repeats":2}]}]}', false) $$,
  'MCPV1', 'block 1, item 1: a rest takes duration_s only, not repeats or rest_s', 'and a rest that repeats');

-- The connector's tools send all three (decisions § 3247): the movements of
-- issue #1690 are stored as written, a kept item's null clears the rest and
-- puts the side order back to its default, and a value outside the columns'
-- limits is refused naming the item.
select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001', $j${"blocks":[{"items":[
  {"movement_name":"Leg swings, front to back","kind":"flow","duration_s":30,"per_side":true},
  {"movement_name":"Leg swings, side to side","kind":"flow","duration_s":30,"per_side":true},
  {"movement_name":"Curl-up","kind":"hold","duration_s":10,"repeats":3,"rest_s":10},
  {"movement_name":"Bird dog","kind":"hold","duration_s":10,"per_side":true,"repeats":3,"side_order":"alternate"},
  {"movement_name":"Side plank","kind":"hold","duration_s":10,"per_side":true,"repeats":20,"rest_s":600,"side_order":"halfway"}
]}]}$j$, false);
select results_eq(
  $$ select movement_name, per_side, repeats, rest_s, side_order from session_plan_items
      where plan_id = '7a000000-0000-4000-8000-000000000001' order by position $$,
  $$ values ('Leg swings, front to back'::text, true, 1, null::integer, 'alternate'::text),
            ('Leg swings, side to side', true, 1, null, 'alternate'),
            ('Curl-up', false, 3, 10, 'alternate'),
            ('Bird dog', true, 3, null, 'alternate'),
            ('Side plank', true, 20, 600, 'halfway') $$,
  'a connected app writes repeats, rest and side order as sent, up to the limits');

create temporary table cleared on commit drop as
  select jsonb_build_object('blocks', jsonb_build_array(jsonb_build_object('items', jsonb_build_array(
    jsonb_build_object('item_id', i.id, 'repeats', 4, 'rest_s', null, 'side_order', null))))) as v
    from session_plan_items i
   where i.plan_id = '7a000000-0000-4000-8000-000000000001' and i.movement_name = 'Side plank';
select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001', (select v from cleared), false);
select results_eq(
  $$ select movement_name, duration_s, per_side, repeats, rest_s, side_order from session_plan_items
      where plan_id = '7a000000-0000-4000-8000-000000000001' $$,
  $$ values ('Side plank'::text, 10, true, 4, null::integer, 'alternate'::text) $$,
  'a null on a kept item clears the rest and resets the side order, and what was not named stays');

select throws_ok(
  $$ select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001',
       '{"blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5,"repeats":21}]}]}', false) $$,
  'MCPV1', 'block 1, item 1: repeats must be a whole number from 1 to 20', 'twenty-one repeats is refused by name');
select throws_ok(
  $$ select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001',
       '{"blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5,"repeats":0}]}]}', false) $$,
  'MCPV1', 'block 1, item 1: repeats must be a whole number from 1 to 20', 'and zero repeats');
select throws_ok(
  $$ select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001',
       '{"blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5,"repeats":2,"rest_s":0}]}]}', false) $$,
  'MCPV1', 'block 1, item 1: rest_s must be a whole number from 1 to 600', 'a rest of zero seconds is refused: none is null');
select throws_ok(
  $$ select private.mcp_write_session_plan('7a000000-0000-4000-8000-000000000001',
       '{"blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5,"repeats":2,"rest_s":601}]}]}', false) $$,
  'MCPV1', 'block 1, item 1: rest_s must be a whole number from 1 to 600', 'and one past ten minutes');
select ok(
  has_column_privilege('mcp_connector', 'public.session_plan_items', 'repeats', 'select')
    and has_column_privilege('mcp_connector', 'public.session_plan_items', 'rest_s', 'select')
    and has_column_privilege('mcp_connector', 'public.session_plan_items', 'side_order', 'select'),
  'the connector role can read the three columns get_session_plan selects');

select * from finish();
rollback;
