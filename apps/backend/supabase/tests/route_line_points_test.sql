-- Routes store only the line's points (20280215110000, 20280215110100): every
-- `routes.waypoints` entry is {lat, lng} plus an optional ele, whoever writes
-- the row, and clip_route_for_viewer serves a non-owner the same shape.

begin;

select plan(27);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('11e90000-0000-0000-0000-00000000000a', 'authenticated', 'authenticated', 'owner@line.local', '', now(), now()),
  ('11e90000-0000-0000-0000-00000000000b', 'authenticated', 'authenticated', 'member@line.local', '', now(), now());

select tests.confirm_consent();

insert into user_settings (user_id, prefs)
values ('11e90000-0000-0000-0000-00000000000a',
        '{"privacy_zones":[{"lat":47.37,"lng":8.54,"radius_m":150}]}')
on conflict (user_id) do update set prefs = excluded.prefs;

insert into clubs (id, owner_id, name, slug, is_public)
values ('11e91111-0000-0000-0000-000000000001', '11e90000-0000-0000-0000-00000000000a', 'Line club', 'line-club-pgtap', true);
insert into club_members (club_id, user_id, role, status)
values ('11e91111-0000-0000-0000-000000000001', '11e90000-0000-0000-0000-00000000000b', 'member', 'active')
on conflict do nothing;

-- ── the helper ──────────────────────────────────────────────────────────────

select is(
  private.route_line_points('[{"lat":1.50,"lng":2,"ele":3.25},{"lat":1.6,"lng":2.1},{"lat":1.7,"lng":2.2,"ele":null}]')::text,
  '[{"ele": 3.25, "lat": 1.50, "lng": 2}, {"lat": 1.6, "lng": 2.1}, {"ele": null, "lat": 1.7, "lng": 2.2}]',
  'a line already in the stored shape comes back value for value'
);
select is(
  private.route_line_points('[{"lat":1,"lng":2,"ele":3,"ts":"2030-01-01T00:00:00Z","bpm":150,"distM":10,"baroEle":4,"extra":{"a":1}}]'),
  '[{"lat":1,"lng":2,"ele":3}]'::jsonb,
  'only lat, lng and ele are kept'
);
select is(
  private.route_line_points('[{"lat":1,"lng":2,"ele":"high"},{"lat":3,"lng":4,"ele":{"a":1}}]'),
  '[{"lat":1,"lng":2},{"lat":3,"lng":4}]'::jsonb,
  'an ele that is not a number is not kept'
);
select is(
  private.route_line_points('[{"lat":1,"lng":2},null,"x",7,[1,2,3],{"lat":1},{"lat":null,"lng":2},{"lat":{"a":1},"lng":2},{"lat":3,"lng":4,"offTrack":true},{"lat":5,"lng":6,"offTrack":false}]'),
  '[{"lat":1,"lng":2},{"lat":5,"lng":6}]'::jsonb,
  'an entry with no position, or flagged offTrack, is not on the line'
);
select is(private.route_line_points('[]'), '[]'::jsonb, 'an empty line stays empty');
select is(private.route_line_points(null), null, 'null stays null');
select is(private.route_line_points('{"lat":1}'), '{"lat":1}'::jsonb, 'a value that is not an array is left for the caller to refuse');
select is(private.route_line_points('null'), 'null'::jsonb, 'a JSON null is left for the caller to refuse');
select is(
  (select jsonb_array_length(private.route_line_points(jsonb_agg(jsonb_build_object('lat', i / 1e6, 'lng', i / 1e6, 'bpm', 1) order by i)))
     from generate_series(1, 60000) i),
  60000,
  'a long line keeps every point'
);
select is(
  (select bool_or(has_function_privilege(r, f, 'execute'))
     from unnest(array['anon', 'authenticated']) r,
          unnest(array['private.route_line_points(jsonb)', 'private.routes_canonical_waypoints()']) f),
  false,
  'clients cannot call the helper or the trigger function'
);

