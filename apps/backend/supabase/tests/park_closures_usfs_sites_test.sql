-- Pins 20280607100000 (issue #1647, decisions § 3277): the Forest Service
-- source of the closures sweep is off by default and lists no park while it
-- is, its target list is the service role's alone, and a Forest Service park
-- may record flags through the NPS record call while any other agency's park
-- still may not.

begin;
select plan(9);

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

select * from finish();
rollback;
