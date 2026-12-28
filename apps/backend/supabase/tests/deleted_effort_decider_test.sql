-- Pins 20280726400100 to 20280726400400 (decisions § 3538): an admin who
-- deletes their account leaves the decision, and not their id.
--   1. Their rows in the log, and in a run in Recently deleted, name the nil
--      uuid. Another decider and a system row are untouched.
--   2. The admin history tells the three apart.
--   3. An id left by an earlier deletion can be cleared the same way.

begin;
select plan(9);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('35381000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@decider.local', '', now(), now()
  from unnest(array['a1', 'a2', 'c1']) k;
insert into user_profiles (id, display_name)
values (pg_temp.u('a1'), 'Leaving Admin'), (pg_temp.u('a2'), 'Staying Admin'), (pg_temp.u('c1'), 'Rosa Runner')
on conflict (id) do update set display_name = excluded.display_name;
select tests.confirm_consent();
insert into app_admins (user_id) values (pg_temp.u('a1')), (pg_temp.u('a2'));

insert into global_segments (id, name, waypoints, distance_m, is_active)
values (pg_temp.u('e1'), 'Decider loop', '[{"lat":37.5,"lng":-77.5},{"lat":37.504,"lng":-77.5}]', 450, true);
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, is_public)
values (pg_temp.u('b1'), pg_temp.u('c1'), now() - interval '3 days', 5000, 1200, 'app', 'run', true);
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at)
values (pg_temp.u('f1'), pg_temp.u('e1'), pg_temp.u('b1'), pg_temp.u('c1'), 300, now() - interval '3 days');

delete from private.segment_effort_state_log where effort_id = pg_temp.u('f1');
insert into private.segment_effort_state_log (effort_id, old_state, new_state, reason, decided_by, decided_at) values
  (pg_temp.u('f1'), 'ok', 'under_review', 'by the system', null, now() - interval '3 hours'),
  (pg_temp.u('f1'), 'under_review', 'excluded', 'by the one who leaves', pg_temp.u('a1'), now() - interval '2 hours'),
  (pg_temp.u('f1'), 'excluded', 'ok', 'by the one who stays', pg_temp.u('a2'), now() - interval '1 hour');

insert into deleted_items (user_id, item_kind, item_id, content, internal)
values (pg_temp.u('c1'), 'run', pg_temp.u('b9'), '{}', jsonb_build_object(
  'people', '[]'::jsonb,
  'private.segment_effort_state_log', jsonb_build_array(
    jsonb_build_object('id', 1, 'reason', 'system', 'decided_by', null),
    jsonb_build_object('id', 2, 'reason', 'leaves', 'decided_by', pg_temp.u('a1')),
    jsonb_build_object('id', 3, 'reason', 'stays', 'decided_by', pg_temp.u('a2')))));

select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('a1')), 'an admin deletes their account');

-- ── 1. The log and the trash ──
select results_eq(
  format($$ select reason, decided_by from private.segment_effort_state_log
             where effort_id = %L order by decided_at $$, pg_temp.u('f1')),
  format($$ values ('by the system'::text, null::uuid),
                   ('by the one who leaves', '00000000-0000-0000-0000-000000000000'),
                   ('by the one who stays', %L) $$, pg_temp.u('a2')),
  'only their decision changes, and it does not read as the system''s');
select is(
  (select internal -> 'private.segment_effort_state_log' from deleted_items where item_id = pg_temp.u('b9')),
  jsonb_build_array(
    jsonb_build_object('id', 1, 'reason', 'system', 'decided_by', null),
    jsonb_build_object('id', 2, 'reason', 'leaves', 'decided_by', '00000000-0000-0000-0000-000000000000'),
    jsonb_build_object('id', 3, 'reason', 'stays', 'decided_by', pg_temp.u('a2'))),
  'so does the copy a run in Recently deleted holds, in the same order');
select is(
  (select internal -> 'people' from deleted_items where item_id = pg_temp.u('b9')),
  '[]'::jsonb, 'the rest of what it holds is kept');
select is(
  (select count(*)::int from deleted_items where internal::text like '%' || pg_temp.u('a1')::text || '%'),
  0, 'no trashed run names them');

-- ── 2. The history ──
set local role authenticated;
select set_config('request.jwt.claims',
  json_build_object('sub', '35381000-0000-4000-8000-0000000000a2', 'role', 'authenticated')::text, true);
select results_eq(
  $$ select reason, decided_by, decided_by_name
       from admin_segment_effort_history('35381000-0000-4000-8000-0000000000f1') $$,
  $$ values ('by the one who stays'::text, '35381000-0000-4000-8000-0000000000a2'::uuid, 'Staying Admin'::text),
            ('by the one who leaves', '00000000-0000-0000-0000-000000000000', null),
            ('by the system', null, null) $$,
  'the history tells a person, a deleted account and the system apart');
reset role;

-- ── 3. An earlier deletion ──
insert into private.segment_effort_state_log (effort_id, old_state, new_state, reason, decided_by)
values (pg_temp.u('f1'), 'ok', 'excluded', 'long gone', pg_temp.u('dd'));
select lives_ok(format('select private.forget_effort_decider(%L)', pg_temp.u('dd')), 'an id left behind is cleared');
select is(
  (select decided_by from private.segment_effort_state_log where reason = 'long gone'),
  '00000000-0000-0000-0000-000000000000'::uuid, 'to the same marker');
select is(
  (select count(*)::int from private.segment_effort_state_log where decided_by = pg_temp.u('a2')),
  1, 'and nobody else''s');

select * from finish();
rollback;
