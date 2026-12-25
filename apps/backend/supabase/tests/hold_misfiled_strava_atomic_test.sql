-- Pins 20280528100000 (issue #1638, decisions § 3274): the hold keeps a row
-- only if its own delete removed it, so a run that went, or stopped being
-- misfiled, after the pick is neither held nor counted, and nothing can come
-- between the copy and the delete.
--
-- One session cannot race another. The triggers below stand in for the other
-- session at the two points where the function used to be open: after the
-- pick, and after the copy. What a second connection does at the same moment
-- rests on READ COMMITTED itself (a DELETE skips a row another transaction
-- deleted first and returns only the rows it removed), which this file does
-- not exercise.

begin;
select plan(27);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('6b000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'atomic@strava.local', '', now(), now());
insert into user_profiles (id, display_name) values
  ('6b000000-0000-0000-0000-0000000000a1', 'Atomic');
select tests.confirm_consent();
-- Only this runner's rows may decide the counts.
delete from runs where source = 'strava';

insert into gear (id, owner_id, kind, name) values
  ('6b000000-0000-0000-0000-0000000000b1', '6b000000-0000-0000-0000-0000000000a1', 'shoe', 'Pair');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  ('6b000000-0000-0000-0000-00000000f001', '6b000000-0000-0000-0000-0000000000a1', '2019-07-01 07:00+00', 3600, 30000, 'strava', 'strava:601',
   '{"imported_from":"strava","strava_activity_type":"Ride"}'),
  ('6b000000-0000-0000-0000-00000000f002', '6b000000-0000-0000-0000-0000000000a1', '2019-07-02 07:00+00', 3600, 31000, 'strava', 'strava:602',
   '{"imported_from":"strava","strava_activity_type":"Ride"}'),
  ('6b000000-0000-0000-0000-00000000f003', '6b000000-0000-0000-0000-0000000000a1', '2019-07-03 07:00+00', 3600, 0, 'strava', 'strava:603',
   '{"imported_from":"strava","strava_activity_type":"Yoga"}'),
  ('6b000000-0000-0000-0000-00000000f004', '6b000000-0000-0000-0000-0000000000a1', '2019-07-04 07:00+00', 1800, 1500, 'strava', 'strava:604',
   '{"imported_from":"strava","strava_activity_type":"Swim"}'),
  ('6b000000-0000-0000-0000-00000000f005', '6b000000-0000-0000-0000-0000000000a1', '2019-07-05 07:00+00', 3600, 32000, 'strava', 'strava:605',
   '{"imported_from":"strava","strava_activity_type":"Ride"}');
insert into run_gear values ('6b000000-0000-0000-0000-00000000f002', '6b000000-0000-0000-0000-0000000000b1');

create temp table atomic_before as
  select r.id, to_jsonb(r) as whole from runs r where r.user_id = '6b000000-0000-0000-0000-0000000000a1';

-- ── a dry run ─────────────────────────────────────────────────────────────

create temp table atomic_counted as select private.hold_misfiled_strava_activities() as r;
select is((select r ->> 'dry_run' from atomic_counted), 'true', 'it still counts by default');
select is((select r ->> 'activities' from atomic_counted), '5', 'three rides, a yoga session and a swim');
select is((select r ? 'held' or r ? 'remaining' from atomic_counted), false, 'a dry run reports nothing held');
select is(
  (select count(*)::int from runs r join atomic_before b on b.id = r.id where to_jsonb(r) = b.whole),
  5, 'and has written nothing to the runs');
select is((select count(*)::int from private.held_strava_activities), 0, 'nor to the held table');

-- ── a run its owner deletes after the pick ────────────────────────────────

-- The dry run above left the function's working table behind for this
-- transaction; a trigger on it runs after the pick and before the move.
create function pg_temp.owner_deletes_first() returns trigger language plpgsql as $$
begin
  delete from public.runs where id = '6b000000-0000-0000-0000-00000000f001';
  return null;
end;
$$;
create trigger owner_deletes_first after insert on pg_temp.misfiled_strava
  for each statement execute function pg_temp.owner_deletes_first();

create temp table atomic_first as select private.hold_misfiled_strava_activities(true, 2) as r;
drop trigger owner_deletes_first on pg_temp.misfiled_strava;

select is((select r ->> 'activities' from atomic_first), '5', 'the pick saw all five');
select is((select (r ->> 'held') || ':' || (r ->> 'remaining') from atomic_first), '1:4',
  'of its batch of two, only the run still there is held and counted');
select is(
  (select count(*)::int from private.held_strava_activities where run_id = '6b000000-0000-0000-0000-00000000f001'),
  0, 'the run its owner deleted first is not held');
select is(
  (select count(*)::int from runs where id = '6b000000-0000-0000-0000-00000000f001'),
  0, 'and stays deleted');
select is(
  (select array_agg(run_id order by run_id) from private.held_strava_activities),
  array['6b000000-0000-0000-0000-00000000f002']::uuid[], 'the held table is the one row that call removed');
select is(
  (select gear_ids from private.held_strava_activities where run_id = '6b000000-0000-0000-0000-00000000f002'),
  array['6b000000-0000-0000-0000-0000000000b1']::uuid[], 'held with its shoe, read before the delete cascades');
select is(
  (select run - 'updated_at' from private.held_strava_activities where run_id = '6b000000-0000-0000-0000-00000000f002'),
  (select whole - 'updated_at' from atomic_before where id = '6b000000-0000-0000-0000-00000000f002'),
  'and whole, as the row was');

-- ── a run that stops being misfiled after the pick ────────────────────────

create function pg_temp.owner_retypes_first() returns trigger language plpgsql as $$
begin
  update public.runs set metadata = metadata || '{"strava_activity_type":"Run"}'::jsonb
   where id = '6b000000-0000-0000-0000-00000000f003';
  return null;
end;
$$;
create trigger owner_retypes_first after insert on pg_temp.misfiled_strava
  for each statement execute function pg_temp.owner_retypes_first();

create temp table atomic_second as select private.hold_misfiled_strava_activities(true, 1) as r;
drop trigger owner_retypes_first on pg_temp.misfiled_strava;

select is((select (r ->> 'activities') || ':' || (r ->> 'held') || ':' || (r ->> 'remaining') from atomic_second), '3:0:3',
  'the one run in the batch is a run by the time of the move, so nothing is held');
select is(
  (select count(*)::int from runs where id = '6b000000-0000-0000-0000-00000000f003'),
  1, 'it is still in the history');
select is((select count(*)::int from private.held_strava_activities), 1, 'and the held table has not grown');

-- ── nothing comes between the copy and the delete ─────────────────────────

-- With the copy and the delete as two statements, this fired between them:
-- the swim was copied, then deleted here, and the function counted nothing
-- for a row it had held.
create function pg_temp.owner_deletes_after_copy() returns trigger language plpgsql as $$
begin
  delete from public.runs where id = '6b000000-0000-0000-0000-00000000f004';
  return null;
end;
$$;
create trigger owner_deletes_after_copy after insert on private.held_strava_activities
  for each statement execute function pg_temp.owner_deletes_after_copy();

create temp table atomic_third as select private.hold_misfiled_strava_activities(true, 1) as r;
drop trigger owner_deletes_after_copy on private.held_strava_activities;

select is((select (r ->> 'activities') || ':' || (r ->> 'held') || ':' || (r ->> 'remaining') from atomic_third), '2:1:1',
  'the swim is held and counted by the call that removed it');
select is(
  (select kind from private.held_strava_activities where run_id = '6b000000-0000-0000-0000-00000000f004'),
  'swim', 'held as a swim');
select is(
  (select count(*)::int from private.held_strava_activities),
  2, 'the held table grew by exactly the one row counted');

-- ── a second call, and a third ────────────────────────────────────────────

create temp table atomic_fourth as select private.hold_misfiled_strava_activities(true) as r;
select is((select (r ->> 'activities') || ':' || (r ->> 'held') || ':' || (r ->> 'remaining') from atomic_fourth), '1:1:0',
  'the next call takes the last ride and nothing remains');
create temp table atomic_fifth as select private.hold_misfiled_strava_activities(true) as r;
select is((select (r ->> 'activities') || ':' || (r ->> 'held') || ':' || (r ->> 'remaining') from atomic_fifth), '0:0:0',
  'a further call finds nothing and holds nothing twice');
select is(
  (select array_agg(run_id order by run_id) from private.held_strava_activities),
  array['6b000000-0000-0000-0000-00000000f002', '6b000000-0000-0000-0000-00000000f004',
        '6b000000-0000-0000-0000-00000000f005']::uuid[],
  'the held rows are the three the calls counted: 1 + 0 + 1 + 1 + 0');
select is(
  (select array_agg(id order by id) from runs where user_id = '6b000000-0000-0000-0000-0000000000a1'),
  array['6b000000-0000-0000-0000-00000000f003']::uuid[],
  'and of the five only the retyped run is left in the history');

-- ── the restore ───────────────────────────────────────────────────────────

select is(private.restore_held_strava_activities() ->> 'restored', '3', 'the three held come back');
select is(
  (select count(*)::int from runs where id = '6b000000-0000-0000-0000-00000000f001'),
  0, 'and the run its owner deleted does not');
select is(
  (select count(*)::int from run_gear where run_id = '6b000000-0000-0000-0000-00000000f002'),
  1, 'the ride has its shoe again');

select is(
  (select count(*)::int
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname = 'hold_misfiled_strava_activities'
      and p.prosecdef and p.pronargs = 2
      and exists (select 1 from unnest(p.proconfig) c where replace(c, ' ', '') = 'search_path=public,pg_catalog')),
  1, 'one hold function, a definer with its search path pinned');
select ok(
  not has_function_privilege('service_role', 'private.hold_misfiled_strava_activities(boolean, integer)', 'execute')
  and not has_function_privilege('authenticated', 'private.hold_misfiled_strava_activities(boolean, integer)', 'execute')
  and not has_function_privilege('anon', 'private.hold_misfiled_strava_activities(boolean, integer)', 'execute'),
  'still only an operator can run it');

select * from finish();
rollback;
