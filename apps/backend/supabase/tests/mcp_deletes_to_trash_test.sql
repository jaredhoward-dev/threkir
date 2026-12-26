-- Pins 20280425100000 (issue #1684, "Deletes go to a trash"; decisions § 3215):
-- what a connected app deletes goes to the runner's trash.
--
--   1. `recently_deleted` off: each of the four deletes for good, answers no
--      restorable_until, and leaves the trash empty.
--   2. On: every refusal still refuses, and puts nothing in the trash.
--   3. On: each of the four puts the item in the trash whole, for 28 days, and
--      a restore gives back identical rows.
--   4. An app may delete again what was restored, also when the record of its
--      request was cleared meanwhile, except a gym workout: its restore says
--      the runner wants it (decisions § 3384).
--   5. A repeated food delete answers as the first did; an entry logged again
--      with the undo is not restored beside the copy, and an undo sent after a
--      restore, once or twice, writes nothing and answers the restored entry;
--      deleting for good leaves no copy.
--   6. Withdrawing health-data consent empties the food, and refuses the rest.
--   7. A delete spends none of the daily limits, and the purge takes these rows.
--   8. The connector role reaches nothing in the trash.
begin;
select plan(74);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('7a000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcptrash.local', '', now(), now()),
  ('7a000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcptrash.local', '', now(), now());
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '7a000000-%';
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7a000000-0000-4000-8000-00000000005a', '7a000000-0000-4000-8000-0000000000a1', now(), now());
insert into private.feature_flags (name, enabled) values
  ('mcp_food_log', true), ('mcp_food_write', true), ('mcp_gym_write', true), ('mcp_gym_log_write', true), ('mcp_plan_write', true),
  ('recently_deleted', false)
  on conflict (name) do update set enabled = excluded.enabled;

create temporary table ids (kind text, k text, v uuid, primary key (kind, k)) on commit drop;
create temporary table replies (kind text, k text, until timestamptz, body jsonb) on commit drop;
grant all on ids, replies to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;

create function pg_temp.id_of(p_kind text, p_k text) returns uuid language sql as $$
  select v from ids where kind = p_kind and k = p_k;
$$;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"7a000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"7a000000-0000-4000-8000-00000000005a","client_id":"c1"}'
    else '{"sub":"7a000000-0000-4000-8000-0000000000a1","role":"authenticated"}'
  end, true);
$$;

-- Makes one of each through the connector. `p_day` keeps the workouts apart.
create function pg_temp.make(p_k text, p_day integer) returns void language plpgsql as $$
begin
  insert into ids select 'food', p_k, (r.entry ->> 'id')::uuid from mcp_log_food(jsonb_build_object(
    'request_id', 'trash-food-' || p_k, 'entries', '[{"item_name":"Porridge","calories":320,"protein_g":11,"carbs_g":54,"fat_g":6}]'::jsonb)) r;
  insert into ids select 'gym_workout', p_k, r.id from mcp_log_gym_workout(jsonb_build_object(
    'request_id', 'trash-workout-' || p_k, 'started_at', to_char(date '2024-03-01' + p_day, 'YYYY-MM-DD') || 'T18:00:00Z', 'duration_s', 3600, 'unit', 'lb',
    'exercises', '[{"name":"Back squat","sets":[{"reps":5,"load":185,"rpe":8},{"reps":5,"load":190}]},{"name":"Plank","sets":[{"duration_s":60}]}]'::jsonb)) r;
  insert into ids select 'gym_routine', p_k, r.id from mcp_create_gym_routine(jsonb_build_object(
    'request_id', 'trash-routine-' || p_k, 'title', 'Strength ' || p_k, 'unit', 'kg',
    'exercises', '[{"name":"Back squat","sets":[{"reps":5,"load":80,"rest_s":120},{"reps":5,"load":85}]},{"name":"Row","notes":"Slow","sets":[{"reps":8,"load":40}]}]'::jsonb)) r;
  insert into ids select 'session_plan', p_k, r.id from mcp_create_session_plan(jsonb_build_object(
    'request_id', 'trash-plan-' || p_k, 'title', 'Hips ' || p_k,
    'blocks', '[{"rounds":2,"items":[{"movement_name":"Pigeon","kind":"hold","duration_s":60,"per_side":true,"cue":"Breathe"}]},{"items":[{"movement_name":"Bridge","kind":"reps","reps":10}]}]'::jsonb)) r;