-- ── writes ──────────────────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"11e90000-0000-0000-0000-00000000000a","role":"authenticated"}';

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values ('11e92222-0000-0000-0000-000000000001', '11e90000-0000-0000-0000-00000000000a', 'Line one',
        '[{"lat":47.37,"lng":8.5400,"ele":410,"ts":"2030-01-01T00:00:00Z","bpm":120},
          {"lat":47.37,"lng":8.5550,"ele":411,"ts":"2030-01-01T00:05:00Z","bpm":140},
          {"lat":47.37,"lng":8.5600,"ele":412,"ts":"2030-01-01T00:07:00Z","bpm":150}]', 1510, true);
select is(
  (select waypoints from routes where id = '11e92222-0000-0000-0000-000000000001'),
  '[{"lat":47.37,"lng":8.5400,"ele":410},{"lat":47.37,"lng":8.5550,"ele":411},{"lat":47.37,"lng":8.5600,"ele":412}]'::jsonb,
  'an insert stores only the line''s points'
);
select is(
  (select st_npoints(geom::geometry) from routes where id = '11e92222-0000-0000-0000-000000000001'), 3,
  'geom is still derived from every point of the line'
);

update routes set waypoints = '[{"lat":47.37,"lng":8.5400,"bpm":1},{"lat":47.37,"lng":8.5600,"ts":"x"},{"lat":47.40,"lng":8.5700,"offTrack":true}]'
 where id = '11e92222-0000-0000-0000-000000000001';
select is(
  (select waypoints from routes where id = '11e92222-0000-0000-0000-000000000001'),
  '[{"lat":47.37,"lng":8.5400},{"lat":47.37,"lng":8.5600}]'::jsonb,
  'an update stores only the line''s points'
);
select is(
  (select st_npoints(geom::geometry) from routes where id = '11e92222-0000-0000-0000-000000000001'), 2,
  'geom is derived after the line is reduced'
);

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values ('11e92222-0000-0000-0000-000000000001', '11e90000-0000-0000-0000-00000000000a', 'Line one',
        '[{"lat":47.37,"lng":8.5400,"bpm":1},{"lat":47.37,"lng":8.5500,"bpm":1},{"lat":47.37,"lng":8.5600,"bpm":1}]', 1510, true)
on conflict (id) do update set waypoints = excluded.waypoints;
select is(
  (select waypoints from routes where id = '11e92222-0000-0000-0000-000000000001'),
  '[{"lat":47.37,"lng":8.5400},{"lat":47.37,"lng":8.5500},{"lat":47.37,"lng":8.5600}]'::jsonb,
  'an upsert, as a backup restore writes it, stores only the line''s points'
);
select throws_ok(
  $$ insert into routes (user_id, name, waypoints, distance_m)
     values ('11e90000-0000-0000-0000-00000000000a', 'Not a line', '{"lat":1,"lng":2}', 1) $$,
  '22023', null, 'a value that is not an array is still refused'
);
select throws_ok(
  $$ insert into routes (user_id, name, waypoints, distance_m)
     values ('11e90000-0000-0000-0000-00000000000a', 'Not numbers', '[{"lat":"a","lng":"b"},{"lat":1,"lng":2}]', 1) $$,
  '22P02', null, 'a text position that is not a number is still refused'
);

reset role;
set local role service_role;
insert into routes (id, user_id, club_id, name, waypoints, distance_m, is_public)
values ('11e92222-0000-0000-0000-000000000002', '11e90000-0000-0000-0000-00000000000a', '11e91111-0000-0000-0000-000000000001', 'Club line',
        '[{"lat":47.40,"lng":8.60,"bpm":1},{"lat":47.40,"lng":8.61,"bpm":1}]', 750, false);
reset role;

-- ── rows stored before the trigger ──────────────────────────────────────────

