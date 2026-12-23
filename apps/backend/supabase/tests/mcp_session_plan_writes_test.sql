-- Pins migrations 20280220110000 and 20280306110000 (decisions § 3042, § 3110): the Claude connector's
-- three session plan writes.
--
--   1. With a live grant session and the `mcp_plan_write` flag on, the
--      connector role creates, updates and deletes its user's own plan, and
--      the blocks, items and est_duration_min come out as the web editor
--      writes them.
--   2. Another user's plan and a club plan are refused as not found; the
--      caller's own public plan and a plan a club class follows are refused
--      with their own message, and left as they were.
--   3. Each payload rule is refused with a message naming the item.
--   4. An update carrying a stale updated_at is refused, and changes nothing.
--   5. Deleting a plan a follow-along workout names keeps the workout.
--   6. The flag off, or the session gone, refuses every write.
--   7. Neither `authenticated` nor `anon` can call the three functions.
--   8. An update keeps the ids of the blocks and items it names (the
--      runner's resume key), deletes the rest, and refuses a foreign id.
--   9. est_duration_min follows expandSessionSteps's edge cases.
--  10. Creates stop at 50 a day and at 200 personal plans, spending nothing
--      when refused.
begin;
select plan(61);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3d000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpw.local', '', now(), now()),
  ('3d000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpw.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_plan_write', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3d000000-0000-4000-8000-00000000005a', '3d000000-0000-4000-8000-0000000000a1', now(), now());

insert into clubs (id, owner_id, name, slug, is_public) values
  ('3d000000-0000-4000-8000-0000000000c1', '3d000000-0000-4000-8000-0000000000a1', 'MCP write club', 'mcp-write-club', false);

insert into session_plans (id, author_id, club_id, title, is_public) values
  ('3d000000-0000-4000-8000-000000000b06', '3d000000-0000-4000-8000-0000000000b2', null, 'B flow', true),
  ('3d000000-0000-4000-8000-000000000c06', '3d000000-0000-4000-8000-0000000000a1',
   '3d000000-0000-4000-8000-0000000000c1', 'Club flow', false),
  ('3d000000-0000-4000-8000-000000000d06', '3d000000-0000-4000-8000-0000000000a1', null, 'Shared flow', true),
  ('3d000000-0000-4000-8000-000000000e06', '3d000000-0000-4000-8000-0000000000a1', null, 'Class flow', false);

insert into session_plan_blocks (id, plan_id, position) values
  ('3d000000-0000-4000-8000-000000000bb6', '3d000000-0000-4000-8000-000000000b06', 0);

-- A club class follows A's personal plan (inserted as the migration owner,
-- which the organiser trigger lets through).
insert into events (id, club_id, author_id, title, category, starts_at, session_plan_id)
values ('3d000000-0000-4000-8000-0000000000e1', '3d000000-0000-4000-8000-0000000000c1',
        '3d000000-0000-4000-8000-0000000000a1', 'Class', 'class', now() + interval '7 days',
        '3d000000-0000-4000-8000-000000000e06');

create temporary table mcpw (k text primary key, id uuid, updated_at timestamptz) on commit drop;
grant all on mcpw to mcp_connector;
-- Item ids by movement name, read as the owner for the id-keeping cases.
create temporary table mcpw_ids (k text primary key, id uuid) on commit drop;
grant all on mcpw_ids to mcp_connector;

-- pgTAP lives in `extensions`, which the role is (rightly) not granted;
-- this grant lasts only for the test's own transaction.
grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Own plan: create, update, delete ──
insert into mcpw (k, id, updated_at)
select 'a', id, updated_at from mcp_create_session_plan($j${"request_id": "pgtap-w-0001",
  "title": "  Morning A  ",
  "discipline": "pilates",
  "wait_between_steps": false,
  "blocks": [
    {"name": "Warm-up", "items": [
      {"movement_name": "Cat-cow", "kind": "flow", "duration_s": 60}
    ]},
    {"name": "Circuit", "rounds": 2, "rest_between_s": 15, "rest_between_rounds_s": 60, "items": [
      {"movement_name": "Side plank", "kind": "hold", "duration_s": 20, "per_side": true, "cue": "Hips high"},
      {"movement_name": "Dead bug", "kind": "reps", "reps": 10}
    ]}
  ]
}$j$::jsonb);

reset role;
select is((select title from session_plans where id = (select id from mcpw where k = 'a')), 'Morning A',
  'create stores the trimmed title');
select is((select author_id from session_plans where id = (select id from mcpw where k = 'a')),
  '3d000000-0000-4000-8000-0000000000a1'::uuid, 'create sets author_id to the token user');
select ok((select club_id is null and not is_public and not wait_between_steps
             from session_plans where id = (select id from mcpw where k = 'a')),
  'create makes a private personal plan and keeps wait_between_steps');
select is((select count(*)::int from session_plan_blocks where plan_id = (select id from mcpw where k = 'a')), 2,
  'create writes both blocks');
select is((select string_agg(movement_name, ',' order by position) from session_plan_items
            where plan_id = (select id from mcpw where k = 'a')),
  'Cat-cow,Side plank,Dead bug', 'create writes the items in order');
select is((select rounds from session_plan_blocks where plan_id = (select id from mcpw where k = 'a') and position = 1), 2,
  'create stores the block rounds');
-- 60 + 2 x (20 x 2 + 15 rest) + 60 between rounds = 230 s, 4 min.
select is((select est_duration_min from session_plans where id = (select id from mcpw where k = 'a')), 4,
  'create computes est_duration_min as expandSessionSteps does');

set local role mcp_connector;
select lives_ok(
  $$ select mcp_update_session_plan(
       (select id from mcpw where k = 'a'), (select updated_at from mcpw where k = 'a'),
       '{"title":"Morning A only","blocks":[{"items":[{"movement_name":"Side plank","kind":"hold","duration_s":20,"per_side":true}]}]}'::jsonb) $$,
  'update with the current updated_at succeeds');
reset role;
select is((select title from session_plans where id = (select id from mcpw where k = 'a')), 'Morning A only',
  'update replaces the title');
select is((select count(*)::int from session_plan_items where plan_id = (select id from mcpw where k = 'a')), 1,
  'update replaces every item');
select is((select count(*)::int from session_plan_blocks where plan_id = (select id from mcpw where k = 'a')), 1,
  'update replaces every block');
select ok((select not wait_between_steps and discipline = 'pilates'
             from session_plans where id = (select id from mcpw where k = 'a')),
  'update without wait_between_steps or discipline keeps the stored ones');

-- ── 4. Stale updated_at ──
set local role mcp_connector;
select throws_ok(
  $$ select mcp_update_session_plan(
       (select id from mcpw where k = 'a'), (select updated_at - interval '1 second' from mcpw where k = 'a'),
       '{"title":"Lost write","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPC1', null, 'update with a stale updated_at is refused');
select throws_ok(
  $$ select mcp_update_session_plan(
       (select id from mcpw where k = 'a'), null,
       '{"title":"Lost write","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPC1', null, 'update with no updated_at is refused');
reset role;
select is((select title from session_plans where id = (select id from mcpw where k = 'a')), 'Morning A only',
  'a refused update leaves the plan as it was');

-- ── 2. Not the caller's personal plan ──
set local role mcp_connector;
select throws_ok(
  $$ select mcp_update_session_plan('3d000000-0000-4000-8000-000000000b06', now(),
       '{"title":"Mine now","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPN1', null, 'update of another user''s plan is refused');
select throws_ok(
  $$ select mcp_delete_session_plan('3d000000-0000-4000-8000-000000000b06') $$,
  'MCPN1', null, 'delete of another user''s plan is refused');
select throws_ok(
  $$ select mcp_update_session_plan('3d000000-0000-4000-8000-000000000c06', now(),
       '{"title":"Club","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPN1', null, 'update of a club plan, even the caller''s, is refused');
select throws_ok(
  $$ select mcp_delete_session_plan('3d000000-0000-4000-8000-000000000c06') $$,
  'MCPN1', null, 'delete of a club plan, even the caller''s, is refused');
select throws_ok(
  $$ select mcp_update_session_plan('3d000000-0000-4000-8000-000000000d06', now(),
       '{"title":"Leaked","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPP1', 'This plan is shared publicly; make it private in Threkir before a connected app can change it.',
  'update of the caller''s own public plan is refused');
select throws_ok(
  $$ select mcp_delete_session_plan('3d000000-0000-4000-8000-000000000d06') $$,
  'MCPP1', 'This plan is shared publicly; make it private in Threkir before a connected app can change it.',
  'delete of the caller''s own public plan is refused');
select throws_ok(
  $$ select mcp_update_session_plan('3d000000-0000-4000-8000-000000000e06', now(),
       '{"title":"Swapped","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPP1', 'A club class follows this plan, so changing or deleting it would change what the class follows; change it in Threkir, or detach it from the class first.',
  'update of a plan a club class follows is refused');
select throws_ok(
  $$ select mcp_delete_session_plan('3d000000-0000-4000-8000-000000000e06') $$,
  'MCPP1', 'A club class follows this plan, so changing or deleting it would change what the class follows; change it in Threkir, or detach it from the class first.',
  'delete of a plan a club class follows is refused');
reset role;
select is((select count(*)::int from session_plans
            where id in ('3d000000-0000-4000-8000-000000000b06', '3d000000-0000-4000-8000-000000000c06',
                         '3d000000-0000-4000-8000-000000000d06', '3d000000-0000-4000-8000-000000000e06')), 4,
  'the refused plans are still there');
select ok((select title = 'Shared flow' and is_public from session_plans where id = '3d000000-0000-4000-8000-000000000d06')
          and (select title = 'Class flow' from session_plans where id = '3d000000-0000-4000-8000-000000000e06')
          and (select session_plan_id = '3d000000-0000-4000-8000-000000000e06'::uuid
                 from events where id = '3d000000-0000-4000-8000-0000000000e1'),
  'the public plan and the class''s plan are unchanged, and the class still follows its plan');

-- ── 8. Update keeps the ids it names ──
set local role mcp_connector;
insert into mcpw (k, id, updated_at)
select 'k', id, updated_at from mcp_create_session_plan($j${"request_id": "pgtap-w-0002",
  "title": "Keep ids",
  "blocks": [
    {"name": "X", "items": [
      {"movement_name": "A", "kind": "hold", "duration_s": 30},
      {"movement_name": "B", "kind": "hold", "duration_s": 30}
    ]},
    {"name": "Y", "items": [
      {"movement_name": "C", "kind": "reps", "reps": 5}
    ]}
  ]
}$j$::jsonb);
reset role;
insert into mcpw_ids (k, id)
select i.movement_name, i.id from session_plan_items i where i.plan_id = (select id from mcpw where k = 'k')
union all
select 'block ' || b.name, b.id from session_plan_blocks b where b.plan_id = (select id from mcpw where k = 'k');

set local role mcp_connector;
select lives_ok(
  $$ select mcp_update_session_plan(
       (select id from mcpw where k = 'k'), (select updated_at from mcpw where k = 'k'),
       jsonb_build_object('title', 'Keep ids', 'blocks', jsonb_build_array(
         jsonb_build_object('block_id', (select id from mcpw_ids where k = 'block X'), 'name', 'X2', 'items', jsonb_build_array(
           jsonb_build_object('item_id', (select id from mcpw_ids where k = 'B'), 'movement_name', 'B2', 'kind', 'hold', 'duration_s', 40),
           jsonb_build_object('movement_name', 'D', 'kind', 'flow', 'duration_s', 20))),
         jsonb_build_object('block_id', (select id from mcpw_ids where k = 'block Y'), 'items', jsonb_build_array(
           jsonb_build_object('item_id', (select id from mcpw_ids where k = 'A'), 'movement_name', 'A', 'kind', 'hold', 'duration_s', 30)))))) $$,
  'update naming block and item ids succeeds');
reset role;
select ok((select block_id = (select id from mcpw_ids where k = 'block X') and movement_name = 'B2' and duration_s = 40
             from session_plan_items where id = (select id from mcpw_ids where k = 'B')),
  'a named item keeps its id and takes the new fields');
select is((select block_id from session_plan_items where id = (select id from mcpw_ids where k = 'A')),
  (select id from mcpw_ids where k = 'block Y'), 'a named item may move to another block of the plan, keeping its id');
select ok(not exists (select 1 from session_plan_items where id = (select id from mcpw_ids where k = 'C')),
  'an item the payload leaves out is deleted');
select is((select string_agg(movement_name, ',' order by position) from session_plan_items
            where plan_id = (select id from mcpw where k = 'k')),
  'B2,D,A', 'the items are in the payload''s order, the unnamed one inserted');
select is((select array_agg(id order by position) from session_plan_blocks where plan_id = (select id from mcpw where k = 'k')),
  array[(select id from mcpw_ids where k = 'block X'), (select id from mcpw_ids where k = 'block Y')],
  'both named blocks keep their ids');
select is((select name from session_plan_blocks where id = (select id from mcpw_ids where k = 'block X')), 'X2',
  'a named block takes the new fields');

set local role mcp_connector;
select throws_ok(
  $$ select mcp_update_session_plan((select id from mcpw where k = 'k'), (select updated_at from mcpw where k = 'k'),
       '{"title":"T","blocks":[{"items":[{"item_id":"3d000000-0000-4000-8000-0000000000ff","movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 1: item_id 3d000000-0000-4000-8000-0000000000ff is not an item of this plan',
  'an item id that is not this plan''s is refused');
select throws_ok(
  $$ select mcp_update_session_plan((select id from mcpw where k = 'k'), (select updated_at from mcpw where k = 'k'),
       '{"title":"T","blocks":[{"block_id":"3d000000-0000-4000-8000-000000000bb6","items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1: block_id 3d000000-0000-4000-8000-000000000bb6 is not a block of this plan',
  'another user''s block id is refused');
select throws_ok(
  $$ select mcp_update_session_plan((select id from mcpw where k = 'k'), (select updated_at from mcpw where k = 'k'),
       jsonb_build_object('title', 'T', 'blocks', jsonb_build_array(jsonb_build_object('items', jsonb_build_array(
         jsonb_build_object('item_id', (select id from mcpw_ids where k = 'A'), 'movement_name', 'A', 'kind', 'hold', 'duration_s', 5),
         jsonb_build_object('item_id', (select id from mcpw_ids where k = 'A'), 'movement_name', 'A', 'kind', 'hold', 'duration_s', 5)))))) $$,
  'MCPV1', null, 'the same item id twice is refused');
select throws_ok(
  $$ select mcp_update_session_plan((select id from mcpw where k = 'k'), (select updated_at from mcpw where k = 'k'),
       '{"title":"T","blocks":[{"block_id":"b1","items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1: block_id must be an id from get_session_plan', 'a malformed block id is refused');
reset role;
select is((select count(*)::int from session_plan_items where plan_id = (select id from mcpw where k = 'k')), 3,
  'a refused id update leaves the items as they were');

-- ── 9. est_duration_min edge cases ──
set local role mcp_connector;
-- per_side x rounds: 3 x (30 x 2) = 180 s.
insert into mcpw (k, id, updated_at) select 'e1', id, updated_at from mcp_create_session_plan(
  '{"request_id":"pgtap-w-0101","title":"E1","blocks":[{"rounds":3,"items":[{"movement_name":"A","kind":"hold","duration_s":30,"per_side":true}]}]}'::jsonb);
-- No rest_between_rounds_s falls back to rest_between_s: 2 x (60 + 60 + 60) + 60 = 420 s
-- (360 s, 6 min, without the fallback).
insert into mcpw (k, id, updated_at) select 'e2', id, updated_at from mcp_create_session_plan(
  '{"request_id":"pgtap-w-0102","title":"E2","blocks":[{"rounds":2,"rest_between_s":60,"items":[{"movement_name":"A","kind":"hold","duration_s":60},{"movement_name":"B","kind":"hold","duration_s":60}]}]}'::jsonb);
-- A rest beside a move takes no inserted rest: 60 + 60 + 60 = 180 s (380 s with them).
insert into mcpw (k, id, updated_at) select 'e3', id, updated_at from mcp_create_session_plan(
  '{"request_id":"pgtap-w-0103","title":"E3","blocks":[{"rest_between_s":100,"items":[{"movement_name":"A","kind":"hold","duration_s":60},{"movement_name":"R","kind":"rest","duration_s":60},{"movement_name":"B","kind":"hold","duration_s":60}]}]}'::jsonb);
-- An untimed hold adds nothing: 0 + 120 = 120 s.
insert into mcpw (k, id, updated_at) select 'e4', id, updated_at from mcp_create_session_plan(
  '{"request_id":"pgtap-w-0104","title":"E4","blocks":[{"items":[{"movement_name":"A","kind":"hold"},{"movement_name":"B","kind":"flow","duration_s":120}]}]}'::jsonb);
-- 90 s rounds half up to 2 min, as Math.round does.
insert into mcpw (k, id, updated_at) select 'e5', id, updated_at from mcp_create_session_plan(
  '{"request_id":"pgtap-w-0105","title":"E5","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":90}]}]}'::jsonb);
-- 20 s rounds to 0, stored as null.
insert into mcpw (k, id, updated_at) select 'e6', id, updated_at from mcp_create_session_plan(
  '{"request_id":"pgtap-w-0106","title":"E6","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":20}]}]}'::jsonb);
reset role;
select is((select est_duration_min from session_plans where id = (select id from mcpw where k = 'e1')), 3,
  'est: a per-side item counts twice in every round');
select is((select est_duration_min from session_plans where id = (select id from mcpw where k = 'e2')), 7,
  'est: with no rest_between_rounds_s the rest between rounds is rest_between_s');
select is((select est_duration_min from session_plans where id = (select id from mcpw where k = 'e3')), 3,
  'est: no rest is inserted beside a rest item');
select is((select est_duration_min from session_plans where id = (select id from mcpw where k = 'e4')), 2,
  'est: an untimed hold adds nothing');
select is((select est_duration_min from session_plans where id = (select id from mcpw where k = 'e5')), 2,
  'est: 90 s rounds to 2 minutes');
select is((select est_duration_min from session_plans where id = (select id from mcpw where k = 'e6')), null::integer,
  'est: a total that rounds to 0 is null');

-- ── 10. Create limits ──
-- Eight creates so far (a, k, e1-e6); every refused one rolled back its count.
select is((select sum(count)::int from rate_limits
            where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_session_plan_create_day'), 8,
  'each create spends one slot of the day, and a refused create spends none');
update rate_limits set count = 50
 where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_session_plan_create_day';
set local role mcp_connector;
select throws_like(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0003","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'Connected apps can create at most 50 session plans a day; try again in %',
  'the 51st create of the day is refused');
reset role;
select is((select sum(count)::int from rate_limits
            where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_session_plan_create_day'), 50,
  'the refused create spent nothing');
update rate_limits set count = 0
 where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_session_plan_create_day';
insert into session_plans (author_id, title)
select '3d000000-0000-4000-8000-0000000000a1', 'Bulk ' || g from generate_series(1, 200) g;
set local role mcp_connector;
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0004","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPL1', 'You already have 200 personal session plans, the most a connected app can create plans beside; delete some in Threkir before a connected app creates another.',
  'a create past 200 personal plans is refused');
reset role;
delete from session_plans where author_id = '3d000000-0000-4000-8000-0000000000a1' and title like 'Bulk %';

-- ── 3. Payload rules ──
set local role mcp_connector;
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0005","title":"  ","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'plan: title is required', 'a blank title is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0006","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5},{"movement_name":"B","kind":"hold","duration_s":5},{"movement_name":"C","kind":"rest"}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 3: rest needs duration_s', 'a rest with no duration_s is refused, naming the item');
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0007","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"reps"}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 1: reps needs reps', 'a reps item with no reps is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0008","title":"T","blocks":[{"items":[{"movement_name":"Rest","kind":"rest","duration_s":10,"per_side":true}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 1: a rest is never per_side', 'a per-side rest is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0009","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"jump","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 1: kind must be hold, reps, flow or rest', 'an unknown kind is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0010","title":"T","blocks":[{"rounds":11,"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1: rounds must be a whole number from 1 to 10', 'eleven rounds are refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0011","title":"T","blocks":[{"rest_between_s":601,"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1: rest_between_s must be a whole number from 0 to 600', 'a rest past 600 s is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0012","title":"T","blocks":[]}'::jsonb) $$,
  'MCPV1', 'plan: at least one block with at least one item is required', 'a plan with no blocks is refused');
select throws_ok(
  $$ select mcp_create_session_plan(jsonb_build_object('request_id', 'pgtap-w-0013', 'title', 'T', 'blocks', jsonb_build_array(jsonb_build_object(
       'items', (select jsonb_agg(jsonb_build_object('movement_name', 'M' || g, 'kind', 'hold', 'duration_s', 5))
                   from generate_series(1, 101) g))))) $$,
  'MCPV1', 'plan: at most 100 items in all', 'more than 100 items are refused');

-- ── 5. Delete keeps the follow-along workouts that name the plan ──
reset role;
insert into gym_workouts (id, user_id, started_at, duration_s, is_public, metadata)
select '3d000000-0000-4000-8000-000000000a05', '3d000000-0000-4000-8000-0000000000a1', now() - interval '1 day', 600, false,
       jsonb_build_object('session_plan_id', (select id from mcpw where k = 'a')::text);
set local role mcp_connector;
select is((select sessions_kept from mcp_delete_session_plan((select id from mcpw where k = 'a'))), 1,
  'delete reports the follow-along sessions that keep their history');
reset role;
select ok(not exists (select 1 from session_plans where id = (select id from mcpw where k = 'a'))
          and exists (select 1 from gym_workouts where id = '3d000000-0000-4000-8000-000000000a05'),
  'delete removes the plan and keeps the workout');

-- ── 6. Flag off, then session gone ──
update private.feature_flags set enabled = false where name = 'mcp_plan_write';
set local role mcp_connector;
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0014","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPF1', 'Changing session plans from a connected app is not switched on.', 'create is refused with the flag off');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_plan_write';
delete from auth.sessions where id = '3d000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok(
  $$ select mcp_create_session_plan('{"request_id":"pgtap-w-0015","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPF1', 'Access to Threkir was revoked or has expired; reconnect the connector.', 'create is refused once the session is gone');

-- ── 7. Not for first-party sessions ──
reset role;
select ok(not has_function_privilege('authenticated', 'public.mcp_create_session_plan(jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_update_session_plan(uuid, timestamptz, jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_delete_session_plan(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.mcp_create_session_plan(jsonb)', 'execute'),
  'authenticated and anon cannot call the connector writes');

select * from finish();
rollback;
