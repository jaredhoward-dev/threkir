-- Pins migration 20280306120000 (decisions § 3110): the web editor's save.
--
--   1. A save naming the stored version writes head, blocks and items, keeps
--      the ids it names, inserts new rows and deletes the ones left out.
--   2. A save naming an older version answers `changed` with the stored one
--      and writes nothing; a deleted plan answers `gone`.
--   3. It runs as the caller: another user's plan, even a public one, reads as
--      gone, and anon cannot call it.
begin;
select plan(12);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@ssp.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@ssp.local', '', now(), now());

insert into session_plans (id, author_id, title, is_public, updated_at)
values ('3f000000-0000-4000-8000-000000000001', '3f000000-0000-4000-8000-0000000000a1', 'Before', true,
        '2026-12-01T10:00:00.123456Z');
insert into session_plan_blocks (id, plan_id, position, name) values
  ('3f000000-0000-4000-8000-0000000000b1', '3f000000-0000-4000-8000-000000000001', 0, 'Keep'),
  ('3f000000-0000-4000-8000-0000000000b3', '3f000000-0000-4000-8000-000000000001', 1, 'Drop');
insert into session_plan_items (id, plan_id, block_id, position, movement_name, kind, reps) values
  ('3f000000-0000-4000-8000-0000000000c1', '3f000000-0000-4000-8000-000000000001', '3f000000-0000-4000-8000-0000000000b3', 0, 'Moved', 'reps', 5),
  ('3f000000-0000-4000-8000-0000000000c2', '3f000000-0000-4000-8000-000000000001', '3f000000-0000-4000-8000-0000000000b1', 1, 'Dropped', 'reps', 5);

create temporary table body (v jsonb) on commit drop;
grant select on body to authenticated;
insert into body values ($j${
  "title": " After ", "discipline": "", "equipment": "Mat", "is_public": false, "wait_between_steps": false,
  "checkin_label": null, "est_duration_min": 3,
  "blocks": [{"id": "3f000000-0000-4000-8000-0000000000b1", "name": "Kept", "rounds": 2, "rest_between_s": 10, "rest_between_rounds_s": 0},
             {"id": null, "name": null, "rounds": 1, "rest_between_s": null, "rest_between_rounds_s": null}],
  "items": [{"id": "3f000000-0000-4000-8000-0000000000c1", "movement_name": "Moved", "kind": "hold", "duration_s": 30, "reps": null, "per_side": true, "tempo": null, "cue": " Slow ", "block_index": 0},
            {"id": null, "movement_name": "New", "kind": "reps", "duration_s": null, "reps": 8, "per_side": false, "tempo": null, "cue": null, "block_index": 1},
            {"id": null, "movement_name": "Loose", "kind": "flow", "duration_s": null, "reps": null, "per_side": false, "tempo": null, "cue": null, "block_index": null}]
}$j$);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select results_eq(
  $$ select status, updated_at from save_session_plan('3f000000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', (select v from body)) $$,
  $$ values ('gone'::text, null::timestamptz) $$, 'another user''s public plan reads as gone');

set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select results_eq(
  $$ select status, updated_at from save_session_plan('3f000000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123455Z', (select v from body)) $$,
  $$ values ('changed'::text, '2026-12-01T10:00:00.123456Z'::timestamptz) $$, 'an older version is answered with the stored one');
select is((select title from session_plans where id = '3f000000-0000-4000-8000-000000000001'), 'Before', 'and nothing is written');

select results_eq(
  $$ select status, updated_at from save_session_plan('3f000000-0000-4000-8000-000000000001', '2026-12-01T10:00:00.123456Z', (select v from body)) $$,
  $$ values ('saved'::text, now()) $$, 'the stored version saves and returns the new one');
select ok((select title = 'After' and discipline is null and equipment = 'Mat' and not is_public and not wait_between_steps and est_duration_min = 3
             from session_plans where id = '3f000000-0000-4000-8000-000000000001'), 'the head is written, trimmed');
select is((select string_agg(coalesce(name, '-') || ':' || rounds, ',' order by position) from session_plan_blocks
            where plan_id = '3f000000-0000-4000-8000-000000000001'), 'Kept:2,-:1', 'the blocks are the payload''s');
select is((select string_agg(i.movement_name || ':' || coalesce(b.position::text, '-'), ',' order by i.position)
             from session_plan_items i left join session_plan_blocks b on b.id = i.block_id
            where i.plan_id = '3f000000-0000-4000-8000-000000000001'), 'Moved:0,New:1,Loose:-', 'the items are the payload''s, each in its block');
select ok((select kind = 'hold' and duration_s = 30 and per_side and cue = 'Slow' from session_plan_items
            where id = '3f000000-0000-4000-8000-0000000000c1'), 'an item moved out of a dropped block keeps its id');
select ok(exists (select 1 from session_plan_blocks where id = '3f000000-0000-4000-8000-0000000000b1' and name = 'Kept'),
  'a named block keeps its id');

delete from session_plans where id = '3f000000-0000-4000-8000-000000000001';
select results_eq(
  $$ select status from save_session_plan('3f000000-0000-4000-8000-000000000001', now(), (select v from body)) $$,
  $$ values ('gone'::text) $$, 'a deleted plan reads as gone');
select is((select count(*)::int from session_plans where id = '3f000000-0000-4000-8000-000000000001'), 0, 'and is not brought back');

reset role;
select ok(not has_function_privilege('anon', 'public.save_session_plan(uuid, timestamptz, jsonb)', 'execute'), 'anon cannot call it');

select * from finish();
rollback;
