-- Pins migration 20280603100000 (issue #1684 P4.5c; decisions § 3282): a
-- connected app asks to change or delete a gym routine the runner made, and
-- only the runner's answer does it. What every kind shares (who may ask and
-- answer, limits, purge) is change_requests_test.sql's.
--
--   1. Asking: nothing changes, the reply names fields and holds no text, and
--      the runner is shown before and after.
--   2. Approve: title, notes, exercises and sets are as asked; an exercise that
--      kept its place and name keeps its superset, tempo, progression rule and
--      a note the app could not read; a workout logged from the routine keeps
--      its sets. Undo: the rows are back exactly.
--   3. A routine edited, shared or attached to a class since the app asked is
--      refused, not overwritten.
--   4. A delete goes to the trash and a restore gives back identical rows; none
--      is asked for with the trash off; the runner deleting a routine takes its
--      waiting request and leaves an applied delete.
--   5. Refused, expired, sent again and a stale delete change nothing.
--   6. Refused: a shared routine, a club's, one a class follows, another
--      runner's, values the forms refuse, the level and the switch.
begin;
select plan(62);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7e000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@routineasks.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'connected_app_levels', 'recently_deleted']) f
  on conflict (name) do update set enabled = true, testers = false;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('7e000000-0000-4000-8000-00000000005a', '7e000000-0000-4000-8000-0000000000a1', now(), now());
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', '7e000000-0000-4000-8000-0000000000e1', 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', 'Helper',
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*;
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
values (gen_random_uuid(), '7e000000-0000-4000-8000-0000000000a1', '7e000000-0000-4000-8000-0000000000e1', 'openid', now() - interval '1 day');
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '7e000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents where user_id::text like '7e000000-%';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$ select ('7e000000-0000-4000-8000-00000000' || p)::uuid $$;
create function pg_temp.app(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'mcp_connector',
    'session_id', pg_temp.id('005a'), 'client_id', pg_temp.id('00e1'))::text, true);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.runner(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('00a1'), 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute 'select to_jsonb(' || p_sql || ')' into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.app_error(p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.app(p_sql);
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;
create sequence pg_temp.n;
create function pg_temp.edit(p_routine text, p_change jsonb, p_request text default null) returns text language sql as $$
  select format('mcp_request_gym_routine_edit(%L)', jsonb_build_object(
    'request_id', coalesce(p_request, 'pgtap-routines-' || nextval('pg_temp.n')), 'routine_id', pg_temp.id(p_routine)) || p_change);
$$;
create function pg_temp.remove(p_routine text) returns text language sql as $$
  select format('mcp_request_gym_routine_delete(%L, %L)', pg_temp.id(p_routine), 'pgtap-routines-' || nextval('pg_temp.n'));
$$;
create function pg_temp.answer(p jsonb, p_yes boolean default true) returns text language sql as $$
  select pg_temp.runner(format('answer_change_request(%L, %L)', p ->> 'change_id', p_yes)) #>> '{}';
$$;
create function pg_temp.undo(p jsonb) returns text language sql as $$
  select pg_temp.runner(format('undo_change_request(%L)', p ->> 'change_id')) #>> '{}';
$$;
create function pg_temp.listed() returns jsonb language sql as $$
  select pg_temp.runner('(select coalesce(jsonb_agg(l), ''[]'') from list_change_requests() l)');
$$;
-- Every stored row of a routine but the time it was last saved, or null.
create function pg_temp.routine(p text) returns jsonb language sql as $$
  select jsonb_build_array(to_jsonb(r) - 'last_modified_at',
           (select jsonb_agg(to_jsonb(e) order by e.position) from public.gym_routine_exercises e where e.routine_id = r.id),
           (select jsonb_agg(to_jsonb(s) order by e.position, s.set_index) from public.gym_routine_sets s
              join public.gym_routine_exercises e on e.id = s.routine_exercise_id where e.routine_id = r.id))
    from public.gym_routines r where r.id = pg_temp.id(p);
$$;
create function pg_temp.workout() returns jsonb language sql as $$
  select jsonb_build_array(to_jsonb(w), (select jsonb_agg(to_jsonb(s) order by s.set_index) from public.gym_sets s where s.workout_id = w.id))
    from public.gym_workouts w where w.id = pg_temp.id('0501');
$$;
create temporary table t (k text primary key, v jsonb) on commit drop;

insert into clubs (id, owner_id, name, slug) values (pg_temp.id('0c01'), pg_temp.id('00a1'), 'Routine asks club', 'routine-asks-club');
insert into gym_routines (id, author_id, club_id, is_public_template, title, notes, exercise_count) values
  (pg_temp.id('0401'), pg_temp.id('00a1'), null, false, 'Leg day', 'After the knee operation', 2),
  (pg_temp.id('0402'), pg_temp.id('00a1'), null, true, 'Shared', null, 0),
  (pg_temp.id('0403'), pg_temp.id('00a1'), pg_temp.id('0c01'), false, 'Club template', null, 0),
  (pg_temp.id('0404'), pg_temp.id('00a1'), null, true, 'Class follows', null, 0),
  (pg_temp.id('0405'), pg_temp.id('00b2'), null, false, 'Theirs', null, 0),
  (pg_temp.id('0406'), pg_temp.id('00a1'), null, false, 'To delete', null, 1);
insert into gym_routine_exercises (id, routine_id, exercise_name, position, superset_group, superset_order) values
  (pg_temp.id('0e01'), pg_temp.id('0401'), 'Back squat', 0, 1, 0),
  (pg_temp.id('0e02'), pg_temp.id('0401'), 'Row', 1, 1, 1),
  (pg_temp.id('0e03'), pg_temp.id('0406'), 'Plank', 0, null, null);
insert into gym_routine_sets (routine_exercise_id, set_index, target_reps_min, target_reps_max, target_weight_kg, tempo) values
  (pg_temp.id('0e01'), 0, 5, 5, 80, '3110'),
  (pg_temp.id('0e01'), 1, 5, 5, 85, null),
  (pg_temp.id('0e02'), 0, 8, 8, 40, null);
insert into gym_routine_sets (routine_exercise_id, set_index, target_duration_s) values (pg_temp.id('0e03'), 0, 60);
insert into events (id, club_id, author_id, title, category, starts_at, gym_routine_id)
values (pg_temp.id('0f01'), pg_temp.id('0c01'), pg_temp.id('00a1'), 'Strength class', 'class', now() + interval '7 days', pg_temp.id('0404'));
update gym_routines set is_public_template = false where id = pg_temp.id('0404');
insert into gym_workouts (id, user_id, title, started_at, duration_s, metadata)
values (pg_temp.id('0501'), pg_temp.id('00a1'), 'Leg day', now() - interval '2 days', 3600, jsonb_build_object('routine_id', pg_temp.id('0401')));
insert into gym_sets (workout_id, set_index, exercise_name, reps, weight_kg) values
  (pg_temp.id('0501'), 0, 'Back squat', 5, 80), (pg_temp.id('0501'), 1, 'Row', 8, 40);
insert into t select 'routine0', pg_temp.routine('0401');
insert into t select 'workout0', pg_temp.workout();

-- ── 1. Asking ──
insert into t select 'ask', pg_temp.app(pg_temp.edit('0401', $${"title": "Leg day, heavier", "notes": null, "unit": "lb", "exercises": [
  {"name": "Back squat", "sets": [{"reps": 5, "load": 200}, {"reps": 3, "reps_max": 5, "load": 210, "rest_s": 180}]},
  {"name": "Row", "notes": "Slow", "sets": [{"reps": 8, "load": 90}]}]}$$));
select is((select v - array['change_id', 'expires_at'] from t where k = 'ask'),
  jsonb_build_object('kind', 'gym_routine', 'routine_id', pg_temp.id('0401'), 'action', 'edit',
    'fields', '["exercises", "notes", "title"]'::jsonb, 'status', 'waiting', 'repeated', false),
  'the app is told the routine, the fields and that it is waiting');
select ok((select v::text !~* 'knee|heavier|squat' from t where k = 'ask'), 'and no text of the routine, old or new');
select is(pg_temp.routine('0401'), (select v from t where k = 'routine0'), 'asking changes nothing');
select is((pg_temp.listed() -> 0) - array['id', 'answered_in', 'created_at', 'expires_at', 'before', 'after'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'gym_routine', 'item_id', pg_temp.id('0401'), 'item_name', 'Leg day',
    'item_date', null, 'action', 'edit', 'status', 'waiting'),
  'the runner is shown the request');
select is((select jsonb_build_array(l -> 'before' ->> 'title', l -> 'before' ->> 'notes', l -> 'before' -> 'exercises' -> 0 -> 'sets' -> 0 -> 'target_weight_kg',
                    l -> 'after' ->> 'title', l -> 'after' -> 'notes', l -> 'after' -> 'exercises' -> 0 -> 'sets' -> 0 -> 'target_weight_kg',
                    jsonb_array_length(l -> 'after' -> 'exercises'))
             from (select pg_temp.listed() -> 0 as l) x),
  '["Leg day", "After the knee operation", 80, "Leg day, heavier", null, 90.72, 2]'::jsonb,
  'with the routine as it is and as it would be, loads in kg');
select ok((select pg_temp.app('mcp_waiting_changes()')::text !~* 'knee|heavier|squat'), 'the list of what waits holds no text either');

-- ── 2. Approve and undo ──
select is(pg_temp.answer((select v from t where k = 'ask')), 'applied', 'the runner approves it');
select is((select row(title, notes, exercise_count)::text from gym_routines where id = pg_temp.id('0401')), '("Leg day, heavier",,2)', 'title, notes and count are as asked');
select is((select jsonb_agg(jsonb_build_array(e.exercise_name, e.notes, e.superset_group, e.superset_order,
                    (select jsonb_agg(jsonb_build_array(s.target_reps_min, s.target_reps_max, s.target_weight_kg, s.rest_s, s.tempo) order by s.set_index)
                       from gym_routine_sets s where s.routine_exercise_id = e.id)) order by e.position)
             from gym_routine_exercises e where e.routine_id = pg_temp.id('0401')),
  '[["Back squat", null, 1, 0, [[5, 5, 90.72, null, "3110"], [3, 5, 95.25, 180, null]]], ["Row", "Slow", 1, 1, [[8, 8, 40.82, null, null]]]]'::jsonb,
  'every exercise and set is as asked, and exercises that kept their place keep their superset and tempo');
select ok((select last_modified_at >= now() from gym_routines where id = pg_temp.id('0401')), 'the phone is told the routine is newer');
select is(pg_temp.workout(), (select v from t where k = 'workout0'), 'a workout logged from the routine keeps its sets');
select is(pg_temp.answer((select v from t where k = 'ask')), 'not_found', 'an answer cannot be used twice');
select is(pg_temp.undo((select v from t where k = 'ask')), 'undone', 'the runner undoes it');
select is(pg_temp.routine('0401'), (select v from t where k = 'routine0'), 'and every row is back exactly, ids included');

insert into t select 'moved', pg_temp.app(pg_temp.edit('0401', $${"unit": "kg", "exercises": [
  {"name": "Row", "sets": [{"reps": 8, "load": 40}]}, {"name": "Back squat", "sets": [{"reps": 5, "load": 80}]}]}$$));
select is((select v -> 'fields' from t where k = 'moved'), '["exercises"]'::jsonb, 'exercises alone can be asked about');
select is(pg_temp.answer((select v from t where k = 'moved')), 'applied', 'and reordered');
select is((select jsonb_agg(jsonb_build_array(e.exercise_name, e.superset_group) order by e.position) from gym_routine_exercises e where e.routine_id = pg_temp.id('0401')),
  '[["Row", null], ["Back squat", null]]'::jsonb, 'which takes the superset apart, as the tool says');
select is(pg_temp.undo((select v from t where k = 'moved')), 'undone', 'and the undo');
select is(pg_temp.routine('0401'), (select v from t where k = 'routine0'), 'puts the superset back');

-- ── 3. Changed or shared meanwhile ──
insert into t select 'late', pg_temp.app(pg_temp.edit('0401', '{"title": "Too late"}'));
update gym_routine_sets set target_weight_kg = 82.5 where routine_exercise_id = pg_temp.id('0e01') and set_index = 0;
insert into t select 'routine1', pg_temp.routine('0401');
select is(pg_temp.answer((select v from t where k = 'late')), 'stale', 'a routine the runner edited since the app asked is refused');
select is(pg_temp.routine('0401'), (select v from t where k = 'routine1'), 'and their edit is not overwritten');
insert into t select 'shared-late', pg_temp.app(pg_temp.edit('0401', '{"title": "Shared meanwhile"}'));
update gym_routines set is_public_template = true where id = pg_temp.id('0401');
select is(pg_temp.answer((select v from t where k = 'shared-late')), 'stale', 'and so is one the runner shared since');
update gym_routines set is_public_template = false where id = pg_temp.id('0401');
select is((select title from gym_routines where id = pg_temp.id('0401')), 'Leg day', 'which keeps its title');

-- ── 4. Delete ──
insert into t select 'routine6', pg_temp.routine('0406');
insert into t select 'gone', pg_temp.app(pg_temp.remove('0406'));
select is((select v - array['change_id', 'expires_at'] from t where k = 'gone'),
  jsonb_build_object('kind', 'gym_routine', 'routine_id', pg_temp.id('0406'), 'action', 'delete', 'fields', null, 'status', 'waiting', 'repeated', false),
  'a delete is asked for');
select is(pg_temp.routine('0406'), (select v from t where k = 'routine6'), 'and asking deletes nothing');
select is(pg_temp.answer((select v from t where k = 'gone')), 'applied', 'the runner approves the delete');
create function pg_temp.closed(p_k text, p_item text) returns jsonb language sql as $$
  select jsonb_build_object(
    'item', pg_temp.routine(p_item),
    'kept', pg_temp.routine('0401'),
    'trash', (select jsonb_agg(to_jsonb(d)) from public.deleted_items d where d.item_kind = 'gym_routine' and d.item_id = pg_temp.id(p_item)),
    'request', (select to_jsonb(c) from public.change_requests c where c.id = (select (v ->> 'change_id')::uuid from t where k = p_k)));
$$;
insert into t values ('gone closed', pg_temp.closed('gone', '0406'));
select is((select row(v #>> '{request,status}', jsonb_array_length(v -> 'trash'), v #>> '{kept,0,title}')::text from t where k = 'gone closed'),
  '(applied,1,"Leg day")', 'which leaves an applied request, one row in the trash and the other routine');
select is(pg_temp.answer((select v from t where k = 'gone')) || ' ' || pg_temp.answer((select v from t where k = 'gone'), false), 'not_found not_found',
  'a second yes to the delete finds nothing, nor does a no');
select is(pg_temp.closed('gone', '0406'), (select v from t where k = 'gone closed'), 'and the trash row, the request and the other routine are exactly as the first answer left them');
select is((select row(pg_temp.routine('0406') is null, (select count(*) from deleted_items d where d.item_kind = 'gym_routine' and d.item_id = pg_temp.id('0406')))::text),
  '(t,1)', 'the routine is off its tables and in the trash');
select is(pg_temp.undo((select v from t where k = 'gone')), 'undone', 'the runner restores it');
select is(pg_temp.routine('0406'), (select v from t where k = 'routine6'), 'and it is back whole');
update private.feature_flags set enabled = false where name = 'recently_deleted';
select alike(pg_temp.app_error(pg_temp.remove('0406')), 'MCPF1 Recently deleted is not switched on%',
  'no delete is asked for when it could not be undone');
update private.feature_flags set enabled = true where name = 'recently_deleted';
insert into t select 'gone-again', pg_temp.app(pg_temp.remove('0406'));
select is(pg_temp.answer((select v from t where k = 'gone-again')), 'applied', 'a second delete is approved');
select is((select row(c.status, pg_temp.routine('0406') is null)::text from change_requests c
            where c.id = (select (v ->> 'change_id')::uuid from t where k = 'gone-again')), '(applied,t)',
  'and the routine leaving its table keeps the applied request, for the undo');
insert into gym_routines (id, author_id, club_id, is_public_template, title, notes, exercise_count)
values (pg_temp.id('0407'), pg_temp.id('00a1'), null, false, 'Dropped by the runner', null, 0);
insert into t select 'dropped', pg_temp.app(pg_temp.edit('0407', '{"title": "Renamed"}'));
insert into t select 'dropped-waiting', to_jsonb((select count(*) from change_requests c
  where c.item_id = pg_temp.id('0407') and c.status = 'waiting'));
delete from gym_routines where id = pg_temp.id('0407');
select is((select v #>> '{}' from t where k = 'dropped-waiting') || '/' ||
          (select count(*) from change_requests c where c.item_id = pg_temp.id('0407')), '1/0',
  'the runner deleting a routine removes the request waiting about it');

-- An exercise that keeps its place and name.
update gym_routine_exercises set notes = 'Keep heart rate under 150', progression = 'linear', progression_params = '{"increment_kg": 2.5}'
 where id = pg_temp.id('0e01');
update gym_routine_exercises set notes = 'Elbows in' where id = pg_temp.id('0e02');
insert into t select 'kept', pg_temp.app(pg_temp.edit('0401', $${"unit": "kg", "exercises": [
  {"name": "Back squat", "sets": [{"reps": 5, "load": 80}]}, {"name": "Row", "sets": [{"reps": 8, "load": 40}]}]}$$));
select is(pg_temp.answer((select v from t where k = 'kept')), 'applied', 'an edit that sends no note for either exercise is approved');
select is((select jsonb_agg(jsonb_build_array(e.exercise_name, e.notes, e.progression, e.progression_params) order by e.position)
             from gym_routine_exercises e where e.routine_id = pg_temp.id('0401')),
  '[["Back squat", "Keep heart rate under 150", "linear", {"increment_kg": 2.5}], ["Row", null, "none", {}]]'::jsonb,
  'a note the app could not read and the progression rule stay, and a note it could read and left out is cleared');

-- A class attached meanwhile.
insert into t select 'class-late', pg_temp.app(pg_temp.edit('0401', '{"title": "Class meanwhile"}'));
update gym_routines set is_public_template = true where id = pg_temp.id('0401');
insert into events (id, club_id, author_id, title, category, starts_at, gym_routine_id)
values (pg_temp.id('0f02'), pg_temp.id('0c01'), pg_temp.id('00a1'), 'Later class', 'class', now() + interval '8 days', pg_temp.id('0401'));
update gym_routines set is_public_template = false where id = pg_temp.id('0401');
select is(pg_temp.answer((select v from t where k = 'class-late')), 'stale', 'a routine a club class took up since the app asked is refused');
select is((select title from gym_routines where id = pg_temp.id('0401')), 'Leg day', 'and keeps its title');
delete from events where id = pg_temp.id('0f02');

-- ── 5. Refused, expired, sent again ──
insert into gym_routines (id, author_id, club_id, is_public_template, title, notes, exercise_count)
values (pg_temp.id('0408'), pg_temp.id('00a1'), null, false, 'Kept', null, 0);
insert into t select 'gone-late', pg_temp.app(pg_temp.remove('0408'));
update gym_routines set is_public_template = true where id = pg_temp.id('0408');
select is(pg_temp.answer((select v from t where k = 'gone-late')), 'stale', 'a routine shared since the app asked is not deleted');
update gym_routines set is_public_template = false where id = pg_temp.id('0408');
insert into t select 'routine2', pg_temp.routine('0401');
insert into t select 'routine8', pg_temp.routine('0408');
insert into t select 'no', pg_temp.app(pg_temp.edit('0401', '{"title": "Refused"}', 'pgtap-routines-no'));
select is(pg_temp.answer((select v from t where k = 'no'), false), 'refused', 'the runner refuses an edit');
select is(pg_temp.answer((select v from t where k = 'no')), 'not_found', 'and a yes after the no finds nothing');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app(pg_temp.edit('0401', '{"title": "Refused"}', 'pgtap-routines-no')) r),
  (select row(v ->> 'change_id', 'refused', 'true')::text from t where k = 'no'), 'the app sending it again is told it was refused and asks nothing new');
insert into t select 'old', pg_temp.app(pg_temp.edit('0401', '{"title": "Too late"}', 'pgtap-routines-old'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old');
select is(pg_temp.answer((select v from t where k = 'old')), 'expired', 'an edit unanswered for a day is not applied');
select is(pg_temp.answer((select v from t where k = 'old'), false), 'expired', 'and a no comes too late as well');
select is(pg_temp.app(pg_temp.edit('0401', '{"title": "Too late"}', 'pgtap-routines-old')) ->> 'status', 'expired', 'the app is told it expired');
insert into t select 'no-gone', pg_temp.app(pg_temp.remove('0408'));
select is(pg_temp.answer((select v from t where k = 'no-gone'), false), 'refused', 'the runner refuses a delete');
insert into t select 'old-gone', pg_temp.app(format('mcp_request_gym_routine_delete(%L, %L)', pg_temp.id('0408'), 'pgtap-routines-old-gone'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'old-gone');
select is(pg_temp.answer((select v from t where k = 'old-gone')), 'expired', 'a delete unanswered for a day is not made');
select is((select row(r ->> 'change_id', r ->> 'status', r ->> 'repeated')::text from pg_temp.app(format('mcp_request_gym_routine_delete(%L, %L)', pg_temp.id('0408'), 'pgtap-routines-old-gone')) r),
  (select row(v ->> 'change_id', 'expired', 'true')::text from t where k = 'old-gone'), 'and the app sending the delete again is told it expired');
select is(pg_temp.routine('0401'), (select v from t where k = 'routine2'), 'the routine the edits named is exactly as it was');
select is(pg_temp.routine('0408'), (select v from t where k = 'routine8'), 'and so is the one the deletes named');
select is((select string_agg(c.status, ' ' order by t.k collate "C") from t join change_requests c on c.id = (t.v ->> 'change_id')::uuid
            where t.k in ('no', 'old', 'no-gone', 'old-gone')),
  'refused refused waiting waiting', 'none of the four is recorded as a change the app made');

-- ── 6. What may be asked ──
select is(
  array[left(pg_temp.app_error(pg_temp.edit('0402', '{"title": "Renamed"}')), 5), left(pg_temp.app_error(pg_temp.remove('0402')), 5)],
  array['MCPP1', 'MCPP1'], 'a routine shared in the public library is refused, to change and to delete');
select is(
  array[left(pg_temp.app_error(pg_temp.edit('0403', '{"title": "Renamed"}')), 5), left(pg_temp.app_error(pg_temp.remove('0403')), 5)],
  array['MCPN1', 'MCPN1'], 'a club''s routine is');
select is(
  array[left(pg_temp.app_error(pg_temp.edit('0404', '{"title": "Renamed"}')), 5), left(pg_temp.app_error(pg_temp.remove('0404')), 5)],
  array['MCPP1', 'MCPP1'], 'one a club class follows is');
select is(
  array[left(pg_temp.app_error(pg_temp.edit('0405', '{"title": "Renamed"}')), 5), left(pg_temp.app_error(pg_temp.remove('0405')), 5)],
  array['MCPN1', 'MCPN1'], 'and another runner''s is');
select is((select array_agg(title order by id) from gym_routines where id in (pg_temp.id('0402'), pg_temp.id('0403'), pg_temp.id('0404'), pg_temp.id('0405'))),
  array['Shared', 'Club template', 'Class follows', 'Theirs'], 'all four untouched');
select is((select count(*)::int from change_requests where item_id in (pg_temp.id('0402'), pg_temp.id('0403'), pg_temp.id('0404'), pg_temp.id('0405'))), 0,
  'with no request stored about any');
select is(
  left(pg_temp.app_error(pg_temp.edit('0401', '{}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"title": null}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"title": "Squat 100 kg day"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"notes": "Max heart rate 190"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"is_public_template": true}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"club_id": null}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"unit": "kg"}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"exercises": [{"name": "Row", "sets": [{"reps": 8}]}]}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"unit": "kg", "exercises": []}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"unit": "kg", "exercises": [{"name": "Row 40 kg", "sets": [{"reps": 8}]}]}')), 5) || ' ' ||
  left(pg_temp.app_error(pg_temp.edit('0401', '{"unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 8, "tempo": "3110"}]}]}')), 5),
  'MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1 MCPV1',
  'no field, no title, a load or heart rate in the text, sharing, the club, a unit alone, exercises without one, none, a load in a name and an unknown set field are refused');
update private.connector_app_levels set level = 'add' where user_id = pg_temp.id('00a1');
select is(
  array[left(pg_temp.app_error(pg_temp.edit('0401', '{"title": "Renamed"}')), 5), left(pg_temp.app_error(pg_temp.remove('0401')), 5)],
  array['MCPF1', 'MCPF1'], 'an app the runner lets only add is refused');
update private.connector_app_levels set level = 'edit' where user_id = pg_temp.id('00a1');
update private.feature_flags set enabled = false where name = 'mcp_own_data_write';
select is(
  array[left(pg_temp.app_error(pg_temp.edit('0401', '{"title": "Renamed"}')), 5), left(pg_temp.app_error(pg_temp.remove('0401')), 5)],
  array['MCPF1', 'MCPF1'], 'and so is every app with the switch off');

select * from finish();
rollback;
