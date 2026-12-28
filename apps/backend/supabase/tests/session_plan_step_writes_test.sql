-- Pins 20280630100000: a session plan's blocks and items are read by whoever
-- reads the plan, and written only by its author or an admin of its club.

begin;
select plan(26);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('99999999-0000-0000-0000-00000000b001', 'authenticated', 'authenticated', 'author@sw.local', '', now(), now()),
  ('99999999-0000-0000-0000-00000000b002', 'authenticated', 'authenticated', 'stranger@sw.local', '', now(), now()),
  ('99999999-0000-0000-0000-00000000b003', 'authenticated', 'authenticated', 'admin@sw.local', '', now(), now()),
  ('99999999-0000-0000-0000-00000000b004', 'authenticated', 'authenticated', 'member@sw.local', '', now(), now());

insert into clubs (id, owner_id, name, slug)
values ('cccccccc-0000-0000-0000-00000000b0c1',
        '99999999-0000-0000-0000-00000000b003', 'Step Club', 'step-club');
insert into club_members (club_id, user_id, role, status)
values ('cccccccc-0000-0000-0000-00000000b0c1', '99999999-0000-0000-0000-00000000b004', 'member', 'active');

-- f1 the author's public plan, f2 the club's, f3 the stranger's own.
insert into session_plans (id, author_id, club_id, title, is_public)
values
  ('11111111-0000-0000-0000-00000000b0f1', '99999999-0000-0000-0000-00000000b001', null, 'Public', true),
  ('11111111-0000-0000-0000-00000000b0f2', '99999999-0000-0000-0000-00000000b003', 'cccccccc-0000-0000-0000-00000000b0c1', 'Club', false),
  ('11111111-0000-0000-0000-00000000b0f3', '99999999-0000-0000-0000-00000000b002', null, 'Own', false);
insert into session_plan_blocks (id, plan_id, position, name)
values
  ('22222222-0000-0000-0000-00000000b0f1', '11111111-0000-0000-0000-00000000b0f1', 0, 'Public block'),
  ('22222222-0000-0000-0000-00000000b0f2', '11111111-0000-0000-0000-00000000b0f2', 0, 'Club block');
insert into session_plan_items (plan_id, position, movement_name, kind, duration_s)
values
  ('11111111-0000-0000-0000-00000000b0f1', 0, 'Public item', 'hold', 30),
  ('11111111-0000-0000-0000-00000000b0f2', 0, 'Club item', 'hold', 30);

-- What each statement touches, counted by the statement itself.
create function pg_temp.touched(q text) returns int language plpgsql as $$
declare n int;
begin
  execute q;
  get diagnostics n = row_count;
  return n;
end $$;

-- ── Signed out ──────────────────────────────────────────────────────────────
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is((select count(*)::int from session_plan_blocks where plan_id = '11111111-0000-0000-0000-00000000b0f1'), 1,
  'signed out: a public plan''s blocks are read');
select is((select count(*)::int from session_plan_items where plan_id = '11111111-0000-0000-0000-00000000b0f1'), 1,
  'signed out: and its items');
select throws_ok($$ delete from session_plan_blocks $$, '42501', null, 'signed out: no block is deleted');
select throws_ok($$ delete from session_plan_items $$, '42501', null, 'signed out: no item is deleted');
select throws_ok($$ update session_plan_blocks set name = 'x' $$, '42501', null, 'signed out: no block is changed');
select throws_ok($$ update session_plan_items set cue = 'x' $$, '42501', null, 'signed out: no item is changed');

-- ── Another runner ──────────────────────────────────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"99999999-0000-0000-0000-00000000b002","role":"authenticated"}';
select is((select count(*)::int from session_plan_items where plan_id = '11111111-0000-0000-0000-00000000b0f1'), 1,
  'another runner reads a public plan''s items');
select is(pg_temp.touched($$ delete from session_plan_blocks where plan_id = '11111111-0000-0000-0000-00000000b0f1' $$), 0,
  'another runner deletes no block of it');
select is(pg_temp.touched($$ delete from session_plan_items where plan_id = '11111111-0000-0000-0000-00000000b0f1' $$), 0,
  'nor an item');
