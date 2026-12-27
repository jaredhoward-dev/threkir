-- Pins save_imported_runs (20280706100000, decisions § 3448): a signed-in
-- runner's own imports are saved unless the account holds the run, or one near
-- it that the caller has not compared, and nothing a plain insert refuses gets
-- in.

begin;
select plan(32);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('6f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'runner@imports.local', '', now(), now()),
  ('6f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'other@imports.local', '', now(), now());
select tests.confirm_consent();
-- After the stamp, so this one never confirmed their age and the terms.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('6f000000-0000-4000-8000-0000000000c3', 'authenticated', 'authenticated', 'noconsent@imports.local', '', now(), now());

insert into runs (id, user_id, started_at, distance_m, duration_s, source, external_id) values
  ('6f000000-0000-4000-8000-000000000001', '6f000000-0000-4000-8000-0000000000a1', '2026-05-11 10:03:00+00', 5000, 1500, 'strava', 'strava:1'),
  ('6f000000-0000-4000-8000-000000000002', '6f000000-0000-4000-8000-0000000000a1', '2026-05-11 10:03:01+00', 5000, 1500, 'app', null),
  ('6f000000-0000-4000-8000-000000000003', '6f000000-0000-4000-8000-0000000000b2', '2026-05-11 10:00:00+00', 5000, 1500, 'app', 'garmin:theirs');

create function pg_temp.item(p_start text, p_more jsonb default '{}', p_seen text[] default '{}') returns jsonb language sql as $$
  select jsonb_build_object('seen', to_jsonb(p_seen), 'run', jsonb_build_object(
    'user_id', '6f000000-0000-4000-8000-0000000000a1', 'started_at', p_start,
    'distance_m', 5040, 'duration_s', 1490, 'source', 'garmin') || p_more);
$$;
grant execute on function pg_temp.item(text, jsonb, text[]) to authenticated;

select ok(not has_function_privilege('anon', 'public.save_imported_runs(jsonb, integer)', 'EXECUTE'),
  'a visitor may not call it');
select ok(has_function_privilege('authenticated', 'public.save_imported_runs(jsonb, integer)', 'EXECUTE'),
  'a signed-in runner may');
select ok(not has_function_privilege('mcp_connector', 'public.save_imported_runs(jsonb, integer)', 'EXECUTE'),
  'a connected app may not');
select ok(
  (select not prosecdef and proconfig = array['search_path=""']
     from pg_proc where oid = 'public.save_imported_runs(jsonb, integer)'::regprocedure),
  'it runs with the caller''s own rights and a fixed, empty search_path');
select ok(
  (select strpos(prosrc, '''mcp_log_manual_run:''') between 1 and strpos(prosrc, '''achievements:''')
      and strpos(prosrc, '''achievements:''') < strpos(prosrc, 'from public.runs r')
     from pg_proc where oid = 'public.save_imported_runs(jsonb, integer)'::regprocedure),
  'both of insert_strava_run''s locks are taken, in its order, before the runs are read');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"6f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';

select results_eq(
  $$ select run_index, outcome, id, distance_m, duration_s, source
       from save_imported_runs(jsonb_build_array(pg_temp.item('2026-05-11T10:00:00Z')), 180) $$,
  $$ values (0, 'near', '6f000000-0000-4000-8000-000000000001'::uuid, 5000::numeric, 1500, 'strava') $$,
  'the run at the edge of the window is named; one a second past it, and another runner''s, are not');
select is((select count(*)::int from runs), 2, 'and nothing was saved');

select results_eq(
  $$ select run_index, outcome
       from save_imported_runs(jsonb_build_array(
         pg_temp.item('2026-05-11T10:00:00Z'),
         pg_temp.item('2026-05-12T10:00:00Z', '{"id":"6f000000-0000-4000-8000-000000000011"}'),
         pg_temp.item('2026-05-12T10:01:00Z', '{"id":"6f000000-0000-4000-8000-000000000012"}'),
         pg_temp.item('2026-05-20T10:00:00Z', '{"external_id":"strava:1"}')), 180)
      order by run_index $$,
  $$ values (0, 'near'), (1, 'saved'), (2, 'saved'), (3, 'held') $$,
  'each run of a batch has its own answer, and two runs of one batch are not compared');
select is((select count(*)::int from runs where source = 'garmin'), 2, 'only the two saved ones are there');

select results_eq(
  $$ select outcome from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-05-11T10:00:00Z', '{"id":"6f000000-0000-4000-8000-000000000013"}',
                    array['6f000000-0000-4000-8000-000000000001'])), 180) $$,
  $$ values ('saved') $$,
  'once the caller has compared the near run, its own is saved');
select results_eq(
  $$ select activity_type, is_public, followers_only, is_dnf, created_at is not null, updated_at is not null
       from runs where id = '6f000000-0000-4000-8000-000000000013' $$,
  $$ values ('run', false, false, false, true, true) $$,
  'a column left out has the value a plain insert gives it');

