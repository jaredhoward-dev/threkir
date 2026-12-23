-- Pins migration 20280306110000 (decisions § 3110), beside
-- mcp_session_plan_writes_test.sql, which holds the rules it kept.
--
--   1. A plan sent back with every field as get_session_plan returns it is
--      stored unchanged: nulls, an untimed hold, an unnamed rest, a value past
--      Claude's limits, a block with no moves and the items in no block
--      included; so is a plan past create's 100 items. One past the 300 the
--      read returns takes only its own fields, and an update may not empty a
--      plan of its moves.
--   2. A field left out keeps its value at every level; null clears it.
--   3. An unknown field is refused by name at every level, and writes nothing.
--   4. A repeated request_id returns the first plan and spends nothing; the
--      same id with other content, or for a plan since deleted, is refused.
--   5. A run and a lifting session with loads are refused; a warm-up jog,
--      mobility work that mentions running and one weighted move are not.
--   6. mcp_session_plan_usage counts the caller's own follow-alongs only.
begin;
select plan(44);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcprt.local', '', now(), now()),
  ('3e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcprt.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_plan_write', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3e000000-0000-4000-8000-00000000005a', '3e000000-0000-4000-8000-0000000000a1', now(), now());

-- A plan as the web editor can leave one. 4000 s and the reps item with no
-- count are both past what Claude may write itself.
insert into session_plans (id, author_id, title, discipline, equipment, est_duration_min, wait_between_steps, checkin_label)
values ('3e000000-0000-4000-8000-000000000001', '3e000000-0000-4000-8000-0000000000a1',
        'Editor plan', null, repeat('e', 400), null, false, 'How is your back?');
insert into session_plan_blocks (id, plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s) values
  ('3e000000-0000-4000-8000-0000000000b1', '3e000000-0000-4000-8000-000000000001', 0, 'Circuit', 3, 15, null),
  ('3e000000-0000-4000-8000-0000000000b3', '3e000000-0000-4000-8000-000000000001', 1, null, 1, null, 0),
  ('3e000000-0000-4000-8000-0000000000b5', '3e000000-0000-4000-8000-000000000001', 2, 'Empty', 1, null, null);
insert into session_plan_items (id, plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue) values
  ('3e000000-0000-4000-8000-0000000000c1', '3e000000-0000-4000-8000-000000000001', '3e000000-0000-4000-8000-0000000000b1', 0, 'Side plank', 'hold', 20, null, true, '3-1-1', 'Hips high'),
  ('3e000000-0000-4000-8000-0000000000c2', '3e000000-0000-4000-8000-000000000001', '3e000000-0000-4000-8000-0000000000b1', 1, '', 'rest', 4000, null, false, null, null),
  ('3e000000-0000-4000-8000-0000000000c3', '3e000000-0000-4000-8000-000000000001', '3e000000-0000-4000-8000-0000000000b3', 2, 'Dead bug', 'reps', null, null, false, null, null),
  ('3e000000-0000-4000-8000-0000000000c4', '3e000000-0000-4000-8000-000000000001', null, 3, 'Breathe', 'flow', null, null, false, null, null);

-- The payload get_session_plan's `plan` makes of it, built as the owner from
-- the stored rows so no column can be missed.
create function pg_temp.items_of(p uuid, b uuid) returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id', i.id, 'movement_name', i.movement_name, 'kind', i.kind, 'duration_s', i.duration_s,
           'reps', i.reps, 'per_side', i.per_side, 'tempo', i.tempo, 'cue', i.cue) order by i.position), '[]')
    from session_plan_items i where i.plan_id = p and i.block_id is not distinct from b;