end;
$$;

create function pg_temp.remove(p_kind text, p_k text, p_as text) returns void language plpgsql as $$
declare
  v_id uuid := pg_temp.id_of(p_kind, p_k);
begin
  if p_kind = 'food' then
    insert into replies select p_kind, p_as, (r ->> 'restorable_until')::timestamptz, r from mcp_delete_food_entry(v_id) r;
  elsif p_kind = 'gym_workout' then
    insert into replies select p_kind, p_as, r.restorable_until, to_jsonb(r) from mcp_undo_gym_workout(v_id) r;
  elsif p_kind = 'gym_routine' then
    insert into replies select p_kind, p_as, r.restorable_until, to_jsonb(r) from mcp_delete_gym_routine(v_id) r;
  else
    insert into replies select p_kind, p_as, r.restorable_until, to_jsonb(r) from mcp_delete_session_plan(v_id) r;
  end if;
end;
$$;

-- Every stored row of an item, or null when it is off its tables.
create function pg_temp.stored(p_kind text, p_id uuid) returns jsonb language sql security definer as $$
  select case p_kind
    when 'food' then (select to_jsonb(f) from public.food_log f where f.id = p_id)
    when 'gym_workout' then (select jsonb_build_array(to_jsonb(w),
      (select jsonb_agg(to_jsonb(s) order by s.set_index) from public.gym_sets s where s.workout_id = p_id))
      from public.gym_workouts w where w.id = p_id)
    when 'gym_routine' then (select jsonb_build_array(to_jsonb(r),
      (select jsonb_agg(to_jsonb(e) order by e.position) from public.gym_routine_exercises e where e.routine_id = p_id),
      (select jsonb_agg(to_jsonb(s) order by e.position, s.set_index) from public.gym_routine_sets s
         join public.gym_routine_exercises e on e.id = s.routine_exercise_id where e.routine_id = p_id))
      from public.gym_routines r where r.id = p_id)
    when 'session_plan' then (select jsonb_build_array(to_jsonb(p),
      (select jsonb_agg(to_jsonb(b) order by b.position) from public.session_plan_blocks b where b.plan_id = p_id),
      (select jsonb_agg(to_jsonb(i) order by i.id) from public.session_plan_items i where i.plan_id = p_id))
      from public.session_plans p where p.id = p_id)
  end;
$$;

create function pg_temp.trashed() returns integer language sql security definer as $$
  select count(*)::integer from public.deleted_items where user_id = '7a000000-0000-4000-8000-0000000000a1';
$$;

create temporary table kinds (kind text primary key) on commit drop;
insert into kinds values ('food'), ('gym_workout'), ('gym_routine'), ('session_plan');
grant select on kinds to mcp_connector, authenticated;

-- ── 1. Off ──
select pg_temp.act_as('app');
set local role mcp_connector;
select pg_temp.make('off', 1);
select lives_ok(format('select pg_temp.remove(%L, %L, %L)', kind, 'off', 'off'), 'off: ' || kind || ' is deleted') from kinds order by kind;
reset role;
select is((select array_agg(until) filter (where until is not null) from replies where k = 'off'), null, 'off: no reply says it can be restored');
select is((select count(*)::int from kinds where pg_temp.stored(kind, pg_temp.id_of(kind, 'off')) is not null), 0, 'off: all four are gone');
select is(pg_temp.trashed(), 0, 'off: and nothing is in the trash');

-- ── 2. On: the refusals ──
update private.feature_flags set enabled = true where name = 'recently_deleted';
insert into food_log (id, user_id, item_name) values
  ('7a000000-0000-4000-8000-00000000f001', '7a000000-0000-4000-8000-0000000000a1', 'Typed in the app'),
  ('7a000000-0000-4000-8000-00000000f002', '7a000000-0000-4000-8000-0000000000b2', 'Theirs');
insert into gym_workouts (id, user_id, title) values
  ('7a000000-0000-4000-8000-00000000d001', '7a000000-0000-4000-8000-0000000000a1', 'Typed in the app'),
  ('7a000000-0000-4000-8000-00000000d002', '7a000000-0000-4000-8000-0000000000b2', 'Theirs');
insert into gym_routines (id, author_id, title) values
  ('7a000000-0000-4000-8000-00000000a001', '7a000000-0000-4000-8000-0000000000a1', 'Typed in the app'),
  ('7a000000-0000-4000-8000-00000000a002', '7a000000-0000-4000-8000-0000000000b2', 'Theirs');
