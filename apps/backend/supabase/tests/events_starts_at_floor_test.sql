-- Pins events_starts_at_floor (20280618100000, validated by 20280618100100;
-- decisions § 3367): an organiser cannot save an event that starts before
-- 31 December 1999 UTC, on create or on edit, so no series is walked from
-- centuries back. The first day the web form offers, 1 January 2000, is
-- accepted in the time zone where it comes earliest (UTC+14).

begin;
select plan(8);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('c1ed0000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'organiser@floor.local', '', now(), now());
insert into clubs (id, owner_id, name, slug, is_public)
values ('c1ed1111-0000-0000-0000-000000000001', 'c1ed0000-0000-0000-0000-000000000001', 'Floor Club', 'events-floor-club', true);

select set_config('request.jwt.claims',
  '{"sub":"c1ed0000-0000-0000-0000-000000000001","role":"authenticated"}', true);
set local role authenticated;

select lives_ok(
  $$ insert into events (id, club_id, author_id, title, starts_at, timezone)
     values ('c1ed2222-0000-0000-0000-000000000001', 'c1ed1111-0000-0000-0000-000000000001',
             'c1ed0000-0000-0000-0000-000000000001', 'First day',
             timestamp '2000-01-01 00:00' at time zone 'Pacific/Kiritimati', 'Pacific/Kiritimati') $$,
  'an organiser saves an event on 1 January 2000 at UTC+14');
select throws_ok(
  $$ insert into events (club_id, author_id, title, starts_at, timezone, recurrence_freq)
     values ('c1ed1111-0000-0000-0000-000000000001', 'c1ed0000-0000-0000-0000-000000000001',
             'Year typed short', '0026-12-26 09:00+00', 'UTC', 'weekly') $$,
  '23514', null, 'a weekly series starting in the year 26 is refused');
select throws_ok(
  $$ insert into events (club_id, author_id, title, starts_at, timezone)
     values ('c1ed1111-0000-0000-0000-000000000001', 'c1ed0000-0000-0000-0000-000000000001',
             'A second early', '1999-12-30 23:59:59+00', 'UTC') $$,
  '23514', null, 'a second before the floor is refused');
select throws_ok(
  $$ update events set starts_at = '1026-12-26 09:00+00' where id = 'c1ed2222-0000-0000-0000-000000000001' $$,
  '23514', null, 'an edit cannot move a start below the floor');
select throws_ok(
  $$ update events set starts_at = 'infinity', recurrence_freq = 'weekly' where id = 'c1ed2222-0000-0000-0000-000000000001' $$,
  '23514', null, 'an infinite start, which the series walk cannot expand, is refused');
select lives_ok(
  $$ update events set starts_at = '2026-12-26 09:00+00' where id = 'c1ed2222-0000-0000-0000-000000000001' $$,
  'the same edit to a real date saves');
reset role;

select is(
  (select starts_at from events where id = 'c1ed2222-0000-0000-0000-000000000001'),
  timestamptz '2026-12-26 09:00+00', 'and only the real date landed');
select ok(
  (select convalidated from pg_constraint
    where conname = 'events_starts_at_floor' and conrelid = 'public.events'::regclass),
  'the constraint is validated when no row is below it');

select * from finish();
rollback;
