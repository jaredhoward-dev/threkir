-- Pins migration 20280218120000_session_plan_rounds_rest (issue #1654).
--
--   1. session_plan_blocks.rounds defaults to 1 and is bounded 1-10; the two
--      rest columns are optional and bounded.
--   2. session_plan_items.kind accepts `rest`; a rest needs a positive
--      duration and is never per-side.
--   3. clone_session_template copies rounds and both rest columns.

begin;
select plan(11);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('99999999-0000-0000-0000-0000000d5001', 'authenticated', 'authenticated', 'author@spr.local', '', now(), now());

insert into session_plans (id, author_id, title)
values ('11111111-0000-0000-0000-0000000d5001',
        '99999999-0000-0000-0000-0000000d5001', 'Circuit');

insert into session_plan_blocks (id, plan_id, position, name)
values ('bbbbbbbb-0000-0000-0000-0000000d5001',
        '11111111-0000-0000-0000-0000000d5001', 0, 'Warm-up');

select is(
  (select rounds from session_plan_blocks where id = 'bbbbbbbb-0000-0000-0000-0000000d5001'),
  1, 'a block without rounds defaults to one round');

select lives_ok(
  $$ insert into session_plan_blocks (plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s)
     values ('11111111-0000-0000-0000-0000000d5001', 1, 'Circuit', 2, 15, 60) $$,
  'a two-round block with rests is accepted');

select throws_ok(
  $$ insert into session_plan_blocks (plan_id, position, rounds)
     values ('11111111-0000-0000-0000-0000000d5001', 2, 11) $$,
  '23514', null, 'eleven rounds is rejected');

select throws_ok(
  $$ insert into session_plan_blocks (plan_id, position, rounds)
     values ('11111111-0000-0000-0000-0000000d5001', 2, 0) $$,
  '23514', null, 'zero rounds is rejected');

select throws_ok(
  $$ insert into session_plan_blocks (plan_id, position, rest_between_s)
     values ('11111111-0000-0000-0000-0000000d5001', 2, 601) $$,
  '23514', null, 'a rest between items over ten minutes is rejected');

select throws_ok(
  $$ insert into session_plan_blocks (plan_id, position, rest_between_rounds_s)
     values ('11111111-0000-0000-0000-0000000d5001', 2, -1) $$,
  '23514', null, 'a negative rest between rounds is rejected');

select lives_ok(
  $$ insert into session_plan_items (plan_id, block_id, position, movement_name, kind, duration_s)
     values ('11111111-0000-0000-0000-0000000d5001', 'bbbbbbbb-0000-0000-0000-0000000d5001',
             0, 'Breathe', 'rest', 30) $$,
  'a timed rest item is accepted');

select throws_ok(
  $$ insert into session_plan_items (plan_id, position, movement_name, kind)
     values ('11111111-0000-0000-0000-0000000d5001', 1, 'Rest', 'rest') $$,
  '23514', null, 'a rest with no duration is rejected');

select throws_ok(
  $$ insert into session_plan_items (plan_id, position, movement_name, kind, duration_s, per_side)
     values ('11111111-0000-0000-0000-0000000d5001', 1, 'Rest', 'rest', 30, true) $$,
  '23514', null, 'a per-side rest is rejected');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"99999999-0000-0000-0000-0000000d5001","role":"authenticated"}';

select lives_ok(
  $$ select clone_session_template('11111111-0000-0000-0000-0000000d5001') $$,
  'the author clones the circuit');

select results_eq(
  $$ select b.rounds, b.rest_between_s, b.rest_between_rounds_s
       from session_plan_blocks b
       join session_plans p on p.id = b.plan_id
      where p.id <> '11111111-0000-0000-0000-0000000d5001'
        and p.author_id = '99999999-0000-0000-0000-0000000d5001'
        and b.name = 'Circuit' $$,
  $$ values (2, 15, 60) $$,
  'the clone keeps the block''s rounds and rests');

select finish();
rollback;
