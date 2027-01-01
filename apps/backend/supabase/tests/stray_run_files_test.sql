-- Pins 20280628120000 (decisions § 3408).
--
--   1. Which files count as stray: only those every reason to leave is absent
--      for, one reason a row, and what is counted but never touched.
--   2. Off, a pass records counts and lists nothing. On, it lists for the
--      run_file_erase job, once, and what is named or saved in between is
--      dropped before a batch is given out.
--   3. A delete that names an older version of a run does nothing, and the
--      permanent delete lists the files only with the row gone.
--   4. A workout in Recently deleted is not inserted again; its restore, its
--      edits and a save of a live one still work. Nor is one whose delete came
--      before its first save, for an hour.
begin;
select plan(51);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('5d000000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;
create function pg_temp.f(p_owner text, p_id text, p_rest text) returns text language sql immutable as
$$ select pg_temp.u(p_owner) || '/' || pg_temp.u(p_id) || p_rest $$;
create function pg_temp.become(p uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', case when p is null then '' else jsonb_build_object('sub', p, 'role', 'authenticated')::text end, true);
end;
$$;

-- a1 has the strays, b2 is waiting for an export, d9 has no account.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@strayfiles.local', '', now(), now()
  from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('recently_deleted', true), ('recently_deleted_runs', true)
  on conflict (name) do update set enabled = true;
insert into data_export_jobs (user_id, format, status) values (pg_temp.u('b2'), 'backup', 'queued');

-- Whatever the seed left is not this file's.
select set_config('storage.allow_delete_query', 'true', true);
delete from storage.objects where bucket_id in ('runs', 'run-photos');
delete from private.run_file_erasures;
delete from jobs;

insert into runs (id, user_id, started_at, duration_s, distance_m, source) values
  (pg_temp.u('10'), pg_temp.u('a1'), now() - interval '50 days', 1500, 5000, 'app'),
  (pg_temp.u('11'), pg_temp.u('a1'), now() - interval '51 days', 1500, 5000, 'app');
insert into run_photos (id, run_id, owner_id, storage_path, thumb_512_path) values
  (pg_temp.u('30'), pg_temp.u('10'), pg_temp.u('a1'), pg_temp.f('a1', '30', '.jpg'), pg_temp.f('a1', '30', '_512.jpg')),
  -- Named after another id than its row's.
  (pg_temp.u('39'), pg_temp.u('10'), pg_temp.u('a1'), pg_temp.f('a1', '31', '.png'), null),
  -- The phone's row, before its upload is named.
  (pg_temp.u('32'), pg_temp.u('10'), pg_temp.u('a1'), '', null),
  (pg_temp.u('33'), pg_temp.u('11'), pg_temp.u('a1'), pg_temp.f('a1', '33', '.jpg'), null);

insert into private.held_strava_activities (run_id, user_id, kind, run) values (pg_temp.u('19'), pg_temp.u('a1'), 'ride', '{}');

create temporary table files (bucket text, name text, age interval, why text);
insert into files values
  ('runs', pg_temp.f('a1', '1', '.json.gz'), '31 days', 'stray'),
  ('runs', pg_temp.f('a1', '1', '.hr.json.gz'), '40 days', 'stray'),
  ('runs', pg_temp.f('a1', '1', '.matched.json.gz'), '40 days', 'stray'),
  ('runs', pg_temp.f('a1', '1', '.smoothed.json.gz'), '40 days', 'stray'),
  ('run-photos', pg_temp.f('a1', '2', '.webp'), '31 days', 'stray'),
  ('run-photos', pg_temp.f('a1', '2', '_512.webp'), '31 days', 'stray'),
  ('runs', pg_temp.f('a1', '10', '.json.gz'), '60 days', 'a live run'),
  ('runs', pg_temp.f('a1', '11', '.json.gz'), '60 days', 'a run in the trash'),
  ('runs', pg_temp.f('a1', '19', '.json.gz'), '60 days', 'an activity put aside'),
  ('runs', pg_temp.f('a1', '12', '.json.gz'), '29 days', 'written lately'),
  ('runs', pg_temp.f('a1', '13', '.json.gz'), '60 days', 'one of its files written lately'),
  ('runs', pg_temp.f('a1', '13', '.hr.json.gz'), '1 day', 'one of its files written lately'),
  ('runs', pg_temp.f('a1', '14', '.json.gz'), '60 days', 'a job on its way'),
  ('runs', pg_temp.f('a1', '15', '.json.gz'), '60 days', 'beside a name not known'),
  ('runs', pg_temp.f('a1', '15', '.notes.txt'), '60 days', 'not known'),
  ('runs', pg_temp.u('a1') || '/exports/' || pg_temp.u('16') || '.json', '60 days', 'an old export'),
  ('runs', 'readme.txt', '60 days', 'not known'),
  ('runs', pg_temp.f('b2', '17', '.json.gz'), '60 days', 'an export pending'),
  ('runs', pg_temp.f('d9', '18', '.json.gz'), '60 days', 'no account'),
  ('run-photos', pg_temp.f('a1', '30', '.jpg'), '60 days', 'a live photo'),
  ('run-photos', pg_temp.f('a1', '30', '_512.jpg'), '60 days', 'a live thumbnail'),
  ('run-photos', pg_temp.f('a1', '31', '.png'), '60 days', 'a live photo by its path'),
  ('run-photos', pg_temp.f('a1', '32', '.jpg'), '60 days', 'a photo whose row is not finished'),
  ('run-photos', pg_temp.f('a1', '33', '.jpg'), '60 days', 'a photo of a run in the trash'),
  ('run-photos', pg_temp.f('a1', '34', '.jpg'), '60 days', 'a photo job on its way'),
  ('avatars', pg_temp.f('a1', '35', '.jpg'), '60 days', 'another bucket');
insert into storage.objects (bucket_id, name, created_at, updated_at)
select bucket, name, now() - age, now() - age from files;
insert into jobs (kind, payload) values
  ('map_match', jsonb_build_object('run_id', pg_temp.u('14'))),
  ('photo_process', jsonb_build_object('photo_id', pg_temp.u('34')));

select pg_temp.become(pg_temp.u('a1'));
select is(move_to_trash('run', pg_temp.u('11')), 'moved', 'the second run is in Recently deleted');

-- ── 1. What is stray ──
select results_eq(
  $$ select f.why, count(*)::int
       from private.stray_run_files() s cross join lateral unnest(s.paths) p(path)
       join files f on f.bucket = s.bucket and f.name = p.path
      where s.has_account group by f.why $$,
  $$ values ('stray', 6) $$, 'only the files with no reason to be left');
select is((select count(*)::int from private.stray_run_files() where has_account), 2, 'grouped by what they are named after');
select is(private.stray_run_file_counts(),
  '{"runs": 1, "photos": 1, "files": 6, "accounts": 1, "left_no_account": 1, "left_unrecognised": 2}'::jsonb,
  'and counted, beside what is never touched');
select is_empty($$ select * from private.run_file_ids('runs', '../' || pg_temp.f('a1', '1', '.json.gz')) $$, 'a path that does not start with two ids has none');
select is((select known from private.run_file_ids('runs', upper(pg_temp.f('a1', '1', '.json.gz')))), null, 'nor one in another case');
select is((select known from private.run_file_ids('runs', pg_temp.f('a1', '1', '.json.gz/x'))), false, 'and a deeper one is not known');

-- Each reason to leave a run, on its own.
savepoint reasons;
delete from private.held_strava_activities;
select ok(exists (select 1 from private.stray_run_files() where file_id = pg_temp.u('19')), 'an activity no longer put aside does not hold its map');
delete from data_export_jobs where user_id = pg_temp.u('b2');
select ok(exists (select 1 from private.stray_run_files() where file_id = pg_temp.u('17')), 'an export that has ended no longer holds them');
delete from jobs;
select ok(exists (select 1 from private.stray_run_files() where file_id = pg_temp.u('14')), 'nor a job that has');
select ok(exists (select 1 from private.stray_run_files() where file_id = pg_temp.u('34')), 'nor a photo''s');
update deleted_items set deleted_at = now() - interval '40 days' where item_id = pg_temp.u('11');
select ok(not exists (select 1 from private.stray_run_files() where file_id in (pg_temp.u('11'), pg_temp.u('33'))),
  'a run in the trash holds its files however old it is there');
rollback to savepoint reasons;

-- ── 2. A pass ──
select is((select enabled from private.feature_flags where name = 'run_file_stray_sweep'), false, 'it comes switched off');
select is(private.sweep_stray_run_files() -> 'listed', '0'::jsonb, 'off, a pass lists nothing');
select is_empty($$ select * from private.run_file_erasures $$, 'really');
select results_eq($$ select armed, listed, counts ->> 'files' from private.stray_run_file_passes where ran_at >= now() $$, $$ values (false, 0, '6') $$,
  'and records what it would have');
select is((select count(*)::int from jobs where kind = 'run_file_erase'), 0, 'with no job');

update private.feature_flags set enabled = true where name = 'run_file_stray_sweep';
insert into private.stray_run_file_passes (ran_at, armed, listed, counts) values (now() - interval '91 days', false, 0, '{}');
select is(private.sweep_stray_run_files() -> 'listed', '2'::jsonb, 'on, it lists the run and the photo');
select results_eq($$ select f.why, count(*)::int from run_file_erase_paths() e join files f on f.bucket = e.bucket and f.name = e.path group by f.why $$,
  $$ values ('stray', 6) $$, 'the worker is given exactly the stray files');
select is((select count(*)::int from jobs where kind = 'run_file_erase'), 1, 'by one job');
select is((select count(*)::int from private.stray_run_file_passes where ran_at < now() - interval '90 days'), 0, 'old counts are dropped');
select is(private.sweep_stray_run_files() -> 'listed', '0'::jsonb, 'a second pass lists nothing twice');

-- Saved between the list and the erase.
savepoint saved;
insert into runs (id, user_id, started_at, duration_s, distance_m, source) values
  (pg_temp.u('1'), pg_temp.u('a1'), now() - interval '52 days', 1500, 5000, 'app');
insert into run_photos (id, run_id, owner_id, storage_path) values (pg_temp.u('2'), pg_temp.u('10'), pg_temp.u('a1'), '');
select is_empty($$ select * from run_file_erase_paths() $$, 'a run or a photo saved since keeps its files');
rollback to savepoint saved;
select is((select count(*)::int from run_file_erase_paths()), 6, 'as they were without it');
set local role authenticated;
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('runs', pg_temp.f('a1', '1', '.extra.json.gz')) $$,
  '42501', null, 'the owner cannot upload to a run being erased');
reset role;

savepoint cap;
delete from private.run_file_erasures;
insert into storage.objects (bucket_id, name, created_at, updated_at)
select 'runs', pg_temp.f('a1', (100000 + n)::text, '.json.gz'), now() - interval '60 days', now() - interval '60 days' from generate_series(1, 250) n;
select is(private.sweep_stray_run_files() -> 'listed', '200'::jsonb, 'one pass lists 200 at most');
rollback to savepoint cap;

select ok(not has_function_privilege('authenticated', 'private.sweep_stray_run_files()', 'execute')
  and not has_function_privilege('service_role', 'private.sweep_stray_run_files()', 'execute')
  and not has_function_privilege('authenticated', 'private.stray_run_files()', 'execute')
  and not has_table_privilege('authenticated', 'private.stray_run_file_passes', 'select'), 'no caller can start a pass or read one');

-- ── 3. A delete that arrives late ──
delete from private.run_file_erasures;
delete from jobs;
create temporary table read_at as select updated_at as v from runs where id = pg_temp.u('10');
select is(move_to_trash('run', pg_temp.u('10'), (select v - interval '1 second' from read_at)), 'changed', 'a move of an older version does nothing');
select is(delete_run_for_good(pg_temp.u('10'), (select v - interval '1 second' from read_at)), 'changed', 'nor does a permanent delete');
select ok(exists (select 1 from runs where id = pg_temp.u('10')) and not exists (select 1 from private.run_file_erasures), 'the run stays with its files');
select is(move_to_trash('run', pg_temp.u('99'), (select v from read_at)), 'not_found', 'a run that is not there is not found');
select throws_ok($$ select move_to_trash('food', pg_temp.u('99'), now()) $$, '22023', null, 'only a run has a version to match');
savepoint moved;
select is(move_to_trash('run', pg_temp.u('10'), (select v from read_at)), 'moved', 'the version read is moved');
rollback to savepoint moved;
savepoint unasked;
select is(move_to_trash('run', pg_temp.u('10')), 'moved', 'and so is one an older app sends with none');
rollback to savepoint unasked;

select pg_temp.become(pg_temp.u('b2'));
select is(delete_run_for_good(pg_temp.u('10')), 'not_found', 'another runner cannot delete it');
select pg_temp.become(null);
select throws_ok($$ select delete_run_for_good(pg_temp.u('10')) $$, '42501', null, 'nor can nobody');
select pg_temp.become(pg_temp.u('a1'));
update private.feature_flags set enabled = false where name in ('recently_deleted', 'recently_deleted_runs');
select is(delete_run_for_good(pg_temp.u('10'), (select v from read_at)), 'deleted', 'the version read is deleted, whatever the trash switches say');
select ok(not exists (select 1 from runs where id = pg_temp.u('10')), 'the row goes');
select set_eq($$ select bucket, path from run_file_erase_paths() $$,
  $$ values ('runs', pg_temp.f('a1', '10', '.json.gz')), ('run-photos', pg_temp.f('a1', '30', '.jpg')),
            ('run-photos', pg_temp.f('a1', '30', '_512.jpg')), ('run-photos', pg_temp.f('a1', '31', '.png')) $$,
  'and its files are listed with it');
update private.feature_flags set enabled = true where name in ('recently_deleted', 'recently_deleted_runs');

-- ── 4. A workout saved again ──
insert into gym_workouts (id, user_id, title) values (pg_temp.u('60'), pg_temp.u('a1'), 'Legs');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('60'), pg_temp.u('a1'), 'Legs again') on conflict (id) do update set title = excluded.title;
select is((select title from gym_workouts where id = pg_temp.u('60')), 'Legs again', 'a save of a live workout is an edit');
select is(move_to_trash('gym_workout', pg_temp.u('60')), 'moved', 'it is deleted');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('60'), pg_temp.u('a1'), 'Late') on conflict (id) do nothing;
select is_empty($$ select 1 from gym_workouts where id = pg_temp.u('60') $$, 'its first save, arriving late, does not bring it back');
savepoint restored;
select is(restore_deleted_item('gym_workout', pg_temp.u('60')), 'restored', 'the runner''s restore does');
update gym_workouts set title = 'Edited' where id = pg_temp.u('60');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('60'), pg_temp.u('a1'), 'Edited twice') on conflict (id) do update set title = excluded.title;
select is((select title from gym_workouts where id = pg_temp.u('60')), 'Edited twice', 'and the restored one can be edited and saved');
rollback to savepoint restored;
savepoint expired;
update deleted_items set deleted_at = now() - interval '28 days' where item_id = pg_temp.u('60');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('60'), pg_temp.u('a1'), 'Backup');
select ok(exists (select 1 from gym_workouts where id = pg_temp.u('60')), 'past 28 days a backup can put it back');
rollback to savepoint expired;
savepoint off;
update private.feature_flags set enabled = false where name = 'recently_deleted';
insert into gym_workouts (id, user_id, title) values (pg_temp.u('60'), pg_temp.u('a1'), 'Off');
select ok(exists (select 1 from gym_workouts where id = pg_temp.u('60')), 'with the switch off it is saved as before');
rollback to savepoint off;

select is(move_to_trash('gym_workout', pg_temp.u('60')), 'not_found', 'a workout in the trash is not there to delete');
select is_empty($$ select 1 from private.unsaved_gym_workout_deletes $$, 'which leaves its restore open');
select is(move_to_trash('gym_workout', pg_temp.u('61')), 'not_found', 'a session is discarded before its first save');
insert into gym_workouts (id, user_id, title) values (pg_temp.u('61'), pg_temp.u('a1'), 'First save'), (pg_temp.u('61'), pg_temp.u('b2'), 'Not theirs')
  on conflict (id) do nothing;
select results_eq($$ select user_id from gym_workouts where id = pg_temp.u('61') $$, $$ values (pg_temp.u('b2')) $$, 'that save is not stored, and nobody else''s is held back');
delete from gym_workouts where id = pg_temp.u('61');
update private.unsaved_gym_workout_deletes set deleted_at = now() - interval '61 minutes';
insert into gym_workouts (id, user_id, title) values (pg_temp.u('61'), pg_temp.u('a1'), 'An hour on');
select ok(exists (select 1 from gym_workouts where id = pg_temp.u('61') and user_id = pg_temp.u('a1')), 'after an hour the id is free again');

select * from finish();
rollback;
