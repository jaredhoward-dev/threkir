-- Pins migration 20280430100000 (issue #1684 P3.3, P4.4; decisions § 3221): a
-- connected app asks to edit or delete a gym workout the runner entered, and
-- nothing changes until the runner answers in Threkir.
--
--   1. Asking stores the exact before and after, changes nothing, and tells the
--      app which fields and never what they hold.
--   2. What may be asked: a fixed list of fields, the checks of logging a
--      workout, no heart rate, only the runner's own finished workouts.
--   3. An approved edit and an approved delete leave the same rows, totals,
--      records, activities and training load as the same change made in the app
--      by another runner with the same log; the undo puts every row back.
--   4. Refused, reused, stale, expired, unanswered and another runner's change
--      nothing. Two answers sent together wait on one row.
--   5. Who may ask and who may answer: page, level, switch, revoked connection,
--      a client's token, grants; and an app removed or lowered below edit
--      while its request waits.
--   6. The limits: five waiting, 50 edits and 20 deletes a day.
--   7. The stored values go with a deletion, a withdrawal of consent, the
--      daily purge and the account.
begin;
select plan(131);

-- A: a connected app changes it. B: the app changes it. C: nobody to them.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('6c000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@changes.local', '', now(), now()
  from unnest(array['a1', 'b2', 'c3']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '6c000000-%';
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@changes.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into private.feature_flags (name, enabled)
select f, true from unnest(array['mcp_own_data_write', 'recently_deleted', 'connected_app_levels', 'mcp_gym_log_write', 'mcp_training_load_read']) f
  on conflict (name) do update set enabled = true, testers = false;

insert into auth.sessions (id, user_id, created_at, updated_at)
select ('6c000000-0000-4000-8000-00000000005' || left(k, 1))::uuid, ('6c000000-0000-4000-8000-0000000000' || k)::uuid, now(), now()
  from unnest(array['a1', 'b2', 'c3']) k;
insert into auth.oauth_clients
select (jsonb_populate_record(null::auth.oauth_clients, jsonb_build_object(
         'id', c.id, 'registration_type', 'dynamic', 'redirect_uris', 'https://claude.ai/api/mcp/auth_callback',
         'grant_types', 'authorization_code,refresh_token', 'client_name', c.name,
         'client_type', 'public', 'token_endpoint_auth_method', 'none', 'created_at', now(), 'updated_at', now()))).*
  from (values ('6c000000-0000-4000-8000-0000000000e1', 'Helper'), ('6c000000-0000-4000-8000-0000000000e2', 'Other')) c(id, name);
-- e1 may edit, e2 may add. B and C connected e1 only so their load can be read.
insert into auth.oauth_consents (id, user_id, client_id, scopes, granted_at)
select gen_random_uuid(), ('6c000000-0000-4000-8000-0000000000' || u)::uuid, ('6c000000-0000-4000-8000-0000000000' || c)::uuid, 'openid', now() - interval '1 day'
  from (values ('a1', 'e1'), ('a1', 'e2'), ('b2', 'e1'), ('c3', 'e1')) v(u, c);
insert into private.connector_consent_pages (user_id, client_id, page_version, granted_at)
select user_id, client_id, 3, granted_at from auth.oauth_consents where user_id::text like '6c000000-%';
insert into private.connector_app_levels (user_id, client_id, level, granted_at)
select user_id, client_id, 'edit', granted_at from auth.oauth_consents
 where user_id::text like '6c000000-%' and client_id = '6c000000-0000-4000-8000-0000000000e1';
grant usage on schema extensions to mcp_connector;

create function pg_temp.id(p text) returns uuid language sql immutable as $$
  select ('6c000000-0000-4000-8000-00000000' || p)::uuid;
$$;

-- Three workouts each, ids ending in the owner's letter: 1 and 2 share a lift,
-- 3 is another day. All recent, so all of them load the runner.
create function pg_temp.mk(p_owner text, p_letter text) returns void language sql as $$
  insert into gym_workouts (id, user_id, title, notes, started_at, duration_s, last_modified_at, metadata)
  select pg_temp.id('0' || i || '1' || p_letter), pg_temp.id('00' || p_owner), 'Session ' || i, 'As planned',
         date_trunc('day', now()) - make_interval(days => 3 * i) + interval '9 hours', 3600, now() - interval '1 hour', '{}'
    from generate_series(1, 3) i;
  insert into gym_sets (workout_id, set_index, exercise_name, exercise_id, set_type, reps, weight_kg, rpe, duration_s)
  select pg_temp.id('0' || w || '1' || p_letter), n, e,
         (select x.id from exercises x where x.name_key = normalise_exercise_name(e) and x.author_id is null), 'working', r, kg, 8, s
    from (values (1, 0, 'Back squat', 5, 100.0, null), (1, 1, 'Back squat', 5, 140.0, null), (1, 2, 'Plank', null, null, 60),
                 (2, 0, 'Back squat', 5, 120.0, null), (3, 0, 'Row', 8, 40.0, null)) v(w, n, e, r, kg, s);
$$;
select pg_temp.mk('a1', 'a'), pg_temp.mk('b2', 'b'), pg_temp.mk('c3', 'c');

create function pg_temp.act_as(p_who text, p_client text default null, p_session text default null) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object(
    'sub', '6c000000-0000-4000-8000-0000000000' || p_who,
    'role', case when p_client is null then 'authenticated' else 'mcp_connector' end,
    'session_id', '6c000000-0000-4000-8000-00000000005' || coalesce(p_session, left(p_who, 1)),
    'client_id', '6c000000-0000-4000-8000-0000000000' || p_client))::text, true);
$$;
-- One statement as an app of A's, or as a runner in Threkir.
create function pg_temp.app(p_sql text, p_client text default 'e1', p_who text default 'a1', p_session text default null) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.act_as(p_who, p_client, p_session);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.runner(p_sql text, p_who text default 'a1') returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.act_as(p_who);
  set local role authenticated;
  execute 'select to_jsonb(' || p_sql || ')' into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.app_error(p_sql text, p_client text default 'e1', p_session text default null) returns text language plpgsql as $$
begin
  perform pg_temp.app(p_sql, p_client, 'a1', p_session);
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;

create sequence pg_temp.n;
create function pg_temp.edit(p_workout text, p_change jsonb, p_request text default null) returns text language sql as $$
  select format('mcp_request_gym_workout_edit(%L)', jsonb_build_object(
    'request_id', coalesce(p_request, 'pgtap-change-' || nextval('pg_temp.n')), 'workout_id', pg_temp.id(p_workout)) || p_change);
$$;
create function pg_temp.del(p_workout text) returns text language sql as $$
  select format('mcp_request_gym_workout_delete(%L, %L)', pg_temp.id(p_workout), 'pgtap-change-' || nextval('pg_temp.n'));
$$;
create function pg_temp.answer(p jsonb, p_yes boolean, p_who text default 'a1') returns text language sql as $$
  select pg_temp.runner(format('answer_change_request(%L, %L)', p ->> 'change_id', p_yes), p_who) #>> '{}';
$$;
create function pg_temp.undo(p jsonb, p_who text default 'a1') returns text language sql as $$
  select pg_temp.runner(format('undo_change_request(%L)', p ->> 'change_id'), p_who) #>> '{}';
$$;
create function pg_temp.listed(p_who text default 'a1') returns jsonb language sql as $$
  select pg_temp.runner('(select coalesce(jsonb_agg(l), ''[]'') from list_change_requests() l)', p_who);
$$;
create function pg_temp.requests() returns integer language sql as $$
  select count(*)::integer from public.change_requests where user_id = pg_temp.id('00a1');
$$;

-- Every row of a runner's log exactly; and what the app shows for it, the owner taken out.
create function pg_temp.rows(p_owner text) returns jsonb language sql as $$
  select jsonb_build_object(
    'workouts', (select jsonb_agg(to_jsonb(g) - 'last_modified_at' order by g.id) from public.gym_workouts g where g.user_id = pg_temp.id('00' || p_owner)),
    'sets', (select jsonb_agg(to_jsonb(s) order by s.workout_id, s.set_index) from public.gym_sets s join public.gym_workouts g on g.id = s.workout_id
              where g.user_id = pg_temp.id('00' || p_owner)));
$$;
create function pg_temp.shown(p_owner text) returns jsonb language sql as $$
  select jsonb_build_object(
    'workouts', (select jsonb_agg(to_jsonb(g) - array['id', 'user_id', 'last_modified_at'] order by g.started_at) from public.gym_workouts g
                  where g.user_id = pg_temp.id('00' || p_owner)),
    'sets', (select jsonb_agg(to_jsonb(s) - array['id', 'workout_id'] order by g.started_at, s.set_index) from public.gym_sets s
               join public.gym_workouts g on g.id = s.workout_id where g.user_id = pg_temp.id('00' || p_owner)),
    'records', pg_temp.runner('(select jsonb_agg(to_jsonb(r) order by r.exercise_name) from gym_exercise_records() r)', p_owner),
    'activities', pg_temp.runner('(select jsonb_agg(a.summary order by a.started_at) from activities a where a.kind = ''lift'')', p_owner),
    'load', pg_temp.app('mcp_training_load()', 'e1', p_owner));
$$;

select is(pg_temp.shown('a1'), pg_temp.shown('b2'), 'the two runners start the same');
select ok(jsonb_array_length(pg_temp.shown('a1') -> 'records') > 0 and pg_temp.shown('a1') -> 'load' -> 'now' <> 'null', 'with records and a training load');
create temporary table t (k text primary key, v jsonb) on commit drop;
grant all on t to mcp_connector, authenticated;
insert into t values ('rows0', pg_temp.rows('a1'));

-- ── 1. Asking changes nothing ──
create function pg_temp.the_edit() returns jsonb language sql as $$
  select jsonb_build_object('title', 'Leg day', 'notes', null, 'started_at', to_char((date_trunc('day', now()) - interval '4 days' + interval '9 hours') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'duration_s', 3000, 'unit', 'kg',
    'exercises', '[{"name": "Back squat", "sets": [{"reps": 5, "load": 100, "rpe": 8}, {"reps": 3, "load": 110, "set_type": "failure"}]}, {"name": "Pull-up", "sets": [{"reps": 12}]}]'::jsonb);
$$;
insert into t select 'ask', pg_temp.app(pg_temp.edit('011a', pg_temp.the_edit(), 'pgtap-the-edit'));
select is((select v - array['change_id', 'expires_at', 'started_at'] from t where k = 'ask'),
  jsonb_build_object('kind', 'gym_workout', 'workout_id', pg_temp.id('011a'), 'action', 'edit', 'status', 'waiting', 'repeated', false,
    'fields', '["duration_s", "notes", "sets", "started_at", "title"]'::jsonb),
  'the app is told which fields, and that it is waiting');
select is(pg_temp.rows('a1'), (select v from t where k = 'rows0'), 'nothing in the log changed');
select is((select v ->> 'expires_at' from t where k = 'ask')::timestamptz, now() + interval '24 hours', 'the runner has a day to answer');
select is(pg_temp.app(pg_temp.edit('011a', pg_temp.the_edit(), 'pgtap-the-edit')) - 'repeated', (select v - 'repeated' from t where k = 'ask'),
  'the same request_id answers the same request');
select is((select count from rate_limits where user_id = pg_temp.id('00a1') and bucket = 'mcp_own_edit_request_day'), 1, 'and spends nothing');
select alike(pg_temp.app_error(pg_temp.edit('011a', '{"title": "x"}', 'pgtap-the-edit')), 'MCPV1 this request_id was already used%', 'with other content it is refused');
select is((pg_temp.listed() -> 0) - array['id', 'answered_in', 'created_at', 'expires_at'],
  jsonb_build_object('app_name', 'Helper', 'item_kind', 'gym_workout', 'item_id', pg_temp.id('011a'), 'item_name', 'Session 1',
    'item_date', (select started_at from gym_workouts where id = pg_temp.id('011a')), 'action', 'edit', 'status', 'waiting',
    'before', jsonb_build_object('title', 'Session 1', 'notes', 'As planned', 'duration_s', 3600,
      'started_at', (select started_at from gym_workouts where id = pg_temp.id('011a')),
      'sets', '[{"exercise": "Back squat", "reps": 5, "weight_kg": 100, "duration_s": null, "rpe": 8, "set_type": "working"},
                {"exercise": "Back squat", "reps": 5, "weight_kg": 140, "duration_s": null, "rpe": 8, "set_type": "working"},
                {"exercise": "Plank", "reps": null, "weight_kg": null, "duration_s": 60, "rpe": 8, "set_type": "working"}]'::jsonb),
    'after', jsonb_build_object('title', 'Leg day', 'notes', null, 'duration_s', 3000,
      'started_at', date_trunc('day', now()) - interval '4 days' + interval '9 hours',
      'sets', '[{"exercise": "Back squat", "reps": 5, "weight_kg": 100, "duration_s": null, "rpe": 8, "set_type": "working"},
                {"exercise": "Back squat", "reps": 3, "weight_kg": 110, "duration_s": null, "rpe": null, "set_type": "failure"},
                {"exercise": "Pull-up", "reps": 12, "weight_kg": null, "duration_s": null, "rpe": null, "set_type": "working"}]'::jsonb)),
  'the runner sees the app, the workout and the exact values before and after');
select is(jsonb_array_length(pg_temp.app('mcp_waiting_changes()')), 1, 'the app finds it among what is waiting');
select is(pg_temp.app('mcp_waiting_changes()', 'e2'), '[]'::jsonb, 'another app of the runner''s does not');
select is(pg_temp.listed('b2'), '[]'::jsonb, 'nor does another runner');

-- ── 2. What may be asked ──
create function pg_temp.edit_error(p_change jsonb, p_workout text default '021a') returns text language sql as $$
  select pg_temp.app_error(pg_temp.edit(p_workout, p_change));
$$;
select alike(pg_temp.edit_error(jsonb_build_object(f, 'x')), 'MCPV1 change: unknown field "' || f || '"%', f || ' cannot be changed')
  from unnest(array['is_public', 'user_id', 'source', 'external_id', 'metadata', 'routine_id', 'last_modified_at']) f;
select alike(pg_temp.edit_error('{"title": "Kept HR under 150"}'), 'MCPV1 change: a connected app cannot write heart rate into the title%', 'heart rate in a title is refused');
select alike(pg_temp.edit_error('{"notes": "avg 150 bpm"}'), 'MCPV1 change: a connected app cannot write heart rate into the notes%', 'and in notes');
select alike(pg_temp.edit_error('{"duration_s": null}'), 'MCPV1 change: duration_s cannot be cleared%', 'the length cannot be cleared');
select alike(pg_temp.edit_error('{"duration_s": 90000}'), 'MCPV1 change: duration_s must be%', 'nor be over a day');
select alike(pg_temp.edit_error('{"started_at": "2020-01-01T09:00:00"}'), 'MCPV1 workout: started_at must be%offset%', 'a start needs its offset');
select alike(pg_temp.edit_error('{"started_at": "2099-01-01T09:00:00Z"}'), 'MCPV1 workout: it would end in the future%', 'and not lie in the future');
select alike(pg_temp.edit_error(jsonb_build_object('started_at', (select started_at from gym_workouts where id = pg_temp.id('031a')))),
  'MCPV1 change: another workout is already logged at that time%', 'moving it onto another workout is refused');
select alike(pg_temp.edit_error('{"exercises": [{"name": "Row", "sets": [{"reps": 5}]}]}'), 'MCPV1 workout: unit must be%', 'sets need their unit');
select alike(pg_temp.edit_error('{"unit": "kg", "exercises": []}'), 'MCPV1 workout: exercises must be a list of 1 to 30%', 'every set cannot be taken away');
select alike(pg_temp.edit_error('{"unit": "kg", "exercises": [{"name": "Row 40 kg", "sets": [{"reps": 5}]}]}'), 'MCPV1 exercise 1: the name carries a load%', 'a load in a name is refused');
select alike(pg_temp.edit_error('{"title": "Session 2", "duration_s": 3600}'), 'MCPV1 change: nothing would change%', 'a change that changes nothing is refused');
select alike(pg_temp.edit_error('{"title": "x"}', '011b'), 'MCPN1 The runner has no gym workout%', 'another runner''s workout is not found');
update gym_workouts set metadata = '{"session_plan_id": "x"}' where id = pg_temp.id('021a');
select alike(pg_temp.edit_error('{"unit": "kg", "exercises": [{"name": "Row", "sets": [{"reps": 5}]}]}'), 'MCPV1 change: this is a follow-along session%', 'a follow-along session keeps the sets its plan gave it');
-- Only an insert can carry the marker (20280601100100), so the fixture steps round the guard.
alter table gym_workouts disable trigger gym_workouts_keep_finished;
update gym_workouts set metadata = '{"gym_session_draft": {}}' where id = pg_temp.id('021a');
alter table gym_workouts enable trigger gym_workouts_keep_finished;
select alike(pg_temp.app_error(pg_temp.del('021a')), 'MCPV1 The runner has not finished%', 'one in progress is refused');
update gym_workouts set metadata = '{}' where id = pg_temp.id('021a');
select is(pg_temp.requests(), 1, 'none of those stored a request');
update gym_workouts set notes = 'HR 171 at the end', title = 'Pulse check' where id = pg_temp.id('031a');
insert into t select 'hidden', pg_temp.app(pg_temp.edit('031a', '{"title": "Back day", "notes": "Easy"}'));
select unalike((select v::text from t where k = 'hidden'), '%171 at the end%', 'what the app may not read is not in its reply');
select unalike((select v::text from t where k = 'hidden') || pg_temp.app('mcp_waiting_changes()')::text, '%Pulse%', 'or in the list');
select alike(pg_temp.listed()::text, '%HR 171 at the end%', 'while the runner is shown it');
select is(pg_temp.answer((select v from t where k = 'hidden'), false), 'refused', 'the runner says no');
update gym_workouts set notes = 'As planned', title = 'Session 3' where id = pg_temp.id('031a');

-- ── 3. The same as in the app ──
select is(pg_temp.answer((select v from t where k = 'ask'), true, 'c3'), 'not_found', 'another runner cannot answer it');
select is(pg_temp.rows('a1'), (select v from t where k = 'rows0'), 'and another runner''s answer changed nothing');
select is(pg_temp.answer((select v from t where k = 'ask'), true), 'applied', 'the runner says yes');
-- As the web editor saves: the workout, then its sets deleted and written again.
select pg_temp.act_as('b2');
set local role authenticated;
update gym_workouts set title = 'Leg day', notes = null, duration_s = 3000, last_modified_at = now(),
       started_at = date_trunc('day', now()) - interval '4 days' + interval '9 hours'
 where id = pg_temp.id('011b');
delete from gym_sets where workout_id = pg_temp.id('011b');
insert into gym_sets (workout_id, set_index, exercise_name, exercise_id, set_type, reps, weight_kg, rpe)
select pg_temp.id('011b'), n, e, (select x.id from exercises x where x.name_key = normalise_exercise_name(e) and x.author_id is null), st, r, kg, rpe
  from (values (0, 'Back squat', 'working', 5, 100.0, 8), (1, 'Back squat', 'failure', 3, 110.0, null), (2, 'Pull-up', 'working', 12, null, null)) v(n, e, st, r, kg, rpe);
reset role;
select is(pg_temp.shown('a1') - 'load', pg_temp.shown('b2') - 'load', 'rows, totals, records and activities match the same edit in the app');
select is(pg_temp.shown('a1') -> 'load', pg_temp.shown('b2') -> 'load', 'and training load');
select isnt(pg_temp.rows('a1'), (select v from t where k = 'rows0'), 'which is a real change');
select cmp_ok((select last_modified_at from gym_workouts where id = pg_temp.id('011a')), '>=', now(), 'a phone''s older copy gives way');
select is(pg_temp.answer((select v from t where k = 'ask'), true), 'not_found', 'the same yes again finds nothing');
select is(pg_temp.answer((select v from t where k = 'ask'), false), 'not_found', 'nor does a no');
select is(pg_temp.app('mcp_waiting_changes()'), '[]'::jsonb, 'the app sees nothing waiting');
select is((select row(l ->> 'status', (l ->> 'expires_at')::timestamptz = now() + interval '28 days')::text from jsonb_array_elements(pg_temp.listed()) l),
  '(applied,t)', 'the runner can undo it for 28 days');
select is(pg_temp.undo((select v from t where k = 'ask'), 'c3'), 'not_found', 'another runner cannot');
select is(pg_temp.undo((select v from t where k = 'ask')), 'undone', 'the runner undoes it');
select is(pg_temp.rows('a1'), (select v from t where k = 'rows0'), 'and every row is as it was, ids included');
select is(pg_temp.undo((select v from t where k = 'ask')), 'not_found', 'an undo works once');
select is(pg_temp.listed(), '[]'::jsonb, 'nothing is left to answer or undo');
select is((select array_agg(distinct row(before, after, original, item_name)::text) from change_requests where status in ('refused', 'undone')),
  array['({},,,)'], 'and the answered requests hold no values');

insert into gym_workouts (id, user_id, title, started_at) values (pg_temp.id('041a'), pg_temp.id('00a1'), 'Bare', now() - interval '20 days');
insert into t select 'bare', pg_temp.app(pg_temp.edit('041a', '{"unit": "lb", "exercises": [{"name": "Row", "sets": [{"reps": 8, "load": 100}]}]}'));
select pg_temp.answer((select v from t where k = 'bare'), true);
select is((select row(set_count, round(volume_kg::numeric))::text from gym_workouts where id = pg_temp.id('041a')), '(1,363)', 'a workout with no sets gets them, in kg');
select pg_temp.undo((select v from t where k = 'bare'));
select is((select row(set_count, round(volume_kg::numeric))::text from gym_workouts where id = pg_temp.id('041a')), '(0,0)', 'and the undo leaves it with none');
delete from gym_workouts where id = pg_temp.id('041a');

insert into t select 'del', pg_temp.app(pg_temp.del('021a'));
select is((select v -> 'fields' from t where k = 'del'), 'null'::jsonb, 'a delete names no field');
select is(pg_temp.listed() -> 0 -> 'before', jsonb_build_object('title', 'Session 2', 'started_at', (select started_at from gym_workouts where id = pg_temp.id('021a')),
  'duration_s', 3600, 'exercise_count', 1, 'set_count', 1), 'the runner sees what would go');
select is(pg_temp.rows('a1'), (select v from t where k = 'rows0'), 'asking deleted nothing');
select is(pg_temp.answer((select v from t where k = 'del'), true), 'applied', 'the runner says yes to the delete');
create function pg_temp.closed(p_k text, p_item text) returns jsonb language sql as $$
  select jsonb_build_object(
    'log', pg_temp.rows('a1'),
    'trash', (select jsonb_agg(to_jsonb(d)) from public.deleted_items d where d.user_id = pg_temp.id('00a1') and d.item_id = pg_temp.id(p_item)),
    'request', (select to_jsonb(c) from public.change_requests c where c.id = (select (v ->> 'change_id')::uuid from t where k = p_k)));
$$;
insert into t values ('del closed', pg_temp.closed('del', '021a'));
select is((select row(v #>> '{request,status}', jsonb_array_length(v -> 'trash'), jsonb_array_length(v #> '{log,workouts}'))::text from t where k = 'del closed'),
  '(applied,1,2)', 'which leaves an applied request, one row in the trash and the other two workouts');
select is(pg_temp.answer((select v from t where k = 'del'), true) || ' ' || pg_temp.answer((select v from t where k = 'del'), false), 'not_found not_found',
  'a second yes to the delete finds nothing, nor does a no');
select is(pg_temp.closed('del', '021a'), (select v from t where k = 'del closed'), 'and the trash row, the request and the rest of the log are exactly as the first answer left them');
delete from gym_workouts where id = pg_temp.id('021b');
update gym_workouts b set title = a.title, notes = a.notes, started_at = a.started_at, duration_s = a.duration_s
  from gym_workouts a where a.id = pg_temp.id('011a') and b.id = pg_temp.id('011b');
delete from gym_sets where workout_id = pg_temp.id('011b');
insert into gym_sets (workout_id, set_index, exercise_name, exercise_id, set_type, reps, weight_kg, rpe, duration_s)
select pg_temp.id('011b'), set_index, exercise_name, exercise_id, set_type, reps, weight_kg, rpe, duration_s from gym_sets where workout_id = pg_temp.id('011a');
select is(pg_temp.shown('a1'), pg_temp.shown('b2'), 'after the delete, everything matches the same delete in the app');
select is((select count(*)::int from deleted_items where user_id = pg_temp.id('00a1') and item_id = pg_temp.id('021a')), 1, 'the workout is in Recently deleted');
select is(pg_temp.listed() -> 0 ->> 'status', 'applied', 'and the runner can undo it');
select is(pg_temp.undo((select v from t where k = 'del')), 'undone', 'they do');
select is(pg_temp.rows('a1'), (select v from t where k = 'rows0'), 'every row is back');
select is(pg_temp.undo((select v from t where k = 'del')), 'not_found', 'once');

-- ── 4. Stale, expired, unanswered, raced ──
insert into t select 'stale', pg_temp.app(pg_temp.edit('021a', '{"title": "From the app"}'));
update gym_workouts set notes = 'Edited on the phone', last_modified_at = last_modified_at + interval '1 second' where id = pg_temp.id('021a');
select is(pg_temp.answer((select v from t where k = 'stale'), true), 'stale', 'a workout edited meanwhile is left alone');
select is((select row(title, notes)::text from gym_workouts where id = pg_temp.id('021a')), '("Session 2","Edited on the phone")', 'as the runner left it');
select is(pg_temp.answer((select v from t where k = 'stale'), true), 'not_found', 'and the request is closed');
insert into t select 'sets', pg_temp.app(pg_temp.del('021a'));
update gym_sets set reps = 6 where workout_id = pg_temp.id('021a');
select is(pg_temp.answer((select v from t where k = 'sets'), true), 'stale', 'one changed set is enough to refuse a delete');
insert into t select 'late', pg_temp.app(pg_temp.edit('021a', '{"title": "Too late"}'));
update change_requests set created_at = now() - interval '24 hours' where id = (select (v ->> 'change_id')::uuid from t where k = 'late');
select is(pg_temp.listed(), '[]'::jsonb, 'unanswered for a day, it is no longer listed');
select is(pg_temp.answer((select v from t where k = 'late'), true), 'expired', 'nor can it be approved');
select is((select title from gym_workouts where id = pg_temp.id('021a')), 'Session 2', 'and an answer after the day ran out changed nothing');
insert into t select 'undo', pg_temp.app(pg_temp.edit('021a', '{"title": "Approved"}'));
select is(pg_temp.answer((select v from t where k = 'undo'), true), 'applied', 'an edit of the title alone applies');
update gym_workouts set notes = 'Changed after', last_modified_at = last_modified_at + interval '1 second' where id = pg_temp.id('021a');
select is(pg_temp.listed(), '[]'::jsonb, 'an edit the workout has moved on from is not offered for undo');
select is(pg_temp.undo((select v from t where k = 'undo')), 'stale', 'and its undo changes nothing');
select is((select row(title, notes)::text from gym_workouts where id = pg_temp.id('021a')), '(Approved,"Changed after")', 'the runner''s later edit stands');
-- Two sessions cannot be opened here. Both functions take this row's lock
-- before they read the request, so the second reads what the first wrote.
select ok(bool_and(p.prosrc ~ 'mcp_log_gym_workout:.*private\.lock_change_requests\(p_uid\);.*private\.lock_change_item\(v_request\);.*for update'
    or p.prosrc ~ 'mcp_log_gym_workout:.*private\.lock_change_requests\(v_uid\);.*private\.lock_change_item\(v_request\);.*status = ''applied'''),
  'an answer and an undo take the logging lock, the runner''s and the item''s, in that order') from pg_proc p where p.oid in ('private.answer_change_request_as'::regproc, 'public.undo_change_request'::regproc);
select alike(pg_get_functiondef('private.lock_change_requests'::regproc), '%for no key update%', 'which only one can hold');

-- Another workout logged meanwhile at the time an edit moves this one to.
create function pg_temp.moved() returns jsonb language sql as $$
  select jsonb_build_object('started_at', to_char((date_trunc('day', now()) - interval '15 days' + interval '9 hours') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'duration_s', 3600);
$$;
create function pg_temp.start_of(p text) returns timestamptz language sql as $$ select started_at from public.gym_workouts where id = pg_temp.id(p) $$;
insert into t values ('021a at', to_jsonb(pg_temp.start_of('021a')));
insert into t select 'move', pg_temp.app(pg_temp.edit('021a', pg_temp.moved()));
insert into gym_workouts (id, user_id, title, started_at, duration_s)
values (pg_temp.id('051a'), pg_temp.id('00a1'), 'In the way', date_trunc('day', now()) - interval '15 days' + interval '9 hours', 3000);
select is(pg_temp.answer((select v from t where k = 'move'), true), 'stale', 'an edit that would now overlap another workout is not made');
select is(to_jsonb(pg_temp.start_of('021a')), (select v from t where k = '021a at'), 'the workout stays where it was');
select is(pg_temp.answer((select v from t where k = 'move'), true), 'not_found', 'and that request is closed too');
insert into t select 'text', pg_temp.app(pg_temp.edit('051a', '{"title": "Renamed"}'));
insert into gym_workouts (id, user_id, title, started_at, duration_s)
values (pg_temp.id('061a'), pg_temp.id('00a1'), 'Double', date_trunc('day', now()) - interval '15 days' + interval '9 hours', 3000);
select is(pg_temp.answer((select v from t where k = 'text'), true), 'applied', 'an edit that moves nothing is not held up by an overlap');
select is(pg_temp.undo((select v from t where k = 'text')), 'undone', 'nor is its undo');
insert into t select 'apart', pg_temp.app(pg_temp.edit('061a', jsonb_build_object('started_at', to_char((date_trunc('day', now()) - interval '18 days' + interval '9 hours') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))));
select is(pg_temp.answer((select v from t where k = 'apart'), true), 'applied', 'an edit moves one of two overlapping workouts away');
select is(pg_temp.undo((select v from t where k = 'apart')), 'undone', 'and its undo puts back the overlap the runner had');
delete from gym_workouts where id in (pg_temp.id('051a'), pg_temp.id('061a'));

insert into t select 'move back', pg_temp.app(pg_temp.edit('021a', pg_temp.moved()));
select is(pg_temp.answer((select v from t where k = 'move back'), true), 'applied', 'with nothing in the way the edit is made');
insert into gym_workouts (id, user_id, title, started_at, duration_s)
select pg_temp.id('051a'), pg_temp.id('00a1'), 'In the way', (v #>> '{}')::timestamptz, 3000 from t where k = '021a at';
select is(pg_temp.undo((select v from t where k = 'move back')), 'stale', 'an undo that would overlap a workout logged since is not made');
select is(to_jsonb(pg_temp.start_of('021a')) <> (select v from t where k = '021a at'), true, 'and moves nothing');
delete from gym_workouts where id = pg_temp.id('051a');
select is(pg_temp.undo((select v from t where k = 'move back')), 'undone', 'once that one is gone, it can be undone');

-- ── 5. Who may ask and who may answer ──
select alike(pg_temp.app_error(pg_temp.edit('021a', '{"title": "x"}'), 'e2'), 'MCPF1 The runner has not allowed this app%', 'an app that may only add cannot ask');
update private.connector_app_levels set level = 'read' where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.del('021a')), 'MCPF1 The runner has not allowed this app%', 'nor one that may only read');
update private.connector_app_levels set level = 'edit' where user_id = pg_temp.id('00a1');
update private.connector_consent_pages set page_version = 2 where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error(pg_temp.edit('021a', '{"title": "x"}')), 'MCPF1 The Threkir page%did not list this%', 'nor one approved on an older page');
update private.connector_consent_pages set page_version = 3 where user_id = pg_temp.id('00a1');
select alike(pg_temp.app_error('mcp_waiting_changes()', 'e1', 'f'), 'MCPF1 Access to Threkir was revoked%', 'nor one the runner removed');
insert into t select 'own', pg_temp.app(pg_temp.edit('021a', '{"title": "Self-approved"}'));
select pg_temp.act_as('a1', 'e1');
set local role authenticated;
select throws_ok($$ select answer_change_request((select (v ->> 'change_id')::uuid from t where k = 'own'), true) $$, '42501', null, 'an app''s own token cannot answer');
select throws_ok($$ select * from list_change_requests() $$, '42501', null, 'or read the values');
reset role;
select ok(
  not has_table_privilege('authenticated', 'public.change_requests', 'select, insert, update, delete')
    and not has_table_privilege('mcp_connector', 'public.change_requests', 'select, insert, update, delete')
    and not has_function_privilege('mcp_connector', 'public.answer_change_request(uuid, boolean)', 'execute')
    and not has_function_privilege('mcp_connector', 'public.undo_change_request(uuid)', 'execute')
    and not has_function_privilege('mcp_connector', 'public.list_change_requests()', 'execute')
    and not has_function_privilege('authenticated', 'public.mcp_request_gym_workout_edit(jsonb)', 'execute')
    and not has_function_privilege('authenticated', 'public.mcp_request_gym_workout_delete(uuid, text)', 'execute'),
  'the grants say the same');
update private.feature_flags set enabled = false where name = 'recently_deleted';
select alike(pg_temp.app_error(pg_temp.del('021a')), 'MCPF1 Recently deleted is not switched on%', 'without the trash, no delete can be asked for');
update private.feature_flags set enabled = false where name = 'mcp_own_data_write';
select alike(pg_temp.app_error(pg_temp.edit('021a', '{"title": "x"}')), 'MCPF1 Asking to change%not switched on%', 'switched off, nothing can');
select pg_temp.act_as('a1');
set local role authenticated;
select throws_ok($$ select * from list_change_requests() $$, '0A000', null, 'and the runner''s list,');
select throws_ok($$ select answer_change_request(gen_random_uuid(), true) $$, '0A000', null, 'answer');
select throws_ok($$ select undo_change_request(gen_random_uuid()) $$, '0A000', null, 'and undo say not supported');
reset role;
update private.feature_flags set enabled = true where name in ('mcp_own_data_write', 'recently_deleted');

-- The runner lowers the level, or removes the app, with requests waiting.
create function pg_temp.level(p_level text) returns void language sql as $$
  select pg_temp.runner(format('set_connector_level(%L, %L)', pg_temp.id('00e1'), p_level));
$$;
create function pg_temp.untouched() returns boolean language sql as $$
  select title = 'Approved' from public.gym_workouts where id = pg_temp.id('021a');
$$;
insert into t select 'kept', pg_temp.app(pg_temp.edit('031a', '{"title": "Applied before"}'));
select pg_temp.answer((select v from t where k = 'kept'), true);
insert into t select 'lowered', pg_temp.app(pg_temp.edit('021a', '{"title": "Lowered"}'));
select pg_temp.level('edit');
select is(jsonb_path_query_array(pg_temp.listed(), '$[*] ? (@.status == "waiting").id') -> 0, (select v -> 'change_id' from t where k = 'lowered'),
  'choosing edit again leaves a request waiting');
select pg_temp.level('add');
select is((select row(status, before, after, item_name)::text from change_requests where id = (select (v ->> 'change_id')::uuid from t where k = 'lowered')),
  '(refused,{},,)', 'lowering the level closes what the app had waiting, values and all');
select pg_temp.level('edit');
select is(pg_temp.answer((select v from t where k = 'lowered'), true), 'not_found', 'raising it again brings nothing back');
insert into t select 'removed', pg_temp.app(pg_temp.edit('021a', '{"title": "Removed"}'));
insert into change_requests (id, user_id, client_id, request_id, payload_hash, item_kind, item_id, action, before, after, fingerprint)
values (pg_temp.id('00f2'), pg_temp.id('00a1'), pg_temp.id('00e2')::text, 'others', '', 'gym_workout', pg_temp.id('021a'), 'edit', '{}', '{}', '');
update auth.oauth_consents set revoked_at = now() where user_id = pg_temp.id('00a1') and client_id = pg_temp.id('00e1');
select is(pg_temp.answer((select v from t where k = 'removed'), true), 'not_found', 'a removed app''s request cannot be approved');
select is(pg_temp.untouched(), true, 'and changes nothing');
select is((select status from change_requests where id = pg_temp.id('00f2')), 'waiting', 'another app''s request is not closed with it');
delete from change_requests where id = pg_temp.id('00f2');
select is(pg_temp.undo((select v from t where k = 'kept')), 'undone', 'what a removed app changed before can still be undone');
-- As if a request slipped in beside the removal: the answer looks for itself.
insert into change_requests (id, user_id, client_id, request_id, payload_hash, item_kind, item_id, action, before, after, fingerprint)
values (pg_temp.id('00f1'), pg_temp.id('00a1'), pg_temp.id('00e1')::text, 'slipped-in', '', 'gym_workout', pg_temp.id('021a'), 'edit',
        '{"title": "Approved"}', '{"title": "Slipped in"}', private.gym_workout_content_hash(pg_temp.id('021a')));
select is(pg_temp.listed(), '[]'::jsonb, 'one that arrived beside the removal is not listed');
select is(pg_temp.answer(jsonb_build_object('change_id', pg_temp.id('00f1')), true), 'not_found', 'nor applied');
select is(pg_temp.untouched(), true, 'so the workout is as the runner left it');
update auth.oauth_consents set revoked_at = null where user_id = pg_temp.id('00a1') and client_id = pg_temp.id('00e1');
select pg_temp.level('edit');
insert into t select 'own again', pg_temp.app(pg_temp.edit('021a', '{"title": "Self-approved"}'));

-- ── 6. Limits ──
insert into t select 'again', pg_temp.app(pg_temp.edit('021a', '{"title": "Corrected"}'));
select is((select count(*)::int from change_requests where user_id = pg_temp.id('00a1') and status = 'waiting' and created_at = now()), 1,
  'asking again about the same workout replaces the app''s earlier request');
select is(pg_temp.answer((select v from t where k = 'own again'), true), 'not_found', 'which can no longer be approved');
insert into change_requests (user_id, client_id, request_id, payload_hash, item_kind, item_id, action, before, after, fingerprint)
select pg_temp.id('00a1'), 'other', 'fill-' || i, '', 'gym_workout', gen_random_uuid(), 'edit', '{}', '{}', '' from generate_series(1, 4) i;
select alike(pg_temp.app_error(pg_temp.edit('031a', '{"title": "x"}')), 'MCPL1 The runner already has 5 changes%waiting%', 'a sixth waiting request is refused');
delete from change_requests where client_id = 'other';
update rate_limits set count = 50 where user_id = pg_temp.id('00a1') and bucket = 'mcp_own_edit_request_day';
select alike(pg_temp.app_error(pg_temp.edit('031a', '{"title": "x"}')), 'MCPL1 Connected apps can ask for at most 50 edits a day%', 'the 51st edit of the day is refused');
update rate_limits set count = 20 where user_id = pg_temp.id('00a1') and bucket = 'mcp_own_delete_request_day';
select alike(pg_temp.app_error(pg_temp.del('031a')), 'MCPL1 Connected apps can ask for at most 20 deletes a day%', 'and the 21st delete');
delete from rate_limits where user_id = pg_temp.id('00a1');

-- ── 7. What is stored goes ──
select is(pg_temp.answer((select v from t where k = 'again'), true), 'applied', 'an edit is applied');
delete from gym_workouts where id = pg_temp.id('021a');
select is((select count(*)::int from change_requests where item_id = pg_temp.id('021a')), 0, 'deleting the workout takes its requests and old values along');
insert into t select 'gone', pg_temp.app(pg_temp.del('031a'));
select is(pg_temp.answer((select v from t where k = 'gone'), true), 'applied', 'a delete is applied');
select is(pg_temp.runner(format('delete_for_good(''gym_workout'', %L)', pg_temp.id('031a'))), 'true'::jsonb, 'and the runner deletes it for good');
select is((select count(*)::int from change_requests where item_id = pg_temp.id('031a')), 0, 'which takes its summary too');

delete from change_requests where user_id::text like '6c000000-%';
insert into change_requests (user_id, client_id, request_id, payload_hash, item_kind, item_id, action, before, fingerprint, status, created_at)
select pg_temp.id('00a1'), 'purge', s || h, '', 'gym_workout', gen_random_uuid(), 'edit', '{}', '', s, now() - make_interval(hours => h)
  from (values ('waiting', 23), ('waiting', 25), ('applied', 25), ('applied', 673), ('refused', 0), ('stale', 0), ('undone', 0)) v(s, h);
select private.purge_change_requests();
select is((select array_agg(request_id order by request_id) from change_requests where client_id = 'purge'), array['applied25', 'waiting23'],
  'the purge keeps only what can still be answered or undone');
select is((select command from cron.job where jobname = 'purge-change-requests'), 'select private.purge_change_requests()', 'and has its schedule');
update change_requests set created_at = now() - interval '30 days' where request_id = 'applied25';
select is(private.deleted_items_overdue_summary() ->> 'overdue_count', '1', 'one a late purge left behind raises the trash''s alert');
select private.erase_health_records(pg_temp.id('00a1'));
select is(pg_temp.requests(), 0, 'withdrawing health-data consent removes every stored value');
insert into t select 'last', pg_temp.app(pg_temp.edit('011a', '{"title": "x"}'));
delete from auth.users where id = pg_temp.id('00a1');
select is(pg_temp.requests(), 0, 'and so does deleting the account');

select * from finish();
rollback;
