-- Pins 20280217140000 (issue #1638, decisions § 3018).

begin;
select plan(23);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('1e000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'owed@strava.local', '', now(), now());
insert into user_profiles (id, display_name) values ('1e000000-0000-0000-0000-0000000000a1', 'Owed');
select tests.confirm_consent();

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  ('1e000000-0000-0000-0000-00000000f001', '1e000000-0000-0000-0000-0000000000a1', '2026-01-01 07:00+00', 1800, 6000, 'strava', 'strava:1', '{"strava_track":"owed"}'),
  ('1e000000-0000-0000-0000-00000000f002', '1e000000-0000-0000-0000-0000000000a1', '2026-01-05 07:00+00', 1800, 6000, 'strava', 'strava:2', '{"strava_id":"2"}'),
  ('1e000000-0000-0000-0000-00000000f003', '1e000000-0000-0000-0000-0000000000a1', '2026-01-04 07:00+00', 1800, 6000, 'strava', 'strava:3', '{"strava_track":"none"}'),
  ('1e000000-0000-0000-0000-00000000f004', '1e000000-0000-0000-0000-0000000000a1', '2026-01-03 07:00+00', 1800, 6000, 'strava', 'strava:4', '{"import_provenance":"manual"}'),
  ('1e000000-0000-0000-0000-00000000f005', '1e000000-0000-0000-0000-0000000000a1', '2026-01-02 07:00+00', 60, 150, 'strava', 'strava:5', '{}'),
  ('1e000000-0000-0000-0000-00000000f006', '1e000000-0000-0000-0000-0000000000a1', '2026-01-06 07:00+00', 1800, 6000, 'app', null, '{}');

select is((select string_agg(strava_id || ':' || marked, ',' order by marked desc) from strava_tracks_owed('1e000000-0000-0000-0000-0000000000a1')),
  '1:true,2:false',
  'the marked run is owed, and so is an older Strava run nobody marked; a manual, short, settled or other-source run is not');
select is((select strava_id from strava_tracks_owed('1e000000-0000-0000-0000-0000000000a1', 1)), '1',
  'marked runs come first');

select ok(settle_strava_track('1e000000-0000-0000-0000-00000000f001',
  '1e000000-0000-0000-0000-0000000000a1/1e000000-0000-0000-0000-00000000f001.json.gz', '{"fastest_5k_s": 1400}'),
  'a stored track settles the run');
select is((select metadata ->> 'strava_track' from runs where id = '1e000000-0000-0000-0000-00000000f001'), 'stored',
  'a run no server import brought says its track is Strava''s own (decisions § 3764)');
select is((select count(*)::int from strava_tracks_owed('1e000000-0000-0000-0000-0000000000a1') where marked), 0, 'and is no longer owed one');
select is((select fastest_5k_s from runs where id = '1e000000-0000-0000-0000-00000000f001'), 1400, 'the best inside it is stored');
select is((select best_time_s from personal_records where user_id = '1e000000-0000-0000-0000-0000000000a1' and distance = '5k'), 1400,
  'and reaches the personal best');
select is((select count(*)::int from jobs where kind in ('map_match', 'segment_match') and payload ->> 'run_id' = '1e000000-0000-0000-0000-00000000f001'), 2,
  'and the run is queued for matching and scoring');
select ok(settle_strava_track('1e000000-0000-0000-0000-00000000f002', null), 'a run Strava has no track for');
select is((select metadata ->> 'strava_track' from runs where id = '1e000000-0000-0000-0000-00000000f002'), 'none', 'is marked so it is not asked for again');
select is((select metadata ->> 'strava_id' from runs where id = '1e000000-0000-0000-0000-00000000f002'), '2', 'with the rest of its metadata kept');
select is((select count(*)::int from strava_tracks_owed('1e000000-0000-0000-0000-0000000000a1')), 0, 'and nothing is owed any more');
select is(settle_strava_track('1e000000-0000-0000-0000-00000000f006', null), false, 'a run from this app is never touched');

-- Shoes.
insert into gear (id, owner_id, kind, name) values
  ('1e000000-0000-0000-0000-0000000000b1', '1e000000-0000-0000-0000-0000000000a1', 'shoe', 'Old Faithful');
select is(link_strava_gear('1e000000-0000-0000-0000-00000000f001', 'g10'), false, 'an unknown shoe asks for its name');
select is(link_strava_gear('1e000000-0000-0000-0000-00000000f001', 'g10', ' old faithful ', 'Brand', 'One'), true, 'with one it links');
select is((select gear_id from run_gear where run_id = '1e000000-0000-0000-0000-00000000f001'), '1e000000-0000-0000-0000-0000000000b1'::uuid,
  'to the pair the runner had already entered');
select is(link_strava_gear('1e000000-0000-0000-0000-00000000f002', 'g10'), true, 'a known shoe needs no name');
select is((select total_distance_m from gear_with_distance where id = '1e000000-0000-0000-0000-0000000000b1'), 12000::bigint,
  'and both runs count on that pair once');
select is(link_strava_gear('1e000000-0000-0000-0000-00000000f003', 'g11', 'New Pair', null, null, true), true, 'a new shoe is added');
select is((select (retired_at is not null) from gear where strava_gear_id = 'g11'), true, 'retired when Strava says so');
select is(link_strava_gear('1e000000-0000-0000-0000-00000000f003', 'g12', 'Third Pair'), true, 'a run that has a shoe keeps it');
select is((select count(*)::int from gear where owner_id = '1e000000-0000-0000-0000-0000000000a1'), 2, 'and no third pair is made');
select ok(
  not has_function_privilege('authenticated', 'public.settle_strava_track(uuid, text, jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'public.strava_tracks_owed(uuid, integer)', 'execute')
  and not has_function_privilege('authenticated', 'public.link_strava_gear(uuid, text, text, text, text, boolean)', 'execute')
  and has_function_privilege('service_role', 'public.settle_strava_track(uuid, text, jsonb)', 'execute')
  and has_function_privilege('service_role', 'public.strava_tracks_owed(uuid, integer)', 'execute')
  and has_function_privilege('service_role', 'public.link_strava_gear(uuid, text, text, text, text, boolean)', 'execute'),
  'all three are for the importers only');

select * from finish();
rollback;