select is(pg_temp.touched($$ update session_plan_blocks set plan_id = '11111111-0000-0000-0000-00000000b0f3' where plan_id = '11111111-0000-0000-0000-00000000b0f1' $$), 0,
  'nor moves its blocks into a plan of their own');
select is(pg_temp.touched($$ update session_plan_items set plan_id = '11111111-0000-0000-0000-00000000b0f3' where plan_id = '11111111-0000-0000-0000-00000000b0f1' $$), 0,
  'nor its items');
select throws_ok(
  $$ insert into session_plan_items (plan_id, position, movement_name, kind, duration_s)
     values ('11111111-0000-0000-0000-00000000b0f1', 9, 'x', 'hold', 1) $$,
  '42501', null, 'nor adds one');

-- ── A plain member of the club ──────────────────────────────────────────────
set local "request.jwt.claims" = '{"sub":"99999999-0000-0000-0000-00000000b004","role":"authenticated"}';
select is((select count(*)::int from session_plan_blocks where plan_id = '11111111-0000-0000-0000-00000000b0f2'), 1,
  'a member reads the club plan''s blocks');
select is((select count(*)::int from session_plan_items where plan_id = '11111111-0000-0000-0000-00000000b0f2'), 1,
  'and its items');
select is(pg_temp.touched($$ delete from session_plan_blocks where plan_id = '11111111-0000-0000-0000-00000000b0f2' $$), 0,
  'a member deletes no block of it');
select is(pg_temp.touched($$ delete from session_plan_items where plan_id = '11111111-0000-0000-0000-00000000b0f2' $$), 0,
  'a member deletes no item of it');

-- ── An admin of the club ────────────────────────────────────────────────────
set local "request.jwt.claims" = '{"sub":"99999999-0000-0000-0000-00000000b003","role":"authenticated"}';
select is(pg_temp.touched($$ update session_plan_blocks set name = 'Renamed' where plan_id = '11111111-0000-0000-0000-00000000b0f2' $$), 1,
  'an admin changes the club plan''s block');
select is(pg_temp.touched($$ insert into session_plan_items (plan_id, position, movement_name, kind, duration_s) values ('11111111-0000-0000-0000-00000000b0f2', 1, 'Second', 'hold', 30) $$), 1,
  'adds an item');
select is(pg_temp.touched($$ delete from session_plan_items where plan_id = '11111111-0000-0000-0000-00000000b0f2' $$), 2,
  'and deletes them');
select is(pg_temp.touched($$ delete from session_plan_blocks where plan_id = '11111111-0000-0000-0000-00000000b0f2' $$), 1,
  'block included');

-- ── The author ──────────────────────────────────────────────────────────────
set local "request.jwt.claims" = '{"sub":"99999999-0000-0000-0000-00000000b001","role":"authenticated"}';
select is(pg_temp.touched($$ insert into session_plan_blocks (plan_id, position, name) values ('11111111-0000-0000-0000-00000000b0f1', 1, 'Second') $$), 1,
  'the author adds a block');
select is(pg_temp.touched($$ update session_plan_items set cue = 'Breathe' where plan_id = '11111111-0000-0000-0000-00000000b0f1' $$), 1,
  'changes an item');
select is(pg_temp.touched($$ delete from session_plan_items where plan_id = '11111111-0000-0000-0000-00000000b0f1' $$), 1,
  'deletes it');
select is(pg_temp.touched($$ delete from session_plan_blocks where plan_id = '11111111-0000-0000-0000-00000000b0f1' $$), 2,
  'and both blocks');

reset role;
-- The shape that let a reader write: a write policy whose rule names is_public.
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename in ('session_plan_blocks', 'session_plan_items')
      and cmd <> 'SELECT' and coalesce(qual, '') || coalesce(with_check, '') ~ 'is_public|is_club_member'),
  0, 'no write rule on either table is the read rule');
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename in ('session_plan_blocks', 'session_plan_items')
      and 'public' = any(roles)),
  8, 'one policy per table and command, beside the connector''s own');

select * from finish();
rollback;