$$;
create function pg_temp.as_read(p uuid) returns jsonb language sql as $$
  select jsonb_build_object(
    'title', s.title, 'discipline', s.discipline, 'equipment', s.equipment,
    'wait_between_steps', s.wait_between_steps,
    'blocks', (
      select jsonb_agg(g.block order by g.n) from (
        select b.position as n, jsonb_build_object(
          'block_id', b.id, 'name', b.name, 'rounds', b.rounds, 'rest_between_s', b.rest_between_s,
          'rest_between_rounds_s', b.rest_between_rounds_s, 'items', pg_temp.items_of(s.id, b.id)) as block
          from session_plan_blocks b where b.plan_id = s.id
        union all
        select 1000, jsonb_build_object('block_id', null, 'name', null, 'rounds', 1, 'rest_between_s', null,
          'rest_between_rounds_s', null, 'items', pg_temp.items_of(s.id, null))
         where exists (select 1 from session_plan_items i where i.plan_id = s.id and i.block_id is null)
      ) g))
    from session_plans s where s.id = p;
$$;

create temporary table rt (k text primary key, v jsonb) on commit drop;
grant all on rt to mcp_connector;
create function pg_temp.snapshot(p uuid) returns jsonb language sql as $$
  select jsonb_build_object(
    'plan', (select to_jsonb(s) - 'updated_at' - 'est_duration_min' from session_plans s where s.id = p),
    'blocks', (select jsonb_agg(to_jsonb(b) order by b.position) from session_plan_blocks b where b.plan_id = p),
    'items', (select jsonb_agg(to_jsonb(i) order by i.position) from session_plan_items i where i.plan_id = p));
$$;
insert into rt values ('payload', pg_temp.as_read('3e000000-0000-4000-8000-000000000001')), ('before', pg_temp.snapshot('3e000000-0000-4000-8000-000000000001'));

grant usage on schema extensions to mcp_connector;
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Round trip ──
select lives_ok(
  $$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000001', now(), (select v from rt where k = 'payload')) $$,
  'the plan as read is accepted back');
reset role;
select is(pg_temp.snapshot('3e000000-0000-4000-8000-000000000001'), (select v from rt where k = 'before'),
  'sending the plan back as read changes no column of the plan, its blocks or its items');
-- 3 x (20 x 2 + 4000) = 12120 s, 202 min; the rest is an item, so no rest is inserted.
select is((select est_duration_min from session_plans where id = '3e000000-0000-4000-8000-000000000001'), 202, 'the estimate is recomputed from the stored items');

-- ── 2. Omission keeps, null clears ──
set local role mcp_connector;
select lives_ok($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000001', now(), '{"title":"Renamed"}') $$, 'a title alone is an update');
reset role;
select is(pg_temp.snapshot('3e000000-0000-4000-8000-000000000001'),
  jsonb_set((select v from rt where k = 'before'), '{plan,title}', '"Renamed"'), 'a rename changes only the title');
set local role mcp_connector;
select lives_ok($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000001', now(), $j${"equipment":null,"wait_between_steps":null,"blocks":[
  {"block_id":"3e000000-0000-4000-8000-0000000000b1","rest_between_s":null,"items":[
    {"item_id":"3e000000-0000-4000-8000-0000000000c1","movement_name":"Side plank","kind":"hold","duration_s":30},
    {"item_id":"3e000000-0000-4000-8000-0000000000c3","movement_name":"Dead bug","kind":"flow","duration_s":40,"cue":null}]}]}$j$) $$,
  'a partial block and partial items are accepted');
reset role;
select ok((select equipment is null and not wait_between_steps and title = 'Renamed' and checkin_label = 'How is your back?'
             from session_plans where id = '3e000000-0000-4000-8000-000000000001'), 'null clears equipment and leaves the pacing choice');
select ok((select name = 'Circuit' and rounds = 3 and rest_between_s is null from session_plan_blocks
            where id = '3e000000-0000-4000-8000-0000000000b1'), 'a block keeps the name and rounds left out, and null clears its rest');
select ok((select duration_s = 30 and per_side and tempo = '3-1-1' and cue = 'Hips high' from session_plan_items
            where id = '3e000000-0000-4000-8000-0000000000c1'), 'an item keeps per_side, tempo and cue left out');