alter table routes disable trigger user;
insert into routes (id, user_id, club_id, name, waypoints, distance_m, is_public, updated_at)
values
  ('11e92222-0000-0000-0000-000000000003', '11e90000-0000-0000-0000-00000000000a', null, 'Older line',
   '[{"lat":47.37,"lng":8.5400,"ele":410,"ts":"2030-01-01T00:00:00Z","bpm":120},
     {"lat":47.37,"lng":8.5550,"ele":411,"ts":"2030-01-01T00:05:00Z","bpm":140,"distM":1100},
     {"lat":47.37,"lng":8.5600,"ele":412,"ts":"2030-01-01T00:07:00Z","bpm":150,"distM":1500}]',
   1510, true, '2030-02-01T00:00:00Z'),
  ('11e92222-0000-0000-0000-000000000004', '11e90000-0000-0000-0000-00000000000a', null, 'Older moved line',
   '[{"lat":47.40,"lng":8.60},{"lat":47.40,"lng":8.61},{"lat":47.40,"lng":8.62,"offTrack":true}]',
   750, true, '2030-02-01T00:00:00Z');
alter table routes enable trigger user;
insert into race_listings (id, provider, provider_race_id, name, race_date, distance_m, route_id, course_source)
values ('11e93333-0000-0000-0000-000000000001', 'runsignup', 'line-1', 'Line race', '2036-11-14', 1510,
        '11e92222-0000-0000-0000-000000000003', 'traced');

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  clip_route_for_viewer('11e92222-0000-0000-0000-000000000003'),
  '[{"lat":47.37,"lng":8.5550,"ele":411},{"lat":47.37,"lng":8.5600,"ele":412}]'::jsonb,
  'a non-owner is served only the line''s points, clipped, whatever the row holds'
);
reset role;

-- The same statement 20280215110100 runs.
create temp table before_backfill as select id, ctid as tuple_id from routes;
update public.routes r
   set waypoints = private.route_line_points(r.waypoints)
 where r.waypoints is distinct from private.route_line_points(r.waypoints);

select is(
  (select waypoints from routes where id = '11e92222-0000-0000-0000-000000000003'),
  '[{"lat":47.37,"lng":8.5400,"ele":410},{"lat":47.37,"lng":8.5550,"ele":411},{"lat":47.37,"lng":8.5600,"ele":412}]'::jsonb,
  'an older row is reduced to the line''s points'
);
select is(
  (select updated_at from routes where id = '11e92222-0000-0000-0000-000000000003'),
  '2030-02-01T00:00:00Z'::timestamptz, 'and keeps its updated_at'
);
select is(
  (select course_updated_at from race_listings where id = '11e93333-0000-0000-0000-000000000001'),
  null, 'a linked race is not flagged when the line did not move'
);
select is(
  (select count(*)::int from routes r join before_backfill b using (id) where r.ctid <> b.tuple_id), 2,
  'only the rows that differed were rewritten'
);

update routes set waypoints = '[{"lat":47.41,"lng":8.60},{"lat":47.41,"lng":8.61}]'
 where id = '11e92222-0000-0000-0000-000000000003';
select isnt(
  (select course_updated_at from race_listings where id = '11e93333-0000-0000-0000-000000000001'),
  null, 'a linked race is still flagged when the line does move'
);

-- ── reads ───────────────────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"11e90000-0000-0000-0000-00000000000b","role":"authenticated"}';
select is(
  (select waypoints from routes where id = '11e92222-0000-0000-0000-000000000002'),
  '[{"lat":47.40,"lng":8.60},{"lat":47.40,"lng":8.61}]'::jsonb,
  'a club member reading the row gets only the line''s points'
);
select is(
  clip_route_for_viewer('11e92222-0000-0000-0000-000000000002'),
  '[{"lat":47.40,"lng":8.60},{"lat":47.40,"lng":8.61}]'::jsonb,
  'and the same through the clip'
);
reset role;

select is(
  (select count(*)::int from information_schema.columns
    where table_schema = 'public' and table_name in ('public_routes', 'shared_routes')
      and column_name in ('waypoints', 'geom', 'geom_public', 'start_point')),
  0, 'the public and shared route views carry no line'
);
select is(
  clip_track_for_user('11e90000-0000-0000-0000-00000000000b', '[{"lat":1,"lng":2,"ts":"2030-01-01T00:00:00Z","bpm":150}]'),
  '[{"lat":1,"lng":2,"ts":"2030-01-01T00:00:00Z","bpm":150}]'::jsonb,
  'a run track clip is unchanged'
);

select * from finish();
rollback;