insert into session_plans (id, author_id, title) values
  ('7a000000-0000-4000-8000-00000000b002', '7a000000-0000-4000-8000-0000000000b2', 'Theirs');
set local role mcp_connector;
select pg_temp.make('edited', 2);
select pg_temp.make('shared', 3);
reset role;
update gym_sets set reps = 4 where workout_id = pg_temp.id_of('gym_workout', 'edited') and set_index = 0;
update gym_routines set title = 'Renamed' where id = pg_temp.id_of('gym_routine', 'edited');
update gym_workouts set is_public = true where id = pg_temp.id_of('gym_workout', 'shared');
update gym_routines set is_public_template = true where id = pg_temp.id_of('gym_routine', 'shared');
update session_plans set is_public = true where id = pg_temp.id_of('session_plan', 'shared');
set local role mcp_connector;
select throws_ok($$ select mcp_delete_food_entry('7a000000-0000-4000-8000-00000000f001') $$, 'MCPN1', null, 'on: a food entry the runner typed is refused');
select throws_ok($$ select mcp_delete_food_entry('7a000000-0000-4000-8000-00000000f002') $$, 'MCPN1', null, 'on: another runner''s food entry is');
select throws_ok($$ select mcp_undo_gym_workout('7a000000-0000-4000-8000-00000000d001') $$, 'MCPN1', null, 'on: a workout the runner typed is');
select throws_ok($$ select mcp_undo_gym_workout('7a000000-0000-4000-8000-00000000d002') $$, 'MCPN1', null, 'on: another runner''s workout is');
select throws_ok($$ select mcp_undo_gym_workout(pg_temp.id_of('gym_workout', 'edited')) $$, 'MCPP1', null, 'on: an edited workout is');
select throws_ok($$ select mcp_undo_gym_workout(pg_temp.id_of('gym_workout', 'shared')) $$, 'MCPP1', null, 'on: a shared workout is');
select throws_ok($$ select mcp_delete_gym_routine('7a000000-0000-4000-8000-00000000a001') $$, 'MCPN1', null, 'on: a routine the runner made is');
select throws_ok($$ select mcp_delete_gym_routine('7a000000-0000-4000-8000-00000000a002') $$, 'MCPN1', null, 'on: another runner''s routine is');
select throws_ok($$ select mcp_delete_gym_routine(pg_temp.id_of('gym_routine', 'edited')) $$, 'MCPP1', null, 'on: an edited routine is');
select throws_ok($$ select mcp_delete_gym_routine(pg_temp.id_of('gym_routine', 'shared')) $$, 'MCPP1', null, 'on: a shared routine is');
select throws_ok($$ select mcp_delete_session_plan('7a000000-0000-4000-8000-00000000b002') $$, 'MCPN1', null, 'on: another runner''s session plan is');
select throws_ok($$ select mcp_delete_session_plan(pg_temp.id_of('session_plan', 'shared')) $$, 'MCPP1', null, 'on: a shared session plan is');
reset role;
select is(pg_temp.trashed() + (select count(*)::int from deleted_items where user_id = '7a000000-0000-4000-8000-0000000000b2'), 0,
  'on: a refusal puts nothing in the trash');

-- ── 3. On: into the trash and back ──
set local role mcp_connector;
select pg_temp.make('on', 4);
reset role;
create temporary table before_delete on commit drop as select kind, pg_temp.stored(kind, pg_temp.id_of(kind, 'on')) as rows from kinds;
create temporary table limits_before on commit drop as
  select jsonb_agg(to_jsonb(r) order by to_jsonb(r)::text) as rows from public.rate_limits r where r.user_id = '7a000000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select lives_ok(format('select pg_temp.remove(%L, %L, %L)', kind, 'on', 'on'), 'on: ' || kind || ' is deleted') from kinds order by kind;
reset role;
select is((select array_agg(distinct until) from replies where k = 'on'), array[now() + interval '28 days'], 'on: every reply says until when');
select is((select count(*)::int from kinds where pg_temp.stored(kind, pg_temp.id_of(kind, 'on')) is not null), 0, 'on: all four are off their tables');
select is(
  (select array_agg(d.item_kind || ' ' || coalesce(d.name, '-') || ' ' || (d.deleted_at + interval '28 days' = r.until) order by d.item_kind)
     from deleted_items d join replies r on r.kind = d.item_kind and r.k = 'on' where d.item_id = pg_temp.id_of(d.item_kind, 'on')),
  array['food Porridge true', 'gym_routine Strength on true', 'gym_workout - true', 'session_plan Hips on true'],
  'on: all four are in the trash until then');