select is((select count(*)::int from session_plan_items where plan_id = '3e000000-0000-4000-8000-000000000001'), 2, 'items not listed are deleted');
set local role mcp_connector;
select lives_ok($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000001', now(), $j${"blocks":[{"items":[
    {"item_id":"3e000000-0000-4000-8000-0000000000c1","movement_name":"Side plank","kind":"reps","reps":8}]}]}$j$) $$,
  'a hold turned into reps is not refused over its old seconds');
reset role;
select ok((select kind = 'reps' and reps = 8 and duration_s is null from session_plan_items
            where id = '3e000000-0000-4000-8000-0000000000c1'), 'and the seconds go with the kind');

-- ── 3. Unknown fields ──
set local role mcp_connector;
select throws_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0001","title":"T","is_public":true,"blocks":[{"items":[{"movement_name":"Squat","kind":"reps","reps":5}]}]}') $$,
  'MCPV1', 'plan: unknown field "is_public"',
  'an unknown plan field is refused by name');
select throws_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0002","title":"T","blocks":[{"rest_s":5,"items":[{"movement_name":"Squat","kind":"reps","reps":5}]}]}') $$,
  'MCPV1', 'block 1: unknown field "rest_s"',
  'an unknown block field is refused by name');
select throws_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0003","title":"T","blocks":[{"items":[{"movement_name":"Squat","kind":"reps","reps":5,"weight_kg":60}]}]}') $$,
  'MCPV1', 'block 1, item 1: unknown field "weight_kg"; a follow-along plan has no weights: save a lifting session with loads with create_gym_routine',
  'a weight is refused by name and sent to the gym log');
select throws_ok($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000001', now(), '{"title":"X","is_public":true}') $$,
  'MCPV1', 'plan: unknown field "is_public"',
  'an update refuses an unknown field too');
reset role;
select is((select title from session_plans where id = '3e000000-0000-4000-8000-000000000001'), 'Renamed', 'a refused update writes nothing');

-- ── 4. request_id ──
set local role mcp_connector;
select throws_ok($$ select mcp_create_session_plan('{"title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold"}]}]}') $$,
  'MCPV1', 'request_id is required: send a new UUID with every create, and the same one only to retry a create whose reply was lost',
  'a create without a request_id is refused, even called directly');
reset role;
create temporary table made (k text primary key, id uuid, repeated boolean) on commit drop;
grant all on made to mcp_connector;
set local role mcp_connector;
insert into made select 'first', id, repeated from mcp_create_session_plan('{"request_id":"retry-0001","title":"Hips","blocks":[{"items":[{"movement_name":"Pigeon","kind":"hold","duration_s":60}]}]}');
insert into made select 'again', id, repeated from mcp_create_session_plan('{"title":"Hips","equipment":null,"request_id":"retry-0001","blocks":[{"items":[{"kind":"hold","movement_name":"Pigeon","duration_s":60}]}]}');
select ok((select a.id = f.id and a.repeated and not f.repeated from made a, made f where a.k = 'again' and f.k = 'first'),
  'a repeated request_id returns the first plan, whatever the key order or an explicit null');
select throws_ok($$ select mcp_create_session_plan('{"request_id":"retry-0001","title":"Ankles","blocks":[{"items":[{"movement_name":"Pigeon","kind":"hold","duration_s":60}]}]}') $$,
  'MCPV1', 'this request_id already created a different plan; send a new request_id for a new plan, or use update_session_plan to change that one',
  'the same request_id with other content is refused');
select throws_ok($$ select mcp_create_session_plan('{"request_id":"no","title":"T","blocks":[{"items":[{"movement_name":"A","kind":"hold"}]}]}') $$,
  'MCPV1', 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID',
  'a malformed request_id is refused');
reset role;
select is((select sum(count)::int from rate_limits
            where user_id = '3e000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_session_plan_create_day'), 1,
  'the repeat and the refusals spent nothing');
set local role mcp_connector;
select lives_ok($$ select mcp_delete_session_plan((select id from made where k = 'first')) $$, 'the plan can be deleted');
select throws_ok($$ select mcp_create_session_plan('{"request_id":"retry-0001","title":"Hips","blocks":[{"items":[{"movement_name":"Pigeon","kind":"hold","duration_s":60}]}]}') $$,
  'MCPV1', 'the plan this request_id created has since been deleted; send a new request_id to create it again',
  'a late retry does not bring a deleted plan back');

