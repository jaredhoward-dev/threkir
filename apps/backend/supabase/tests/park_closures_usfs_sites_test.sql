-- Pins 20280607100000 (issue #1647, decisions § 3277): the Forest Service
-- source of the closures sweep is off by default and lists no park while it
-- is, its target list is the service role's alone, and a Forest Service park
-- may record flags through the NPS record call while any other agency's park
-- still may not. A course an admin closes from a Forest Service flag stays in
-- the source's read, and is settled as an NPS one is: once the site has been
-- off the closed list for three days and three reads the course is recorded
-- as ready to reopen, and reopens with the park_course_alert_reopen flag on.

begin;
select plan(24);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values
  ('d3277222-0000-0000-0000-000000000001', 'usfs-site', 'USFS Site', 'usfs', 'US-VA', 'US', 'America/New_York', true),
  ('d3277222-0000-0000-0000-000000000002', 'usfs-state', 'USFS State Park', 'state', 'US-VA', 'US', 'America/New_York', true);

select is((select enabled from private.feature_flags where name = 'park_closures_usfs_sites'), false,
  'the source''s switch is off by default');

select ok(not has_function_privilege('anon', 'public.park_usfs_sweep_targets()', 'execute'),
  'anon cannot list the Forest Service targets');
select ok(not has_function_privilege('authenticated', 'public.park_usfs_sweep_targets()', 'execute'),
  'authenticated cannot list the Forest Service targets');
select ok(has_function_privilege('service_role', 'public.park_usfs_sweep_targets()', 'execute'),
  'the service role can');
select ok(not has_function_privilege('authenticated', 'public.record_park_nps_alerts(uuid, jsonb, text[])', 'execute'),
  'authenticated still cannot record flags');

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';

select is((select count(*)::int from park_usfs_sweep_targets()), 0, 'with the switch off no park is listed');
select lives_ok(
  $$select * from record_park_nps_alerts('d3277222-0000-0000-0000-000000000001', '[]'::jsonb, '{}'::text[])$$,
  'a Forest Service park may record');
select throws_ok(
  $$select * from record_park_nps_alerts('d3277222-0000-0000-0000-000000000002', '[]'::jsonb, '{}'::text[])$$,
  '22023', null, 'a state park still may not');
reset role;

select is(
  (select count(*)::int from park_course_nps_alerts a join park_courses pc on pc.id = a.park_course_id
    where pc.park_id = 'd3277222-0000-0000-0000-000000000001'),
  0, 'and a record with no flags writes none');

-- ── Closed for a site's closure, then the site reopens ─────────────────────

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('d3277000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'usfs-admin@pcr.local', '', now(), now());
select tests.confirm_consent();
insert into app_admins (user_id) values ('d3277000-0000-0000-0000-000000000001');

update parks set centroid_lat = 37.98, centroid_lng = -79.97 where id = 'd3277222-0000-0000-0000-000000000001';
insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('d3277333-0000-0000-0000-000000000001', 'USFS Site, 5 km',
        jsonb_build_array(jsonb_build_object('lat', 37.98, 'lng', -79.97),
                          jsonb_build_object('lat', 37.984, 'lng', -79.97)), 450, true);
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, status)
values ('d3277444-0000-0000-0000-000000000001', 'd3277222-0000-0000-0000-000000000001',
        'd3277333-0000-0000-0000-000000000001', 'usfs-site-5k', 'loop', 'nps', 'open');

create function pg_temp.flag() returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object(
    'course_id', 'd3277444-0000-0000-0000-000000000001', 'alert_id', 'usfs-recarea-1', 'category', 'Site status',
    'title', 'USFS Site Recreation Area: marked closed by the Forest Service', 'description', '', 'url', null,
    'match', 'park_wide'));
$$;
create function pg_temp.course_status() returns text language sql as $$
  select status from park_courses where id = 'd3277444-0000-0000-0000-000000000001';
