-- Pins insert_strava_run (20280704100000, decisions § 3439): it inserts only
-- when every run near the new one has been compared by the caller, names the
-- others, and holds the runner's lock while it does. Whether a named run is a
-- copy is the caller's to say, so nothing here is about distance.

begin;
select plan(19);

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

select ok(not has_function_privilege('anon', 'public.insert_strava_run(jsonb, integer, uuid[])', 'EXECUTE'),
  'a visitor may not call it');
select ok(not has_function_privilege('authenticated', 'public.insert_strava_run(jsonb, integer, uuid[])', 'EXECUTE'),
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
     from pg_proc where oid = 'public.insert_strava_run(jsonb, integer, uuid[])'::regprocedure),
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

select * from finish();
rollback;