-- ── 5. Runs and lifting sessions ──
select throws_like($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0004","title": "T", "blocks": [{"items": [{"movement_name": "Easy jog", "kind": "flow", "duration_s": 300}, {"movement_name": "Run at 5K pace", "kind": "flow", "duration_s": 900}, {"movement_name": "Cool-down stretch", "kind": "flow", "duration_s": 300}]}]}') $$,
  'this is a run,%', 'a mostly-running session is refused');
select throws_like($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0005","title": "T", "blocks": [{"items": [{"movement_name": "Jog", "kind": "flow", "duration_s": 60}, {"movement_name": "Walk", "kind": "flow", "duration_s": 120}, {"movement_name": "Jog", "kind": "flow", "duration_s": 60}, {"movement_name": "Brisk walk", "kind": "flow", "duration_s": 120}]}]}') $$,
  'this is a run,%', 'run and walk intervals are refused');
select throws_like($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0006","title": "T", "blocks": [{"items": [{"movement_name": "Treadmill run", "kind": "flow", "duration_s": 2100}]}]}') $$,
  'this is a run,%', 'a single treadmill run is refused');
select throws_like($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0007","title": "T", "blocks": [{"items": [{"movement_name": "Back squat 60 kg", "kind": "reps", "reps": 5}, {"movement_name": "Bench press @ 135 lb", "kind": "reps", "reps": 5}, {"movement_name": "Plank walk-out", "kind": "reps", "reps": 8}]}]}') $$,
  'this is a lifting session with loads,%', 'a session of loaded lifts is refused');
select throws_like($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0008","title": "T", "blocks": [{"items": [{"movement_name": "Deadlift", "kind": "reps", "reps": 5, "cue": "80% of 1RM"}, {"movement_name": "Row", "kind": "reps", "reps": 8, "cue": "40kg"}]}]}') $$,
  'this is a lifting session with loads,%', 'loads hidden in cues are refused');
select lives_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0009","title": "T", "blocks": [{"items": [{"movement_name": "Warm-up jog", "kind": "flow", "duration_s": 300}, {"movement_name": "Hip circles", "kind": "flow", "duration_s": 60}, {"movement_name": "Glute bridge", "kind": "reps", "reps": 12}, {"movement_name": "Side plank", "kind": "flow", "duration_s": 240}]}]}') $$, 'a routine with a short warm-up jog is allowed');
select lives_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0010","title": "T", "blocks": [{"items": [{"movement_name": "Warm-up jog", "kind": "flow", "duration_s": 600}, {"movement_name": "Mobility flow", "kind": "flow", "duration_s": 900}]}]}') $$, 'a ten-minute jog that is not most of the work is allowed');
select lives_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0011","title": "T", "blocks": [{"items": [{"movement_name": "Post-run calf stretch", "kind": "flow", "duration_s": 400}, {"movement_name": "Runner''s lunge", "kind": "flow", "duration_s": 400}, {"movement_name": "Running lunge stretch", "kind": "flow", "duration_s": 400}]}]}') $$, 'mobility work that mentions running is allowed');
select lives_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0012","title": "T", "blocks": [{"items": [{"movement_name": "Run on the spot", "kind": "flow", "duration_s": 300}, {"movement_name": "Bear walk", "kind": "flow", "duration_s": 300}]}]}') $$, 'running on the spot and walking drills are allowed');
select lives_ok($$ select mcp_create_session_plan('{"request_id":"pgtap-rt-0013","title": "T", "blocks": [{"items": [{"movement_name": "Kettlebell halo 8 kg", "kind": "reps", "reps": 8}, {"movement_name": "Cat-cow", "kind": "flow", "duration_s": 60}, {"movement_name": "Pigeon", "kind": "flow", "duration_s": 120}]}]}') $$, 'one weighted move in a mobility routine is allowed');


