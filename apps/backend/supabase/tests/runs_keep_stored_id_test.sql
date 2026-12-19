-- Pins 20280217120000 (issue #1638, decisions § 3018): the phone's upsert of an
-- activity the web already imported neither fails nor touches the stored run.

begin;
select plan(8);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('1c000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'ids@runs.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('1c000000-0000-0000-0000-0000000000a1', 'Ids');
select tests.confirm_consent();

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, elevation_gain_m, metadata) values
  ('1c000000-0000-0000-0000-00000000f001', '1c000000-0000-0000-0000-0000000000a1',
   '2019-05-04 07:00+00', 3600, 12000, 'strava', 'strava:1', 180, '{"strava_id":"1","title":"Web copy"}'),
  ('1c000000-0000-0000-0000-00000000f002', '1c000000-0000-0000-0000-0000000000a1',
   '2019-05-05 07:00+00', 3600, 12000, 'strava', 'strava:2', 180, '{"strava_id":"2","title":"Web copy"}');
-- f002 has a track, so a matched-track row references it.
update runs set track_url = user_id || '/' || id || '.json.gz'
 where id = '1c000000-0000-0000-0000-00000000f002';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"1c000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

-- What PostgREST builds for the phone's batch upsert.
select lives_ok(
  $$ insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, track_url, metadata)
     values
       ('1c000000-0000-0000-0000-00000000e001', '1c000000-0000-0000-0000-0000000000a1',
        '2019-05-04 07:00+00', 4200, 12000, 'strava', 'strava:1', null, '{"title":"Phone copy"}'),
       ('1c000000-0000-0000-0000-00000000e002', '1c000000-0000-0000-0000-0000000000a1',
        '2019-05-05 07:00+00', 4200, 12000, 'strava', 'strava:2',
        '1c000000-0000-0000-0000-0000000000a1/1c000000-0000-0000-0000-00000000e002.json.gz', '{"title":"Phone copy"}')
     on conflict (user_id, external_id) do update
       set id = excluded.id, duration_s = excluded.duration_s, track_url = excluded.track_url,
           metadata = excluded.metadata $$,
  'the phone''s upsert of runs the web imported succeeds');

select is((select array_agg(id order by id) from runs where user_id = '1c000000-0000-0000-0000-0000000000a1'),
  array['1c000000-0000-0000-0000-00000000f001', '1c000000-0000-0000-0000-00000000f002']::uuid[],
  'both runs keep the id they were stored under, and there is no second copy');
select is((select metadata ->> 'strava_id' from runs where external_id = 'strava:1'), '1',
  'the stored metadata is kept');
select is((select duration_s from runs where external_id = 'strava:1'), 3600,
  'and so are its figures');
select is((select track_url from runs where external_id = 'strava:2'),
  '1c000000-0000-0000-0000-0000000000a1/1c000000-0000-0000-0000-00000000f002.json.gz',
  'the track still points at the stored run''s own file');
select is((select elevation_gain_m from runs where external_id = 'strava:2'), 180::numeric,
  'and the climb stays');

select lives_ok(
  $$ insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata)
     values ('1c000000-0000-0000-0000-00000000f001', '1c000000-0000-0000-0000-0000000000a1',
             '2019-05-04 07:00+00', 3700, 12000, 'strava', 'strava:1', '{"strava_id":"1","title":"Edited"}')
     on conflict (user_id, external_id) do update
       set id = excluded.id, duration_s = excluded.duration_s, metadata = excluded.metadata $$,
  'a push under the stored id');
select is((select metadata ->> 'title' from runs where external_id = 'strava:1'), 'Edited',
  'still updates the run');

reset role;
select * from finish();
rollback;
