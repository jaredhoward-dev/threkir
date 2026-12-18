-- Pins migration 20280220110000 (decisions § 3042): the Claude connector's
-- three session plan writes.
--
--   1. With a live grant session and the `mcp_plan_write` flag on, the
--      connector role creates, updates and deletes its user's own plan, and
--      the blocks, items and est_duration_min come out as the web editor
--      writes them.
--   2. Another user's plan and a club plan are refused as not found.
--   3. Each payload rule is refused with a message naming the item.
--   4. An update carrying a stale updated_at is refused, and changes nothing.
--   5. Deleting a plan a follow-along workout names keeps the workout.
--   6. The flag off, or the session gone, refuses every write.
--   7. Neither `authenticated` nor `anon` can call the three functions.
begin;
select plan(34);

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
   '3d000000-0000-4000-8000-0000000000c1', 'Club flow', false);

create temporary table mcpw (k text primary key, id uuid, updated_at timestamptz) on commit drop;
grant all on mcpw to mcp_connector;

-- pgTAP lives in `extensions`, which the role is (rightly) not granted;
-- this grant lasts only for the test's own transaction.
grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Own plan: create, update, delete ──
insert into mcpw (k, id, updated_at)
select 'a', id, updated_at from mcp_create_session_plan($j${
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
select ok((select wait_between_steps from session_plans where id = (select id from mcpw where k = 'a')),
  'update without wait_between_steps sets the default, on');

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
reset role;
select is((select count(*)::int from session_plans
            where id in ('3d000000-0000-4000-8000-000000000b06', '3d000000-0000-4000-8000-000000000c06')), 2,
  'the refused plans are still there');

-- ── 3. Payload rules ──
set local role mcp_connector;
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"  ","blocks":[{"items":[{"movement_name":"X","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'plan: title is required', 'a blank title is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5},{"movement_name":"B","kind":"hold","duration_s":5},{"movement_name":"C","kind":"rest"}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 3: rest needs duration_s', 'a rest with no duration_s is refused, naming the item');
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"items":[{"movement_name":"A","kind":"reps"}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 1: reps needs reps', 'a reps item with no reps is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"items":[{"movement_name":"Rest","kind":"rest","duration_s":10,"per_side":true}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 1: a rest is never per_side', 'a per-side rest is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"items":[{"movement_name":"A","kind":"jump","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1, item 1: kind must be hold, reps, flow or rest', 'an unknown kind is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"rounds":11,"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1: rounds must be a whole number from 1 to 10', 'eleven rounds are refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"rest_between_s":601,"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPV1', 'block 1: rest_between_s must be a whole number from 0 to 600', 'a rest past 600 s is refused');
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[]}'::jsonb) $$,
  'MCPV1', 'plan: at least one block with at least one item is required', 'a plan with no blocks is refused');
select throws_ok(
  $$ select mcp_create_session_plan(jsonb_build_object('title', 'T', 'blocks', jsonb_build_array(jsonb_build_object(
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
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
  'MCPF1', 'Changing session plans from Claude is not switched on.', 'create is refused with the flag off');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_plan_write';
delete from auth.sessions where id = '3d000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok(
  $$ select mcp_create_session_plan('{"title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold","duration_s":5}]}]}'::jsonb) $$,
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