-- ── 1b. Larger plans ──
reset role;
insert into session_plans (id, author_id, title)
values ('3e000000-0000-4000-8000-000000000002', '3e000000-0000-4000-8000-0000000000a1', 'Big');
insert into session_plan_blocks (id, plan_id, position, name)
values ('3e000000-0000-4000-8000-0000000000b6', '3e000000-0000-4000-8000-000000000002', 0, 'All');
insert into session_plan_items (plan_id, block_id, position, movement_name, kind, duration_s)
select '3e000000-0000-4000-8000-000000000002', '3e000000-0000-4000-8000-0000000000b6', g, 'Move ' || g, 'hold', 30 from generate_series(0, 149) g;
insert into rt values ('big', pg_temp.as_read('3e000000-0000-4000-8000-000000000002'));
set local role mcp_connector;
select lives_ok($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000002', now(), (select v from rt where k = 'big')) $$,
  'a plan of 150 moves, past what create allows, goes back as read');
select throws_ok($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000002', now(), '{"blocks":[]}') $$,
  'MCPV1', 'plan: at least one item is required; to remove the whole plan, delete it',
  'an update cannot empty a plan of its moves');
reset role;
select is((select count(*)::int from session_plan_items where plan_id = '3e000000-0000-4000-8000-000000000002'), 150, 'and it keeps every move');
insert into session_plan_items (plan_id, block_id, position, movement_name, kind, duration_s)
select '3e000000-0000-4000-8000-000000000002', '3e000000-0000-4000-8000-0000000000b6', g, 'Move ' || g, 'hold', 30 from generate_series(150, 300) g;
set local role mcp_connector;
select throws_like($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000002', now(), (select v from rt where k = 'big')) $$,
  'plan: it has more than 300 moves or blocks%', 'a plan past what the read returns cannot take blocks');
select lives_ok($$ select mcp_update_session_plan('3e000000-0000-4000-8000-000000000002', now(), '{"title":"Big, renamed"}') $$,
  'but its own fields can still change');
reset role;
select is((select count(*)::int from session_plan_items where plan_id = '3e000000-0000-4000-8000-000000000002'), 301, 'and none of its moves is lost');
set local role mcp_connector;

-- ── 6. Usage ──
reset role;
insert into gym_workouts (user_id, started_at, duration_s, is_public, metadata) values
  ('3e000000-0000-4000-8000-0000000000a1', now() - interval '3 days', 600, false, '{"session_plan_id":"3e000000-0000-4000-8000-000000000001"}'),
  ('3e000000-0000-4000-8000-0000000000a1', now() - interval '1 day', 600, false, '{"session_plan_id":"3e000000-0000-4000-8000-000000000001"}'),
  ('3e000000-0000-4000-8000-0000000000a1', now(), 600, false, '{}'),
  ('3e000000-0000-4000-8000-0000000000b2', now(), 600, false, '{"session_plan_id":"3e000000-0000-4000-8000-000000000001"}');
set local role mcp_connector;
select results_eq($$ select plan_id, last_followed_at, times_followed from mcp_session_plan_usage() $$,
  $$ values ('3e000000-0000-4000-8000-000000000001'::text, now() - interval '1 day', 2) $$,
  'usage counts the caller''s own follow-alongs and the latest one');
select lives_ok($$ select created_at, wait_between_steps, from_club_template from session_plans $$,
  'the connector reads the columns the plan tools return');
reset role;
delete from auth.sessions where id = '3e000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select is((select count(*)::int from mcp_session_plan_usage()), 0, 'usage reads nothing once the session is gone');
reset role;
select ok(not has_function_privilege('authenticated', 'public.mcp_session_plan_usage()', 'execute')
          and not has_function_privilege('authenticated', 'public.mcp_create_session_plan(jsonb)', 'execute')
          and has_function_privilege('mcp_connector', 'public.mcp_create_session_plan(jsonb)', 'execute'),
  'the re-created create and the usage read are the connector''s alone');

select * from finish();
rollback;