select is(
  (select jsonb_agg(to_jsonb(r) order by to_jsonb(r)::text) from public.rate_limits r where r.user_id = '7a000000-0000-4000-8000-0000000000a1'),
  (select rows from limits_before), 'a delete spends none of the daily limits');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_gym_workout(pg_temp.id_of('gym_workout', 'on')) $$, 'MCPN1', null, 'a repeated undo finds nothing');
select throws_ok($$ select mcp_delete_gym_routine(pg_temp.id_of('gym_routine', 'on')) $$, 'MCPN1', null, 'nor a repeated routine delete');
select throws_ok($$ select mcp_delete_session_plan(pg_temp.id_of('session_plan', 'on')) $$, 'MCPN1', null, 'nor a repeated plan delete');
select pg_temp.remove('food', 'on', 'again');
reset role;
select is((select body - 'repeated' from replies where k = 'again'), (select body - 'repeated' from replies where kind = 'food' and k = 'on'),
  'a repeated food delete answers as the first did');

-- The next log after 30 days clears the record of a request whose item is gone.
delete from private.mcp_gym_workout_requests where request_id = 'trash-workout-on';
delete from private.mcp_gym_routine_requests where request_id = 'trash-routine-on';

select pg_temp.act_as('runner');
set local role authenticated;
select is((select array_agg(restore_deleted_item(kind, pg_temp.id_of(kind, 'on'))) from kinds), array_fill('restored'::text, array[4]), 'the runner restores all four');
reset role;
select is(pg_temp.stored(kind, pg_temp.id_of(kind, 'on')), rows, 'identical rows: ' || kind) from before_delete order by kind;

-- ── 4. Undone again ──
select pg_temp.act_as('app');
set local role mcp_connector;
select lives_ok(format('select pg_temp.remove(%L, %L, %L)', kind, 'on', 'second'), 'after a restore an app deletes it again: ' || kind) from kinds where kind <> 'gym_workout' order by kind;
select throws_ok($$ select mcp_undo_gym_workout(pg_temp.id_of('gym_workout', 'on')) $$, 'MCPP1', null,
  'but not a gym workout: restoring it said the runner wants it, as for a run, even with its record cleared meanwhile');
reset role;
select is((select count(*)::int from replies where k = 'second' and until is not null), 3, 'and those three can be restored again');

-- ── 5. Food: undo and restore, and gone for good ──
-- Restored first. The 'edited' and 'shared' entries are ordinary ones.
create function pg_temp.undo(p_id uuid) returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_array(r.entry -> 'id', r.repeated)) from mcp_log_food(jsonb_build_object(
    'request_id', 'undo-' || replace(p_id::text, '-', ''), 'entries', '[{"item_name":"Porridge","calories":320}]'::jsonb)) r;
$$;
create function pg_temp.meals() returns integer language sql security definer as $$
  select count(*)::integer from public.food_log where user_id = '7a000000-0000-4000-8000-0000000000a1';
$$;
create function pg_temp.spent() returns integer language sql security definer as $$
  select sum(count)::integer from public.rate_limits where user_id = '7a000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_food_log_create_day';
$$;
create temporary table meals_before on commit drop as select pg_temp.meals() as n, pg_temp.spent() as spent;
set local role mcp_connector;
select pg_temp.remove('food', 'shared', 'undo-after');
reset role;
select pg_temp.act_as('runner');
set local role authenticated;
select is(restore_deleted_item('food', pg_temp.id_of('food', 'shared')), 'restored', 'the runner restores a meal an app deleted');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select is(pg_temp.undo(pg_temp.id_of('food', 'shared')), jsonb_build_array(jsonb_build_array(pg_temp.id_of('food', 'shared'), true)),
  'an undo after the restore answers the restored entry as repeated');
select is(pg_temp.undo(pg_temp.id_of('food', 'shared')), jsonb_build_array(jsonb_build_array(pg_temp.id_of('food', 'shared'), true)),
  'and so does the undo sent twice');
