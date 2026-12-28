-- Pins migration 20280726200000 (decisions § 3533): a client whose answer was
-- lost can ask which of its saves of a gym workout are stored.
--
--   1. A save that is stored is named, still after another device wrote on top;
--      one that was refused, or never arrived, is not. A save with no id works
--      as before.
--   2. Nobody else is told, and no role reads the table.
--   3. The ids stay with the workout in Recently deleted and back, and go when
--      it is deleted for good, purged, or its account is deleted.
begin;
select plan(21);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('35330000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@gymmarks.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('recently_deleted', true)
  on conflict (name) do update set enabled = true;
insert into gym_workouts (id, user_id, title, is_public, last_modified_at) values
  (pg_temp.u('60'), pg_temp.u('a1'), 'Legs', true, '2026-12-01T10:00:00Z'),
  (pg_temp.u('61'), pg_temp.u('a1'), 'Push', false, '2026-12-01T10:00:00Z'),
  (pg_temp.u('62'), pg_temp.u('b2'), 'Pull', false, '2026-12-01T10:00:00Z');

-- One save of a workout over its stored version, or over another one named.
create function pg_temp.save(p_id text, p_save text, p_title text, p_over timestamptz default null) returns jsonb
language sql volatile as $$
  select save_gym_workout_edit(pg_temp.u(p_id),
    coalesce(p_over, (select last_modified_at from gym_workouts where id = pg_temp.u(p_id))),
    null, jsonb_build_object('title', p_title), null, pg_temp.u(p_save))
$$;
create function pg_temp.landed(p_id text, variadic p_saves text[]) returns jsonb
language sql volatile as $$
  select save_gym_workout_edit(pg_temp.u(p_id), null, null, '{}', null, null,
    (select array_agg(pg_temp.u(s)) from unnest(p_saves) s)) -> 'landed'
$$;
create function pg_temp.kept(p_id text) returns bigint
language sql volatile security definer as $$
  select count(*) from private.gym_workout_saves where workout_id = pg_temp.u(p_id)
$$;

set local role authenticated;
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('a1'), 'role', 'authenticated')::text, true);

-- ── 1. What is stored ──
select is(save_gym_workout_edit(pg_temp.u('60'), '2026-12-01T10:00:00Z', null, '{"title": "Old app"}', null) - 'workout' - 'sets',
  '{"status": "saved", "landed": []}'::jsonb, 'an app that sends no id saves as before');
select is(pg_temp.save('60', 'c1', 'Leg day') - 'workout' - 'sets',
  jsonb_build_object('status', 'saved', 'landed', jsonb_build_array(pg_temp.u('c1'))), 'a save is named in its own answer');
select is(pg_temp.save('60', 'c2', 'Web') ->> 'status', 'saved', 'another device writes on top');
select is(pg_temp.landed('60', 'c1'), jsonb_build_array(pg_temp.u('c1')), 'and the first is still known to be stored');
select is(pg_temp.save('60', 'c3', 'Late', '2026-12-01T10:00:00Z') - 'workout' - 'sets',
  '{"status": "changed", "landed": []}'::jsonb, 'a save refused is not');
select is(pg_temp.landed('60', 'c3', 'c1', 'c4'), jsonb_build_array(pg_temp.u('c1')), 'nor is one that never arrived');
select is(pg_temp.save('60', 'c1', 'Again', '2026-12-01T10:00:00Z') - 'workout' - 'sets',
  jsonb_build_object('status', 'changed', 'landed', jsonb_build_array(pg_temp.u('c1'))),
  'the same request sent twice says it was stored the first time');
select is(pg_temp.landed('61', 'c1'), '[]'::jsonb, 'an id belongs to one workout');

-- ── 2. Whose they are ──
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('b2'), 'role', 'authenticated')::text, true);
select is(save_gym_workout_edit(pg_temp.u('60'), null, null, '{}', null, null, array[pg_temp.u('c1')]),
  '{"status": "gone"}'::jsonb, 'another runner learns nothing of a public workout');
select is(private.landed_gym_workout_saves(pg_temp.u('60'), array[pg_temp.u('c1')]), '[]'::jsonb, 'nor from the function behind it');
select private.note_gym_workout_save(pg_temp.u('60'), pg_temp.u('c5'));
select throws_ok($$ select 1 from private.gym_workout_saves $$, '42501', null, 'the table has no grant');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('a1'), 'role', 'authenticated')::text, true);
select is(pg_temp.kept('60'), 2::bigint, 'and cannot note an id on it');

-- ── 3. How long they last ──
select move_to_trash('gym_workout', pg_temp.u('60'));
set constraints all immediate;
set constraints all deferred;
select is(pg_temp.kept('60'), 2::bigint, 'the ids stay while the workout is in Recently deleted');
select restore_deleted_item('gym_workout', pg_temp.u('60'));
set constraints all immediate;
set constraints all deferred;
select is(pg_temp.landed('60', 'c1', 'c4'), jsonb_build_array(pg_temp.u('c1')), 'and answer again once it is restored');
select move_to_trash('gym_workout', pg_temp.u('60'));
select ok(delete_for_good('gym_workout', pg_temp.u('60')), 'deleted for good');
set constraints all immediate;
set constraints all deferred;
select is(pg_temp.kept('60'), 0::bigint, 'they go with it');

select is(pg_temp.save('61', 'c6', 'Push day') ->> 'status', 'saved', 'a second workout is saved');
delete from gym_workouts where id = pg_temp.u('61');
set constraints all immediate;
set constraints all deferred;
select is(pg_temp.kept('61'), 0::bigint, 'and one deleted past Recently deleted takes its ids at once');

select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u('b2'), 'role', 'authenticated')::text, true);
select is(pg_temp.save('62', 'c7', 'Pull day') ->> 'status', 'saved', 'the other runner saves one');
reset role;
select is(pg_temp.kept('62'), 1::bigint, 'which is noted');
delete from auth.users where id = pg_temp.u('b2');
set constraints all immediate;
select is(pg_temp.kept('62'), 0::bigint, 'and goes with the account');

select * from finish();
rollback;
