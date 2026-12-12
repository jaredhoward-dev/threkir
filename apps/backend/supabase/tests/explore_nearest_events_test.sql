-- Pins 20280202130000: Explore's empty view names the closest club event
-- (issue #1596).
--
--   * visibility: a private club, a shadow-hidden club, a club with only a
--     private event, an event whose only occurrence was called off and a
--     series that has ended are never named, however close;
--   * the row is the club's public point, never the event's meeting point;
--   * the arm runs only when p_layers names 'events';
--   * a series whose next date was called off still counts by the date after;
--   * a logged-out caller reads the same row.
--
-- Everything sits in the Southern Ocean (-55, -120), far from seed data and
-- the other explore suites, so the nearest club is always one of these.

begin;
select plan(8);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('0e5a0000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'ene-owner@ene.local', '', now(), now())
on conflict (id) do nothing;

-- From the probe point (-55.00, -120.00), going east: a private club (0.01
-- deg), a shadow-hidden one (0.02), one with only a private event (0.03), one
-- whose one-off was called off (0.04), one whose series ended (0.05), the
-- answer (0.06) and a club with a weekly series (0.07).
insert into clubs (id, owner_id, name, slug, is_public, location_point) values
  ('0e5a1111-0000-0000-0000-000000000001', '0e5a0000-0000-0000-0000-000000000001', 'ENE private', 'ene-1', false,
   ST_SetSRID(ST_MakePoint(-119.99, -55.00), 4326)::geography),
  ('0e5a1111-0000-0000-0000-000000000002', '0e5a0000-0000-0000-0000-000000000001', 'ENE hidden', 'ene-2', true,
   ST_SetSRID(ST_MakePoint(-119.98, -55.00), 4326)::geography),
  ('0e5a1111-0000-0000-0000-000000000003', '0e5a0000-0000-0000-0000-000000000001', 'ENE members', 'ene-3', true,
   ST_SetSRID(ST_MakePoint(-119.97, -55.00), 4326)::geography),
  ('0e5a1111-0000-0000-0000-000000000004', '0e5a0000-0000-0000-0000-000000000001', 'ENE called off', 'ene-4', true,
   ST_SetSRID(ST_MakePoint(-119.96, -55.00), 4326)::geography),
  ('0e5a1111-0000-0000-0000-000000000005', '0e5a0000-0000-0000-0000-000000000001', 'ENE ended', 'ene-5', true,
   ST_SetSRID(ST_MakePoint(-119.95, -55.00), 4326)::geography),
  ('0e5a1111-0000-0000-0000-000000000006', '0e5a0000-0000-0000-0000-000000000001', 'ENE answer', 'ene-6', true,
   ST_SetSRID(ST_MakePoint(-119.94, -55.00), 4326)::geography),
  ('0e5a1111-0000-0000-0000-000000000007', '0e5a0000-0000-0000-0000-000000000001', 'ENE weekly', 'ene-7', true,
   ST_SetSRID(ST_MakePoint(-119.93, -55.00), 4326)::geography);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set shadow_hidden = true where id = '0e5a1111-0000-0000-0000-000000000002';
reset role;

-- The answer's event meets right on top of the probe point, so a read of the
-- meeting point would show up as a near-zero distance.
insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone,
                    recurrence_freq, recurrence_until, is_public, meet_lat, meet_lng)
values
  ('0e5a2222-0000-0000-0000-000000000001', '0e5a1111-0000-0000-0000-000000000001', '0e5a0000-0000-0000-0000-000000000001',
   'Private club run', 'run', 'run', now() + interval '2 days', 'UTC', null, null, true, null, null),
  ('0e5a2222-0000-0000-0000-000000000002', '0e5a1111-0000-0000-0000-000000000002', '0e5a0000-0000-0000-0000-000000000001',
   'Hidden club run', 'run', 'run', now() + interval '2 days', 'UTC', null, null, true, null, null),
  ('0e5a2222-0000-0000-0000-000000000003', '0e5a1111-0000-0000-0000-000000000003', '0e5a0000-0000-0000-0000-000000000001',
   'Members only', 'run', 'run', now() + interval '2 days', 'UTC', null, null, false, null, null),
  ('0e5a2222-0000-0000-0000-000000000004', '0e5a1111-0000-0000-0000-000000000004', '0e5a0000-0000-0000-0000-000000000001',
   'Called off', 'run', 'run', date_trunc('hour', now()) + interval '1 day', 'UTC', null, null, true, null, null),
  ('0e5a2222-0000-0000-0000-000000000005', '0e5a1111-0000-0000-0000-000000000005', '0e5a0000-0000-0000-0000-000000000001',
   'Ended series', 'run', 'run', now() - interval '90 days', 'UTC', 'weekly', now() - interval '30 days', true, null, null),
  ('0e5a2222-0000-0000-0000-000000000006', '0e5a1111-0000-0000-0000-000000000006', '0e5a0000-0000-0000-0000-000000000001',
   'Track night', 'run', 'run', date_trunc('hour', now()) + interval '2 days', 'UTC', null, null, true, -55.00, -120.00),
  ('0e5a2222-0000-0000-0000-000000000007', '0e5a1111-0000-0000-0000-000000000007', '0e5a0000-0000-0000-0000-000000000001',
   'Weekly with a gap', 'run', 'run', date_trunc('hour', now()) - interval '7 days' + interval '2 hours', 'UTC', 'weekly', null, true, null, null);

insert into event_exceptions (event_id, instance_start, cancelled_by, reason) values
  ('0e5a2222-0000-0000-0000-000000000004', date_trunc('hour', now()) + interval '1 day',
   '0e5a0000-0000-0000-0000-000000000001', 'flooded'),
  ('0e5a2222-0000-0000-0000-000000000007', date_trunc('hour', now()) + interval '2 hours',
   '0e5a0000-0000-0000-0000-000000000001', 'flooded');

create temp table ene_rows as
select * from explore_nearest(-55.00, -120.00, array['events']);
grant select on ene_rows to anon;

-- 1. The closest club with an upcoming public event, past every club that
-- should not count.
select results_eq(
  $$ select layer, id from ene_rows $$,
  $$ values ('events'::text, '0e5a1111-0000-0000-0000-000000000006'::uuid) $$,
  'the events arm names the closest public club with an upcoming public event'
);

-- 2. Pinned at the club's public point, not the meeting point.
select is(
  (select array[lat::numeric(8,2)::text, lng::numeric(8,2)::text, name] from ene_rows),
  array['-55.00', '-119.94', 'ENE answer'],
  'the row is the club''s point and name'
);

-- 3. The distance is from the club's point (0.06 deg of longitude at 55 S,
-- about 3.8 km), not the meeting point on top of the probe.
select ok(
  (select distance_m between 3500 and 4200 from ene_rows),
  'the distance is metres to the club''s point'
);

