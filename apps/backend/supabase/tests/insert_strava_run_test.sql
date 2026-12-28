-- Pins insert_strava_run (20280704100000, decisions § 3439): it inserts only
-- when every run near the new one has been compared by the caller, names the
-- others, and holds the runner's lock while it does. Whether a named run is a
-- copy is the caller's to say, so nothing here is about distance. Runs in
-- Recently deleted are named to a caller that asks (20280714100000, § 3484).

begin;
select plan(30);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('6e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'runner@insert.local', '', now(), now()),
  ('6e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'other@insert.local', '', now(), now());
select tests.confirm_consent();

insert into runs (id, user_id, started_at, distance_m, duration_s, source, external_id) values
  ('6e000000-0000-4000-8000-000000000001', '6e000000-0000-4000-8000-0000000000a1', '2026-05-11 10:03:00+00', 5000, 1500, 'garmin', 'garmin:1'),
  ('6e000000-0000-4000-8000-000000000002', '6e000000-0000-4000-8000-0000000000a1', '2026-05-11 10:03:01+00', 5000, 1500, 'app', null),
  ('6e000000-0000-4000-8000-000000000003', '6e000000-0000-4000-8000-0000000000b2', '2026-05-11 10:00:00+00', 5000, 1500, 'app', null);

create function pg_temp.strava_run(p_id text, p_start text) returns jsonb language sql as $$
  select jsonb_build_object(
    'user_id', '6e000000-0000-4000-8000-0000000000a1', 'started_at', p_start,
    'distance_m', 5040, 'duration_s', 1490, 'source', 'strava', 'activity_type', 'hike',
    'is_public', false, 'followers_only', false, 'external_id', 'strava:' || p_id,
    'elevation_gain_m', 12, 'metadata', jsonb_build_object('strava_id', p_id, 'import_provenance', 'manual'));
$$;
grant execute on function pg_temp.strava_run(text, text) to service_role;

select ok(not has_function_privilege('anon', 'public.insert_strava_run(jsonb, integer, uuid[], boolean)', 'EXECUTE'),
  'a visitor may not call it');
select ok(not has_function_privilege('authenticated', 'public.insert_strava_run(jsonb, integer, uuid[], boolean)', 'EXECUTE'),
  'nor may a signed-in account');

set local role service_role;

select results_eq(
  $$ select id, inserted, distance_m, duration_s, source
       from insert_strava_run(pg_temp.strava_run('55', '2026-05-11T10:00:00Z'), 180) $$,
  $$ values ('6e000000-0000-4000-8000-000000000001'::uuid, false, 5000::numeric, 1500, 'garmin') $$,
  'the run at the edge of the window is named; one a second past it, and another runner''s, are not');
select is((select count(*)::int from runs where external_id = 'strava:55'), 0, 'and nothing was inserted');
select is(
  (select count(*)::int from pg_locks
    where locktype = 'advisory' and pid = pg_backend_pid() and granted
      and ((classid::bigint << 32) | objid::bigint)
          = hashtextextended('mcp_log_manual_run:' || '6e000000-0000-4000-8000-0000000000a1', 0)),
  1, 'the runner''s lock is held, the one a hand-logged run takes');
select is(
  (select count(*)::int from pg_locks
    where locktype = 'advisory' and pid = pg_backend_pid() and granted
      and objid::bigint = (hashtext('achievements:' || '6e000000-0000-4000-8000-0000000000a1')::bigint & 4294967295)
      and objsubid = 1),
  1, 'and the one every write to runs holds, though nothing was inserted');
select ok(
  (select strpos(prosrc, '''achievements:''') between 1 and strpos(prosrc, 'from public.runs r')
     from pg_proc where oid = 'public.insert_strava_run(jsonb, integer, uuid[], boolean)'::regprocedure),
  'both locks are taken before the runs are read');

select results_eq(
  $$ select inserted, source
       from insert_strava_run(pg_temp.strava_run('55', '2026-05-11T10:00:00Z'), 180,
                              array['6e000000-0000-4000-8000-000000000001']::uuid[]) $$,
  $$ values (true, 'strava') $$,
  'once the caller has compared it, the run is inserted');
select results_eq(
  $$ select user_id, started_at, distance_m::numeric, duration_s, activity_type, is_public, followers_only,
            elevation_gain_m::numeric, metadata ->> 'strava_id'
       from runs where external_id = 'strava:55' $$,
  $$ values ('6e000000-0000-4000-8000-0000000000a1'::uuid, '2026-05-11 10:00:00+00'::timestamptz, 5040::numeric, 1490,
             'hike', false, false, 12::numeric, '55') $$,
  'with every column the importers send');
select is((select metadata ->> 'import_provenance_by' from runs where external_id = 'strava:55'), 'server',
  'and it counts as a server write');

select results_eq(
  $$ select inserted, source
       from insert_strava_run(pg_temp.strava_run('56', '2026-05-11T10:00:20Z'), 180,
                              array['6e000000-0000-4000-8000-000000000001',
                                    '6e000000-0000-4000-8000-000000000002']::uuid[]) $$,
  $$ values (false, 'strava') $$,
  'the other upload, whose caller read before the first was saved, is told of it');
select is((select count(*)::int from runs where external_id = 'strava:56'), 0, 'and is not saved');

select is(
  (select count(*)::int from insert_strava_run(pg_temp.strava_run('57', '2026-05-11T10:00:00Z'), 180, null)
    where not inserted),
  2, 'no list at all means nothing was compared');
select throws_ok(
  $$ select * from insert_strava_run(pg_temp.strava_run('57', '2026-05-12T10:00:00Z'), null) $$,
  '22023', 'p_tolerance_s is required', 'a missing window is refused, not taken for none');
select throws_ok(
  $$ select * from insert_strava_run(pg_temp.strava_run('57', '2026-05-12T10:00:00Z') || '{"route_id":null}', 180) $$,
  '22023', 'insert_strava_run has no column "route_id"', 'a column it would drop is refused');
select throws_ok(
  $$ select * from insert_strava_run(pg_temp.strava_run('57', '2026-05-12T10:00:00Z') - 'user_id', 180) $$,
  '22023', 'user_id and started_at are required', 'a run with no owner takes no lock, so it is refused');
select throws_ok(
  $$ select * from insert_strava_run(pg_temp.strava_run('55', '2026-05-12T10:00:00Z'), 180) $$,
  '23505', null, 'an activity already here is still the unique index''s to refuse');

-- Recently deleted and held activities skip the insert in a trigger; any
-- trigger that does is the same to the caller.
reset role;
create function pg_temp.keep_no_run() returns trigger language plpgsql as $$ begin return null; end; $$;
create trigger zz_keep_no_run before insert on runs for each row execute function pg_temp.keep_no_run();
set local role service_role;
select is(
  (select count(*)::int from insert_strava_run(pg_temp.strava_run('58', '2026-05-12T10:00:00Z'), 180)),
  0, 'a run the database keeps no row for is answered with none');
select is((select count(*)::int from runs where external_id = 'strava:58'), 0, 'and is not there');
reset role;

-- Runs in Recently deleted.
drop trigger zz_keep_no_run on runs;
insert into private.feature_flags (name, enabled) values ('recently_deleted', true), ('recently_deleted_runs', true)
  on conflict (name) do update set enabled = true;
insert into runs (id, user_id, started_at, distance_m, duration_s, source, external_id, metadata) values
  ('6e000000-0000-4000-8000-000000000011', '6e000000-0000-4000-8000-0000000000a1', '2026-06-01 10:00:05+00', 5010.5, 1500, 'app', null, '{}'),
  ('6e000000-0000-4000-8000-000000000012', '6e000000-0000-4000-8000-0000000000a1', '2026-06-01 10:03:01+00', 5000, 1500, 'app', null, '{}'),
  ('6e000000-0000-4000-8000-000000000013', '6e000000-0000-4000-8000-0000000000b2', '2026-06-01 10:00:00+00', 5000, 1500, 'app', null, '{}'),
  ('6e000000-0000-4000-8000-000000000014', '6e000000-0000-4000-8000-0000000000a1', '2026-06-03 10:00:00+00', 5000, 1500, 'strava', 'strava:70', '{"import_provenance": "recorded"}');
do $$ begin
  perform private.put_in_trash('6e000000-0000-4000-8000-0000000000a1', 'run', '6e000000-0000-4000-8000-000000000011');
  perform private.put_in_trash('6e000000-0000-4000-8000-0000000000a1', 'run', '6e000000-0000-4000-8000-000000000012');
  perform private.put_in_trash('6e000000-0000-4000-8000-0000000000b2', 'run', '6e000000-0000-4000-8000-000000000013');
  perform private.put_in_trash('6e000000-0000-4000-8000-0000000000a1', 'run', '6e000000-0000-4000-8000-000000000014');
end $$;
select ok(not has_function_privilege('anon', 'private.deleted_runs_near(uuid, timestamptz, integer)', 'EXECUTE')
      and not has_function_privilege('authenticated', 'private.deleted_runs_near(uuid, timestamptz, integer)', 'EXECUTE'),
  'nobody signed in or out may read the deleted runs near a start');

create function pg_temp.asked(p_id text, p_start text, p_seen uuid[] default '{}') returns table (id uuid, inserted boolean, deleted boolean)
language sql as $$
  select r.id, r.inserted, r.deleted from public.insert_strava_run(pg_temp.strava_run(p_id, p_start), 180, p_seen, true) r;
$$;
grant execute on function pg_temp.asked(text, text, uuid[]) to service_role;

set local role service_role;
select results_eq(
  $$ select id, inserted, distance_m, duration_s, source, deleted
       from insert_strava_run(pg_temp.strava_run('60', '2026-06-01T10:00:00Z'), 180, '{}', true) $$,
  $$ values ('6e000000-0000-4000-8000-000000000011'::uuid, false, 5010.5::numeric, 1500, 'app', true) $$,
  'a deleted run in the window is named and marked; one past it, and another runner''s, are not');
select is((select count(*)::int from runs where external_id = 'strava:60'), 0, 'and nothing was inserted beside a deleted run');
savepoint before_insert;
select results_eq(
  $$ select inserted, deleted from pg_temp.asked('60', '2026-06-01T10:00:00Z', array['6e000000-0000-4000-8000-000000000011']::uuid[]) $$,
  $$ values (true, false) $$, 'once it has been compared, the run is inserted');
rollback to savepoint before_insert;
select results_eq(
  $$ select inserted, deleted from insert_strava_run(pg_temp.strava_run('60', '2026-06-01T10:00:00Z'), 180) $$,
  $$ values (true, false) $$, 'a worker that does not ask for deleted runs is answered as before');
rollback to savepoint before_insert;
select is_empty(
  $$ select * from pg_temp.asked('70', '2026-06-03T10:00:00Z', array['6e000000-0000-4000-8000-000000000014']::uuid[]) $$,
  'the deleted activity itself is still not kept, whatever was compared');

reset role;
update private.feature_flags set enabled = false, testers = false where name = 'recently_deleted';
set local role service_role;
select results_eq($$ select inserted from pg_temp.asked('60', '2026-06-01T10:00:00Z') $$, $$ values (true) $$,
  'with Recently deleted off, a run the runner cannot see there stops nothing');
rollback to savepoint before_insert;

reset role;
update public.deleted_items set deleted_at = now() - interval '29 days' where item_id = '6e000000-0000-4000-8000-000000000011';
set local role service_role;
select results_eq($$ select inserted from pg_temp.asked('60', '2026-06-01T10:00:00Z') $$, $$ values (true) $$,
  'nor does one past its 28 days');
rollback to savepoint before_insert;

-- Deleted on Strava, then uploaded there again under a new id.
select results_eq($$ select id, deleted from pg_temp.asked('71', '2026-06-03T10:00:00Z') $$,
  $$ values ('6e000000-0000-4000-8000-000000000014'::uuid, true) $$, 'a Strava run the runner deleted here is named to its other upload');
reset role;
update private.followed_strava_activities
   set deleted_on_strava_at = now(), erase_after = now() + interval '46 hours'
 where user_id = '6e000000-0000-4000-8000-0000000000a1' and activity_id = 70;
set local role service_role;
select results_eq($$ select inserted from pg_temp.asked('71', '2026-06-03T10:00:00Z') $$, $$ values (true) $$,
  'one that went because Strava deleted it is not, so the new upload is saved');
rollback to savepoint before_insert;
reset role;

select set_config('request.jwt.claims', '{"sub": "6e000000-0000-4000-8000-0000000000a1", "role": "authenticated"}', true);
do $$ begin perform public.restore_deleted_item('run', '6e000000-0000-4000-8000-000000000011'); end $$;
select set_config('request.jwt.claims', '', true);
set local role service_role;
select results_eq($$ select id, deleted from pg_temp.asked('60', '2026-06-01T10:00:00Z') $$,
  $$ values ('6e000000-0000-4000-8000-000000000011'::uuid, false) $$, 'restored, it is named as a run the runner holds');
reset role;

select * from finish();
rollback;
