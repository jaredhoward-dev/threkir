-- The data export reads the activities the Strava repair holds, the subject's
-- only (migration 20280223100200, decisions § 3018).

begin;

select plan(5);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-00000000f201', 'authenticated', 'authenticated',
   'subject@heldexport.local', '', now(), now()),
  ('00000000-0000-0000-0000-00000000f202', 'authenticated', 'authenticated',
   'other@heldexport.local', '', now(), now());

insert into private.held_strava_activities (run_id, user_id, kind, run)
values
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000f201',
   'ride', '{"title": "Morning Ride"}'::jsonb),
  ('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000f201',
   'swim', '{"title": "Pool"}'::jsonb),
  ('00000000-0000-0000-0000-0000000000c3', '00000000-0000-0000-0000-00000000f202',
   'ride', '{"title": "Someone else"}'::jsonb);

select is(
  (select count(*)::int
   from export_held_strava_activities('00000000-0000-0000-0000-00000000f201')),
  2, 'the subject gets every activity held for them'
);
select is(
  (select array_agg(run->>'title' order by run_id)
   from export_held_strava_activities('00000000-0000-0000-0000-00000000f201')),
  array['Morning Ride', 'Pool'], 'whole, as it was held'
);
select is(
  (select count(*)::int
   from export_held_strava_activities('00000000-0000-0000-0000-00000000f201')
   where run_id = '00000000-0000-0000-0000-0000000000c3'),
  0, 'and nobody else''s'
);
select ok(
  not has_function_privilege('anon', 'public.export_held_strava_activities(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'public.export_held_strava_activities(uuid)', 'EXECUTE'),
  'export_held_strava_activities is not executable by anon or authenticated'
);
select ok(
  has_function_privilege('service_role', 'public.export_held_strava_activities(uuid)', 'EXECUTE'),
  'the export workers may call it'
);

select * from finish();
rollback;
