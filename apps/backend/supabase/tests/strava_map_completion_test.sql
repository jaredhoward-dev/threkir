-- Pins 20280905100000 and 20280905110000 (decisions § 3764): when a short map
-- may be completed.

begin;
select plan(22);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('1f000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'short@strava.local', '', now(), now()),
  ('1f000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'other@strava.local', '', now(), now());
insert into user_profiles (id, display_name) values
  ('1f000000-0000-0000-0000-0000000000a1', 'Short'),
  ('1f000000-0000-0000-0000-0000000000a2', 'Other');
select tests.confirm_consent();

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata, track_url, created_at)
select ('1f000000-0000-0000-0000-00000000f00' || n)::uuid, '1f000000-0000-0000-0000-0000000000a1',
       '2026-01-01 07:00+00'::timestamptz + n * interval '1 day', 1800, 6000, source, external_id, metadata::jsonb,
       '1f000000-0000-0000-0000-0000000000a1/1f000000-0000-0000-0000-00000000f00' || n || '.json.gz',
       '2026-02-01 09:00+00'
  from (values
    (1, 'strava', 'strava:901', '{}'),
    (2, 'strava', 'strava:902', '{}'),
    (3, 'strava', 'strava:903', '{}'),
    (4, 'strava', 'strava:904', '{"import_provenance":"recorded"}'),
    (5, 'app', null, '{}'),
    (6, 'strava', 'strava:906', '{}')
  ) v(n, source, external_id, metadata);
update runs set track_url = null where id = '1f000000-0000-0000-0000-00000000f006';

insert into storage.objects (bucket_id, name, owner, owner_id, created_at, updated_at)
select 'runs', '1f000000-0000-0000-0000-0000000000a1/1f000000-0000-0000-0000-00000000f00' || n || '.json.gz',
       owner::uuid, owner, at::timestamptz, at::timestamptz
  from (values
    (1, '1f000000-0000-0000-0000-0000000000a1', '2026-02-01 09:00:05+00'),
    (2, null, '2026-02-01 09:00:05+00'),
    (3, '1f000000-0000-0000-0000-0000000000a1', '2026-02-01 09:20+00'),
    (4, '1f000000-0000-0000-0000-0000000000a1', '2026-02-01 09:00:05+00'),
    (5, '1f000000-0000-0000-0000-0000000000a1', '2026-02-01 09:00:05+00'),
    (6, '1f000000-0000-0000-0000-0000000000a1', '2026-02-01 09:00:05+00')
  ) v(n, owner, at);

set local role authenticated;
set local request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), 'allowed', 'a map the runner uploaded with the run');
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f002'), 'unclear', 'a file the sync stored has no owner');
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f003'), 'unclear', 'a file written again after the run was added');
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f004'), 'unclear', 'a run from the Strava link');
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f005'), 'unclear', 'a run from elsewhere');
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f006'), 'unclear', 'a run without a map');

update runs set is_public = true where id = '1f000000-0000-0000-0000-00000000f001';
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), 'shared', 'a public run');
update runs set is_public = false, followers_only = true where id = '1f000000-0000-0000-0000-00000000f001';
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), 'shared', 'a run followers see');
update runs set followers_only = false where id = '1f000000-0000-0000-0000-00000000f001';
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), 'allowed', 'a run made private again');

reset role;
update private.feature_flags set enabled = false where name in ('audience_sharing', 'coach_run_map');
insert into run_shares (run_id, owner_id, recipient_id)
values ('1f000000-0000-0000-0000-00000000f001', '1f000000-0000-0000-0000-0000000000a1', '1f000000-0000-0000-0000-0000000000a2');
set local role authenticated;
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), 'shared', 'a private run shared with one person, even while sharing is off');
reset role;
delete from run_shares where run_id = '1f000000-0000-0000-0000-00000000f001';
set local role authenticated;
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), 'allowed', 'and no longer once that person is taken off');

reset role;
insert into coach_athletes (coach_id, athlete_id, status, invite_token)
values ('1f000000-0000-0000-0000-0000000000a2', '1f000000-0000-0000-0000-0000000000a1', 'active', 'short-map-coach');
set local role authenticated;
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), 'shared', 'a run of a coached runner, even while coaches get no map');
set local request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f001'), null, 'someone else is told nothing');

reset role;
delete from coach_athletes where athlete_id = '1f000000-0000-0000-0000-0000000000a1';
set local request.jwt.claims = '';
select ok(settle_strava_track('1f000000-0000-0000-0000-00000000f006',
  '1f000000-0000-0000-0000-0000000000a1/1f000000-0000-0000-0000-00000000f006.json.gz'), 'a sync gives the archive run its track');
select is((select metadata ->> 'strava_track' from runs where id = '1f000000-0000-0000-0000-00000000f006'), 'stored', 'and says so');
select ok(settle_strava_track('1f000000-0000-0000-0000-00000000f004',
  '1f000000-0000-0000-0000-0000000000a1/1f000000-0000-0000-0000-00000000f004.json.gz'), 'and so does a run the server brought');
set local role authenticated;
set local request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
update runs set metadata = '{"title":"Mine"}' where id = '1f000000-0000-0000-0000-00000000f006';
select is((select metadata from runs where id = '1f000000-0000-0000-0000-00000000f006'),
  '{"title":"Mine","strava_track":"stored"}'::jsonb, 'a client that saves an older bag cannot drop it');
select is(strava_map_completion('1f000000-0000-0000-0000-00000000f006'), 'unclear', 'which refuses the run, whoever owns the file');

reset role;
select ok(
  not has_function_privilege('anon', 'public.strava_map_completion(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.strava_map_completion(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.settle_strava_track(uuid, text, jsonb)', 'execute'),
  'only a signed-in runner may ask');

-- A new way to read a run's map needs a clause in strava_map_completion.
select set_eq(
  $$select c.relname::text from pg_class c
     where c.relkind in ('v', 'm') and c.relnamespace = 'public'::regnamespace
       and has_table_privilege('authenticated', c.oid, 'select')
       and pg_get_viewdef(c.oid) ~ '\mruns r\M'
       and not coalesce(c.reloptions, '{}') && array['security_invoker=true', 'security_invoker=on']$$,
  array['public_runs', 'shared_runs', 'coached_runs'],
  'the views that show a run to somebody else are the three the gate knows');
select is_empty(
  $$select policyname from pg_policies
     where schemaname = 'storage' and tablename = 'objects' and permissive = 'PERMISSIVE'
       and cmd in ('SELECT', 'ALL') and coalesce(qual, '') ~ '''runs'''
       and qual !~ 'foldername\(name\)\)\[1\] = \(\( SELECT auth\.uid\(\)'$$,
  'only the owner reads the stored file itself');
select is_empty(
  $$select p.oid::regprocedure::text from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.prosecdef
       and p.prorettype <> 'trigger'::regtype
       and p.prosrc ~ 'track_url'
       and has_function_privilege('authenticated', p.oid, 'execute')
       and p.prosrc !~ 'auth\.uid\(\)'$$,
  'no function a client can call reads the track of a run without asking who is calling');

select * from finish();
rollback;
