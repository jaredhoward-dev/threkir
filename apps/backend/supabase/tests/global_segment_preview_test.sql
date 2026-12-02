-- Pins migration 20280119100000_global_segment_preview.sql (issue #1534,
-- decisions § 2706): global_segments.preview, the light line the park lists
-- read instead of waypoints. The catalogue load writes it with the line; a
-- dense line is cut to 60 points with both ends kept and the box round the
-- whole line; a short line is kept whole; a re-load that moves the line moves
-- the preview; a write that leaves the line alone leaves it; a write to the
-- column alone is discarded; and every row equals the authoritative recompute.

begin;
select plan(14);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000e1a01', 'authenticated', 'authenticated', 'gsp-owner@gsp.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000e1a02', 'authenticated', 'authenticated', 'gsp-admin@gsp.local', '', now(), now());
insert into app_admins (user_id) values ('00000000-0000-0000-0000-0000000e1a02');
select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000e1b01', '00000000-0000-0000-0000-0000000e1a01', 'GSP Official',
        'gsp-official', true);
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000e1b01';
reset role;
set local "request.jwt.claims" = '{}';

-- A 500-point zig-zag running north (every point a corner, so a 60-point
-- budget has to drop most of them), and a 5-point square loop.
create temp table manifests (k text primary key, j jsonb not null);
insert into manifests (k, j)
select 'v1', jsonb_build_object(
  'park', jsonb_build_object('slug', 'gsp-park', 'name', 'GSP Park', 'kind', 'park', 'agency', 'state',
                             'region_code', 'US-VA', 'country_code', 'US', 'timezone', 'America/New_York'),
  'region', 'GSP Park, Virginia',
  'attribution', '© OpenStreetMap contributors (ODbL)',
  'courses', jsonb_build_array(
    jsonb_build_object(
      'slug', 'gsp-zigzag', 'name', 'GSP Zigzag', 'course_shape', 'point_to_point', 'surface', 'trail',
      'geometry_source', 'osm', 'source_checked_at', '2026-12-01', 'distance_m', 12000, 'elevation_m', 0,
      'waypoints', (select jsonb_agg(jsonb_build_object('lat', 37.0 + i * 0.0002,
                                                        'lng', -77.0 + (i % 2) * 0.0003 + (i / 50) * 0.001)
                                     order by i)
                      from generate_series(0, 499) i)),
    jsonb_build_object(
      'slug', 'gsp-square', 'name', 'GSP Square', 'course_shape', 'loop', 'surface', 'trail',
      'geometry_source', 'osm', 'source_checked_at', '2026-12-01', 'distance_m', 2000, 'elevation_m', 0,
      'waypoints', '[{"lat": 38.0, "lng": -78.0}, {"lat": 38.0045, "lng": -78.0}, {"lat": 38.0045, "lng": -77.9955},
                     {"lat": 38.0, "lng": -77.9955}, {"lat": 38.0, "lng": -78.0}]'::jsonb)));
grant select on manifests to service_role;

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
create temp table load1 as
  select * from private.load_park_catalogue(
    (select j from manifests where k = 'v1'),
    '00000000-0000-0000-0000-0000000e1b01', '00000000-0000-0000-0000-0000000e1a01');
reset role;
set local "request.jwt.claims" = '{}';
grant select on load1 to authenticated;

create temp view zig as
  select gs.* from global_segments gs join load1 l on l.global_segment_id = gs.id where l.course_slug = 'gsp-zigzag';
create temp view sq as
  select gs.* from global_segments gs join load1 l on l.global_segment_id = gs.id where l.course_slug = 'gsp-square';

select ok(
  (select jsonb_array_length(preview -> 'line') between 2 and 60 from zig),
  'the load gives a 500-point line a preview of at most 60 points');
select is(
  (select array[preview -> 'line' -> 0, preview -> 'line' -> -1] from zig),
  (select array[private.global_segment_line(waypoints) -> 0, private.global_segment_line(waypoints) -> -1] from zig),
  'the preview keeps the line''s first and last points, so its first point is the course start');
select is(
  (select preview -> 'box' from zig),
  (select jsonb_build_array(min(lat), min(lng), max(lat), max(lng))
     from zig, lateral (select (p ->> 0)::float8 lat, (p ->> 1)::float8 lng
                          from jsonb_array_elements(private.global_segment_line(zig.waypoints)) p) pts),
  'the box is the one round the whole line, not round the simplified one');
select ok(
  (select bool_and(jsonb_build_array(p) <@ private.global_segment_line(z.waypoints))
     from zig z, jsonb_array_elements(z.preview -> 'line') p),
  'every preview point is a point of the line, unmoved');
select is(
  (select preview from sq),
  '{"line": [[38.0, -78.0], [38.0045, -78.0], [38.0045, -77.9955], [38.0, -77.9955], [38.0, -78.0]],
    "box": [38.0, -78.0, 38.0045, -77.9955]}'::jsonb,
  'a line within the budget is kept whole');

-- A re-load that moves the square east moves its preview.
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
create temp table load2 as
  select * from private.load_park_catalogue(
    jsonb_set((select j from manifests where k = 'v1'), '{courses,1,waypoints}',
      '[{"lat": 38.0, "lng": -77.0}, {"lat": 38.0045, "lng": -77.0}, {"lat": 38.0, "lng": -77.0}]'::jsonb),
    '00000000-0000-0000-0000-0000000e1b01', '00000000-0000-0000-0000-0000000e1a01');
reset role;
set local "request.jwt.claims" = '{}';

select is(
  (select action from load2 where course_slug = 'gsp-square'),
  'updated',
  'the moved line is an update');
select is(
  (select preview from sq),
  '{"line": [[38.0, -77.0], [38.0045, -77.0], [38.0, -77.0]], "box": [38.0, -77.0, 38.0045, -77.0]}'::jsonb,
  'the re-load moved the preview with the line');

-- An admin's edit: a rename leaves it; a write to the column alone is put
-- back; a new line recomputes it.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e1a02","role":"authenticated"}';
update global_segments set name = 'GSP Square renamed'
 where id = (select global_segment_id from load1 where course_slug = 'gsp-square');
reset role;
set local "request.jwt.claims" = '{}';
select is(
  (select preview -> 'line' -> 1 from sq),
  '[38.0045, -77.0]'::jsonb,
  'an edit that leaves the line alone leaves the preview');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e1a02","role":"authenticated"}';
update global_segments set preview = '{"line": [[0, 0], [1, 1]], "box": [0, 0, 1, 1]}'::jsonb
 where id = (select global_segment_id from load1 where course_slug = 'gsp-square');
reset role;
set local "request.jwt.claims" = '{}';
select is(
  (select preview -> 'line' -> 1 from sq),
  '[38.0045, -77.0]'::jsonb,
  'a write to the preview alone is discarded');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000e1a02","role":"authenticated"}';
update global_segments
   set waypoints = '[{"lat": 39.0, "lng": -76.0}, {"lat": 39.001, "lng": -76.0}]'::jsonb,
       preview = '{"line": [[0, 0], [1, 1]], "box": [0, 0, 1, 1]}'::jsonb
 where id = (select global_segment_id from load1 where course_slug = 'gsp-square');
reset role;
set local "request.jwt.claims" = '{}';
select is(
  (select preview from sq),
  '{"line": [[39.0, -76.0], [39.001, -76.0]], "box": [39.0, -76.0, 39.001, -76.0]}'::jsonb,
  'a new line recomputes the preview, whatever preview the write named');

-- A segment written directly (not through the load) gets one too; one with
-- no readable point gets none.
insert into global_segments (id, name, waypoints, distance_m)
values
  ('00000000-0000-0000-0000-0000000e1d01', 'GSP Strings',
   '[{"lat": "37.5", "lng": "-77.5"}, {"lat": "37.501", "lng": "-77.5"}]', 111),
  ('00000000-0000-0000-0000-0000000e1d02', 'GSP Unreadable', '[{"lat": "north", "lng": null}, 7]', 200);
select is(
  (select preview from global_segments where id = '00000000-0000-0000-0000-0000000e1d01'),
  '{"line": [[37.5, -77.5], [37.501, -77.5]], "box": [37.5, -77.5, 37.501, -77.5]}'::jsonb,
  'an inserted segment gets its preview, reading numeric-string coordinates');
select is(
  (select preview from global_segments where id = '00000000-0000-0000-0000-0000000e1d02'),
  null::jsonb,
  'a line with no readable point has no preview');

-- The cache contract: every row equals the authoritative recompute.
select is(
  (select count(*) from global_segments
    where preview is distinct from private.global_segment_preview(waypoints)),
  0::bigint,
  'every segment''s preview equals private.global_segment_preview(waypoints)');

select ok(
  not has_function_privilege('authenticated', 'private.global_segment_preview(jsonb)', 'EXECUTE')
    and not has_function_privilege('anon', 'private.global_segment_preview(jsonb)', 'EXECUTE'),
  'no client role can call the derivation itself');

select * from finish();
rollback;