select results_eq(
  $$ select outcome, id from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-05-12T10:00:00Z', '{"id":"6f000000-0000-4000-8000-000000000011"}')), 180) $$,
  $$ values ('held', '6f000000-0000-4000-8000-000000000011'::uuid) $$,
  'a run sent again after its answer was lost is held under its own id');
select results_eq(
  $$ select outcome from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-05-25T10:00:00Z', '{"external_id":"garmin:theirs"}')), 180) $$,
  $$ values ('saved') $$,
  'another runner''s external id is not the caller''s, and is not reported');

select results_eq(
  $$ select outcome from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-05-26T10:00:00Z', '{"id":"6f000000-0000-4000-8000-000000000014",
         "metadata":{"import_provenance":"strava","import_provenance_by":"server","strava_audience":"everyone"}}')), 180) $$,
  $$ values ('saved') $$, 'a run with server-only metadata is saved');
select ok(
  (select not (metadata ? 'import_provenance_by') and not (metadata ? 'strava_audience')
     from runs where id = '6f000000-0000-4000-8000-000000000014'),
  'without it: the caller is still a client');

select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z', '{"user_id":"6f000000-0000-4000-8000-0000000000b2"}')), 180) $$,
  '42501', 'new row violates row-level security policy for table "runs"',
  'a run for another account is refused');
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z') #- '{run,user_id}'), 180) $$,
  '42501', 'new row violates row-level security policy for table "runs"',
  'and so is one that names none');
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z', '{"safety_audience":true}')), 180) $$,
  '0A000', 'save_imported_runs has no column "safety_audience"', 'a column no importer sets is refused');
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z', '{"updated_at":"2020-01-01T00:00:00Z"}')), 180) $$,
  '0A000', 'save_imported_runs has no column "updated_at"', 'and so is the server''s own stamp');
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z'),
       pg_temp.item('2026-06-02T10:00:00Z', '{"duration_s":864001}')), 180) $$,
  '23514', null, 'a value a CHECK refuses is refused here');
select is((select count(*)::int from runs where started_at >= '2026-06-01'), 0,
  'with the whole call, so no run is saved without an answer');
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z', '{"track_url":"6f000000-0000-4000-8000-0000000000b2/x.json.gz"}')), 180) $$,
  '23514', null, 'a map in another runner''s folder is refused');
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(pg_temp.item('2026-06-01T10:00:00Z')), null) $$,
  '22023', 'p_tolerance_s must be between 0 and 3600', 'a missing window is refused, not taken for none');
select throws_ok(
  $$ select * from save_imported_runs(
       (select jsonb_agg(pg_temp.item('2026-06-01T10:00:00Z')) from generate_series(1, 201)), 180) $$,
  '22023', 'at most 200 runs at a time', 'a call is bounded');

select results_eq(
  $$ select id from save_imported_runs(jsonb_build_array(pg_temp.item('2026-05-11T10:03:02Z')), 180) $$,
  $$ values ('6f000000-0000-4000-8000-000000000002'::uuid), ('6f000000-0000-4000-8000-000000000001') $$,
  'the near runs come closest start first');
select results_eq(
  $$ select outcome from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-05-28T10:00:00Z', '{"external_id":""}')), 180) $$,
  $$ values ('saved') $$, 'an empty external id is saved');
select results_eq(
  $$ select outcome from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-05-29T10:00:00Z', '{"external_id":""}')), 180) $$,
  $$ values ('saved') $$, 'as none, so a second one is another run');
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z', '{"id":"6f000000-0000-4000-8000-000000000003"}')), 180) $$,
  '23505', null, 'another runner''s run id is refused, as by a plain insert');

set local "request.jwt.claims" = '{"sub":"6f000000-0000-4000-8000-0000000000c3","role":"authenticated"}';
select throws_ok(
  $$ select * from save_imported_runs(jsonb_build_array(
       pg_temp.item('2026-06-01T10:00:00Z', '{"user_id":"6f000000-0000-4000-8000-0000000000c3"}')), 180) $$,
  '42501', 'consent required: confirm age and terms before writing user data',
  'an account that has not confirmed its age and the terms saves nothing');

set local "request.jwt.claims" = '{"role":"authenticated"}';
select throws_ok(
  $$ select * from save_imported_runs('[]'::jsonb, 180) $$,
  '42501', 'Not authenticated', 'a caller with no account is refused');

-- A trigger that keeps no row (Recently deleted, a held activity) is answered
-- with none.
reset role;
create function pg_temp.keep_no_run() returns trigger language plpgsql as $$ begin return null; end; $$;
create trigger zz_keep_no_run before insert on runs for each row execute function pg_temp.keep_no_run();
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"6f000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(
  (select count(*)::int from save_imported_runs(jsonb_build_array(pg_temp.item('2026-06-03T10:00:00Z')), 180)),
  0, 'a run the database keeps no row for is answered with none');
select is((select count(*)::int from runs where started_at >= '2026-06-01'), 0, 'and is not there');
reset role;

select * from finish();
rollback;