-- 4-5. The arm runs only when asked for.
select is(
  (select count(*)::int from explore_nearest(-55.00, -120.00, array['routes', 'races']) where layer = 'events'),
  0,
  'p_layers without events names no event'
);
select is(
  (select count(*)::int from explore_nearest(-55.00, -120.00) where layer = 'events'),
  0,
  'the default layers stay routes and races'
);

-- 6. Signed out: the same row.
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select results_eq(
  $$ select layer, id, distance_m from explore_nearest(-55.00, -120.00, array['events']) $$,
  $$ select layer, id, distance_m from ene_rows $$,
  'a logged-out caller reads the same row'
);
reset role;

-- 7. With the answer's only occurrence called off, the next club is the
-- weekly series, which still counts by the week after its cancelled date.
insert into event_exceptions (event_id, instance_start, cancelled_by, reason) values
  ('0e5a2222-0000-0000-0000-000000000006', date_trunc('hour', now()) + interval '2 days',
   '0e5a0000-0000-0000-0000-000000000001', 'flooded');
select results_eq(
  $$ select id from explore_nearest(-55.00, -120.00, array['events']) $$,
  $$ values ('0e5a1111-0000-0000-0000-000000000007'::uuid) $$,
  'a cancelled occurrence is skipped; a series counts by its next date left'
);

-- 8. No output column can carry a meeting point.
select is(
  (select count(*)::int
     from pg_proc p, unnest(p.proargnames) as a(n)
    where p.proname = 'explore_nearest' and a.n like 'meet%'),
  0,
  'explore_nearest has no meet_* column'
);

select * from finish();
rollback;