$$;
create function pg_temp.listed_courses() returns jsonb language sql as $$
  select (select t.courses from park_usfs_sweep_targets() t where t.park_id = 'd3277222-0000-0000-0000-000000000001');
$$;

update private.feature_flags set enabled = true where name = 'park_closures_usfs_sites';

select is((select created from record_park_nps_alerts('d3277222-0000-0000-0000-000000000001', pg_temp.flag(),
                                                       array['usfs-recarea-1'])), 1,
  'a closed site is recorded as a flag on the course');
select is((select match from park_course_nps_alerts where alert_id = 'usfs-recarea-1'), 'park_wide',
  'with the match the source gave');
select is(jsonb_array_length(pg_temp.listed_courses()), 1, 'with the switch on the park is listed with its open course');

select set_config('request.jwt.claims', '{"sub":"d3277000-0000-0000-0000-000000000001","role":"authenticated"}', true);
select lives_ok(
  $$select public.admin_review_park_nps_alert(
      (select id from park_course_nps_alerts where alert_id = 'usfs-recarea-1'), 'close', 'Closed: the site is shut.', null)$$,
  'an admin closes the course from the flag');
select set_config('request.jwt.claims', '{}', true);
select is(pg_temp.course_status(), 'closed', 'and the course is closed');
select is(pg_temp.listed_courses() -> 0 ->> 'id', 'd3277444-0000-0000-0000-000000000001',
  'a course closed for the source''s alert stays in its read');

select is((select row(reopened, would_reopen)::text
             from settle_park_alert_closures('d3277222-0000-0000-0000-000000000001', array['usfs-recarea-1'], true,
                                             '[]'::jsonb)), '(0,0)',
  'while the site is still listed closed nothing is ready');

-- The site reopens: it is no longer among the closed ones the read saw.
select is((select gone from record_park_nps_alerts('d3277222-0000-0000-0000-000000000001', '[]'::jsonb, '{}'::text[])), 1,
  'the first read without it marks the alert gone');
select isnt((select gone_at from park_course_nps_alerts where alert_id = 'usfs-recarea-1'), null, 'gone_at is stamped');
select is((select row(reopened, would_reopen)::text
             from settle_park_alert_closures('d3277222-0000-0000-0000-000000000001', '{}'::text[], true, '[]'::jsonb)),
  '(0,0)', 'one read without it is not yet over');
update park_course_nps_alerts set missing_since = now() - interval '4 days', missing_reads = 2
 where alert_id = 'usfs-recarea-1';
select is((select row(reopened, would_reopen)::text
             from settle_park_alert_closures('d3277222-0000-0000-0000-000000000001', '{}'::text[], false, '[]'::jsonb)),
  '(0,0)', 'a read that is not complete never counts');
select is((select row(reopened, would_reopen)::text
             from settle_park_alert_closures('d3277222-0000-0000-0000-000000000001', '{}'::text[], true, '[]'::jsonb)),
  '(0,1)', 'three days and three reads off the list: ready to reopen, with the reopen flag off');
select is(pg_temp.course_status(), 'closed', 'and still closed while that flag is off');

update private.feature_flags set enabled = true where name = 'park_course_alert_reopen';
select is((select row(reopened, would_reopen)::text
             from settle_park_alert_closures('d3277222-0000-0000-0000-000000000001', '{}'::text[], true, '[]'::jsonb)),
  '(1,0)', 'with the flag on the course reopens');
select is(
  (select row(pc.status, s.actor_id, s.note)::text
     from park_courses pc
     join park_course_status_actions s on s.park_course_id = pc.id and s.action = 'reopen'
    where pc.id = 'd3277444-0000-0000-0000-000000000001'),
  row('open', null::uuid,
      'Forest Service closure ended: USFS Site Recreation Area: marked closed by the Forest Service')::text,
  'open again, logged with no actor and a note that names the Forest Service');

select * from finish();
rollback;