reset role;
select is(array[pg_temp.meals(), pg_temp.spent()], (select array[n, spent] from meals_before), 'neither wrote an entry or spent the daily limit');

-- Another runner's entry id is no undo of this runner's: it answers a new entry
-- of the caller's own and shows nothing of theirs.
create temporary table theirs on commit drop as select to_jsonb(f) as row from food_log f where id = '7a000000-0000-4000-8000-00000000f002';
set local role mcp_connector;
select is(pg_temp.undo('7a000000-0000-4000-8000-00000000f002') #>> '{0,1}', 'false', 'another runner''s id finds nothing to answer');
reset role;
select is((select to_jsonb(f) from food_log f where id = '7a000000-0000-4000-8000-00000000f002'), (select row from theirs), 'their entry is untouched');
select is(pg_temp.meals(), (select n + 1 from meals_before), 'and the caller gets an entry of their own');

-- Request ids that are not an undo, one of them an entry's bare id.
set local role mcp_connector;
select is((select r.repeated from mcp_log_food(jsonb_build_object('request_id', pg_temp.id_of('food', 'shared'),
  'entries', '[{"item_name":"Tea","calories":2}]'::jsonb)) r), false, 'an ordinary request id logs a new entry');
select is((select r.repeated from mcp_log_food(jsonb_build_object('request_id', pg_temp.id_of('food', 'shared'),
  'entries', '[{"item_name":"Tea","calories":2}]'::jsonb)) r), true, 'its retry answers that entry');
select is((select r.repeated from mcp_log_food('{"request_id":"undo-breakfast","entries":[{"item_name":"Toast","calories":90}]}'::jsonb) r), false,
  'an id that only begins like an undo does too');
reset role;
select is(pg_temp.meals(), (select n + 3 from meals_before), 'two more entries, none twice');

-- Undone first.
set local role mcp_connector;
select mcp_log_food(jsonb_build_object('request_id', 'undo-' || replace(pg_temp.id_of('food', 'on')::text, '-', ''),
  'entries', '[{"item_name":"Porridge","calories":320}]'::jsonb));
reset role;
select pg_temp.act_as('runner');
set local role authenticated;
select is(restore_deleted_item('food', pg_temp.id_of('food', 'on')), 'conflict', 'an entry logged again with the undo is not restored beside it');
select is(delete_for_good('food', pg_temp.id_of('food', 'on')), true, 'the runner deletes it for good');
reset role;
select is((select count(*)::int from private.mcp_food_deletions where entry_id = pg_temp.id_of('food', 'on')), 0, 'and the copy for a repeated delete goes too');
select pg_temp.act_as('app');
set local role mcp_connector;
select throws_ok($$ select mcp_delete_food_entry(pg_temp.id_of('food', 'on')) $$, 'MCPN1', null, 'so a repeat no longer says it can be restored');

-- A copy an undo made, deleted and undone in turn.
reset role;
create temporary table chain on commit drop as select pg_temp.meals() as n, null::uuid as copy;
grant select, update on chain to mcp_connector, authenticated;
set local role mcp_connector;
select pg_temp.remove('food', 'shared', 'chain');
update chain set copy = (pg_temp.undo(pg_temp.id_of('food', 'shared')) #>> '{0,0}')::uuid;
select mcp_delete_food_entry(copy) from chain;
reset role;
select is(pg_temp.meals(), (select n - 1 from chain), 'a meal deleted, undone and deleted again is gone');
select pg_temp.act_as('runner');
set local role authenticated;
select is(restore_deleted_item('food', pg_temp.id_of('food', 'shared')), 'restored', 'the runner restores the first of the two');
select is((select restore_deleted_item('food', copy) from chain), 'conflict', 'and not the copy beside it');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select is((select pg_temp.undo(copy) from chain), jsonb_build_array(jsonb_build_array(pg_temp.id_of('food', 'shared'), true)),
  'the undo of the copy answers the restored meal');
reset role;
select is(pg_temp.meals(), (select n from chain), 'so the meal is in the log once');
select pg_temp.act_as('app');
set local role mcp_connector;

-- A request sent again after what it logged was deleted is refused, and spends
-- none of the day's limit.
reset role;
insert into private.feature_flags (name, enabled) values ('recently_deleted_runs', true)
  on conflict (name) do update set enabled = excluded.enabled;
create function pg_temp.slots(p_bucket text) returns integer language sql security definer as $$
  select coalesce(sum(count), 0)::integer from public.rate_limits
   where user_id = '7a000000-0000-4000-8000-0000000000a1' and bucket = p_bucket;
$$;
create function pg_temp.log_run() returns uuid language sql as $$
  select id from mcp_log_manual_run('{"request_id":"trash-run-1","started_at":"2024-04-01T07:00:00Z","distance_m":5000,"duration_s":1500}');
$$;
set local role mcp_connector;
insert into ids select 'food', 'retry', (r.entry ->> 'id')::uuid from mcp_log_food('{"request_id":"trash-food-retry","entries":[{"item_name":"Soup","calories":90}]}') r;
insert into ids select 'run', 'retry', pg_temp.log_run();
select mcp_delete_food_entry(pg_temp.id_of('food', 'retry'));
reset role;
select pg_temp.act_as('runner');
set local role authenticated;
select is(move_to_trash('run', pg_temp.id_of('run', 'retry')), 'moved', 'the runner deletes a run an app logged');
reset role;
select pg_temp.act_as('app');
create temporary table slots_before on commit drop as
  select pg_temp.slots('mcp_manual_run_create_day') as run, pg_temp.slots('mcp_food_log_create_day') as food;
select ok((select run > 0 and food > 0 from slots_before), 'both logs spent a slot of the day');
set local role mcp_connector;
select throws_ok($$ select pg_temp.log_run() $$, 'MCPV1',
  'That request_id already logged a run, which was deleted since, so nothing was saved. Send a new request_id only if the runner wants it logged again.',
  'the run''s request sent again says it was deleted');
select throws_ok($$ select mcp_log_food('{"request_id":"trash-food-retry","entries":[{"item_name":"Soup","calories":90}]}') $$, 'MCPV1',
  'this request_id already logged a meal, which was deleted since. Send a new request_id only if the runner wants it logged again',
  'and so does the meal''s');
reset role;
select is(array[pg_temp.slots('mcp_manual_run_create_day'), pg_temp.slots('mcp_food_log_create_day')],
  (select array[run, food] from slots_before), 'neither spends a slot');
select pg_temp.act_as('runner');
set local role authenticated;
select is(restore_deleted_item('run', pg_temp.id_of('run', 'retry')), 'restored', 'the run is restored');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
select is(pg_temp.log_run(), pg_temp.id_of('run', 'retry'), 'and the request answers it again');

-- ── 6. Consent withdrawn ──
select pg_temp.remove('food', 'edited', 'consent');
reset role;
select is((select count(*)::int from deleted_items where item_id = pg_temp.id_of('food', 'edited')), 1, 'a meal an app deleted is in the trash');
select pg_temp.act_as('runner');
set local role authenticated;
select withdraw_health_data_consent();
reset role;
select is((select count(*)::int from deleted_items where item_kind = 'food' and user_id = '7a000000-0000-4000-8000-0000000000a1')
  + (select count(*)::int from private.mcp_food_deletions where user_id = '7a000000-0000-4000-8000-0000000000a1'), 0, 'withdrawal removes it and its copy');
select pg_temp.act_as('app');
set local role mcp_connector;
select throws_ok($$ select mcp_delete_food_entry(pg_temp.id_of('food', 'edited')) $$, 'MCPF1', null, 'and a repeat is refused');
reset role;

-- ── 7. Purge ──
update deleted_items set deleted_at = now() - interval '28 days' where user_id = '7a000000-0000-4000-8000-0000000000a1';
select private.purge_deleted_items();
select is(pg_temp.trashed(), 0, 'the purge takes what an app deleted at 28 days');

-- ── 8. The connector's reach ──
select ok(
  not has_table_privilege('mcp_connector', 'public.deleted_items', 'select')
  and not has_function_privilege('mcp_connector', 'private.put_in_trash(uuid, text, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'private.put_in_trash(uuid, text, uuid)', 'execute')
  and not has_function_privilege('mcp_connector', 'private.lock_food_undo(uuid)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.move_to_trash(text, uuid, timestamptz)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.list_deleted_items(timestamptz, integer)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.restore_deleted_item(text, uuid)', 'execute')
  and not has_function_privilege('mcp_connector', 'public.delete_for_good(text, uuid)', 'execute'),
  'no role runs the shared function, and the connector reaches neither the table nor the four trash functions');

select * from finish();
rollback;
