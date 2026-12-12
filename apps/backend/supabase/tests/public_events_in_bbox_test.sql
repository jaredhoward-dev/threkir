-- Pins 20280202120000: Explore's Events layer read (issue #1596).
--
--   * visibility: a private club's events, a shadow-hidden club's events, a
--     private event, a past one-off and an ended series are never named;
--   * the meeting point: an event is pinned at its club's public point and the
--     function has no meet_* column to return one through;
--   * the bbox: a club point outside the box is not named;
--   * security invoker, and a logged-out caller reads the same rows;
--   * a series ended by recurrence_count is dropped on the server;
--   * the cap keeps the soonest next occurrences, not the lowest club ids;
--   * a cancelled occurrence (event_exceptions) is not a next occurrence: a
--     one-off called off is not named, and a series whose next date is called
--     off sorts by the date after it and carries the cancelled date for the
--     client to skip.
--
-- Everything sits in the Southern Ocean (-61, -150), far from seed data and
-- the happening_near suite.

begin;
select plan(13);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('0e580000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'pe-owner@pe.local', '', now(), now())
on conflict (id) do nothing;

-- A public, B private, C public but shadow-hidden, D public (its id sorts
-- after A's), all inside the box; F public but outside it.
insert into clubs (id, owner_id, name, slug, is_public, location_point) values
  ('0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001', 'PE A', 'pe-a', true,
   ST_SetSRID(ST_MakePoint(-150.00, -61.00), 4326)::geography),
  ('0e581111-0000-0000-0000-000000000002', '0e580000-0000-0000-0000-000000000001', 'PE B', 'pe-b', false,
   ST_SetSRID(ST_MakePoint(-150.01, -61.01), 4326)::geography),
  ('0e581111-0000-0000-0000-000000000003', '0e580000-0000-0000-0000-000000000001', 'PE C', 'pe-c', true,
   ST_SetSRID(ST_MakePoint(-150.02, -61.02), 4326)::geography),
  ('0e581111-0000-0000-0000-000000000004', '0e580000-0000-0000-0000-000000000001', 'PE F', 'pe-f', true,
   ST_SetSRID(ST_MakePoint(-151.00, -61.00), 4326)::geography),
  ('0e581111-0000-0000-0000-000000000005', '0e580000-0000-0000-0000-000000000001', 'PE D', 'pe-d', true,
   ST_SetSRID(ST_MakePoint(-150.03, -61.03), 4326)::geography);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set shadow_hidden = true where id = '0e581111-0000-0000-0000-000000000003';
reset role;

-- On A: a weekly series with a meeting point (1), a one-off in two days (2), a
-- private one-off (3), a past one-off (4), a series that ended last month (5).
-- One each on B (6), C (7) and F (8).
insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone,
                    recurrence_freq, recurrence_byday, recurrence_until, is_public, meet_lat, meet_lng)
values
  ('0e582222-0000-0000-0000-000000000001', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Saturday long run', 'run', 'run', '2025-12-06 08:00 America/New_York', 'America/New_York', 'weekly', array['SA'], null, true,
   -61.0050, -150.0050),
  ('0e582222-0000-0000-0000-000000000002', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Track night', 'run', 'run', now() + interval '2 days', 'UTC', null, null, null, true, null, null),
  ('0e582222-0000-0000-0000-000000000003', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Members only', 'run', 'run', now() + interval '3 days', 'UTC', null, null, null, false, null, null),
  ('0e582222-0000-0000-0000-000000000004', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Last week', 'run', 'run', now() - interval '7 days', 'UTC', null, null, null, true, null, null),
  ('0e582222-0000-0000-0000-000000000005', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Ended series', 'run', 'run', now() - interval '90 days', 'UTC', 'weekly', null, now() - interval '30 days', true, null, null),
  ('0e582222-0000-0000-0000-000000000006', '0e581111-0000-0000-0000-000000000002', '0e580000-0000-0000-0000-000000000001',
   'Private club run', 'run', 'run', now() + interval '2 days', 'UTC', null, null, null, true, null, null),
  ('0e582222-0000-0000-0000-000000000007', '0e581111-0000-0000-0000-000000000003', '0e580000-0000-0000-0000-000000000001',
   'Hidden club run', 'run', 'run', now() + interval '2 days', 'UTC', null, null, null, true, null, null),
  ('0e582222-0000-0000-0000-000000000008', '0e581111-0000-0000-0000-000000000004', '0e580000-0000-0000-0000-000000000001',
   'Out of view', 'run', 'run', now() + interval '2 days', 'UTC', null, null, null, true, null, null);

-- On A, a weekly series that ran its three occurrences two months ago (9);
-- on D, a one-off a minute from now, the soonest event in the box (10).
insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone,
                    recurrence_freq, recurrence_count, is_public)
values
  ('0e582222-0000-0000-0000-000000000009', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Three-week block', 'run', 'run', now() - interval '90 days', 'UTC', 'weekly', 3, true),
  ('0e582222-0000-0000-0000-000000000010', '0e581111-0000-0000-0000-000000000005', '0e580000-0000-0000-0000-000000000001',
   'Right now', 'run', 'run', now() + interval '1 minute', 'UTC', null, null, true);

-- On A: a one-off tomorrow that was called off (11); a weekly UTC series whose
-- next occurrence, two hours from now, was called off, so its next date left
-- is a week after that (12). On D: a one-off in a day and a half (13), which
-- sorts before 12 only because 12's next date is skipped.
insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone,
                    recurrence_freq, is_public)
values
  ('0e582222-0000-0000-0000-000000000011', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Called off', 'run', 'run', date_trunc('hour', now()) + interval '1 day', 'UTC', null, true),
  ('0e582222-0000-0000-0000-000000000012', '0e581111-0000-0000-0000-000000000001', '0e580000-0000-0000-0000-000000000001',
   'Weekly with a gap', 'run', 'run', date_trunc('hour', now()) - interval '7 days' + interval '2 hours', 'UTC', 'weekly', true),
  ('0e582222-0000-0000-0000-000000000013', '0e581111-0000-0000-0000-000000000005', '0e580000-0000-0000-0000-000000000001',
   'Day and a half', 'run', 'run', date_trunc('hour', now()) + interval '36 hours', 'UTC', null, true);

insert into event_exceptions (event_id, instance_start, cancelled_by, reason) values
  ('0e582222-0000-0000-0000-000000000011', date_trunc('hour', now()) + interval '1 day',
   '0e580000-0000-0000-0000-000000000001', 'flooded'),
  ('0e582222-0000-0000-0000-000000000012', date_trunc('hour', now()) + interval '2 hours',
   '0e580000-0000-0000-0000-000000000001', 'flooded');

create temp table pe_rows as
select * from public_events_in_bbox(-150.5, -61.5, -149.5, -60.5);
grant select on pe_rows to anon;

-- 1. Only the public club's public upcoming events and live series.
select results_eq(
  $$ select id from pe_rows order by id $$,
  $$ values ('0e582222-0000-0000-0000-000000000001'::uuid), ('0e582222-0000-0000-0000-000000000002'::uuid),
            ('0e582222-0000-0000-0000-000000000010'::uuid), ('0e582222-0000-0000-0000-000000000012'::uuid),
            ('0e582222-0000-0000-0000-000000000013'::uuid) $$,
  'only a public, not hidden club''s public upcoming events and live series are named'
);

-- 2. Pinned at the club's public point, not the meeting point.
select is(
  (select array[lat::text, lng::text] from pe_rows where id = '0e582222-0000-0000-0000-000000000001'),
  array['-61', '-150'],
  'a series is pinned at its club''s point'
);

-- 3. No output column can carry the meeting point.
select is(
  (select count(*)::int
     from pg_proc p, unnest(p.proargnames) as a(n)
    where p.proname = 'public_events_in_bbox' and a.n like 'meet%'),
  0,
  'the read has no meet_* column'
);

-- 4. The series carries what the client needs to expand it.
select is(
  (select array[recurrence_freq, timezone, club_slug] from pe_rows where id = '0e582222-0000-0000-0000-000000000001'),
  array['weekly', 'America/New_York', 'pe-a'],
  'a series row carries its recurrence, zone and club'
);

-- 5. Security invoker.
select is(
  (select prosecdef from pg_proc where proname = 'public_events_in_bbox'),
  false,
  'public_events_in_bbox is security invoker'
);

-- 6-7. Signed out: anon may call it and reads the same rows.
select ok(
  has_function_privilege('anon',
    'public.public_events_in_bbox(double precision, double precision, double precision, double precision, integer, integer)',
    'EXECUTE'),
  'anon has EXECUTE'
);

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select results_eq(
  $$ select id from public_events_in_bbox(-150.5, -61.5, -149.5, -60.5) order by id $$,
  $$ select id from pe_rows order by id $$,
  'a logged-out caller reads the same rows'
);
reset role;

-- 8. A box round F alone names only F's event.
select results_eq(
  $$ select id from public_events_in_bbox(-151.1, -61.1, -150.9, -60.9) $$,
  $$ values ('0e582222-0000-0000-0000-000000000008'::uuid) $$,
  'the box bounds the result'
);

-- 9. A series whose recurrence_count has run out takes no row (and so no
-- place under the cap).
select ok(
  not exists (select 1 from pe_rows where id = '0e582222-0000-0000-0000-000000000009'),
  'a series ended by recurrence_count is not named'
);

-- 10. The cap keeps the soonest next occurrence, not the lowest club id.
select results_eq(
  $$ select id from public_events_in_bbox(-150.5, -61.5, -149.5, -60.5, 1) $$,
  $$ values ('0e582222-0000-0000-0000-000000000010'::uuid) $$,
  'the cap keeps the soonest event, whichever club holds it'
);

-- 11. A one-off whose only occurrence was called off is not named.
select ok(
  not exists (select 1 from pe_rows where id = '0e582222-0000-0000-0000-000000000011'),
  'a cancelled one-off is not named'
);

-- 12. The series' cancelled date is skipped: it sorts by the date after it,
-- so the one-off a day and a half out comes first.
select results_eq(
  $$ select id from public_events_in_bbox(-150.5, -61.5, -149.5, -60.5)
      where id in ('0e582222-0000-0000-0000-000000000012', '0e582222-0000-0000-0000-000000000013') $$,
  $$ values ('0e582222-0000-0000-0000-000000000013'::uuid), ('0e582222-0000-0000-0000-000000000012'::uuid) $$,
  'a series sorts by its next occurrence that is not cancelled'
);

-- 13. The row carries the cancelled date for the client to skip.
select is(
  (select cancelled_starts from pe_rows where id = '0e582222-0000-0000-0000-000000000012'),
  array[date_trunc('hour', now()) + interval '2 hours']::timestamptz[],
  'a series row carries its cancelled occurrences'
);

select * from finish();
rollback;
