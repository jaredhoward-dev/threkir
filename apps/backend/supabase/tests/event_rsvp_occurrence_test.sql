-- An RSVP names a date its event has (migration 20280626100000, decisions § 3386).
--
-- Pins: a client, an organiser and the service role are all refused an instant
-- the event does not have, on a one-off, a weekly, a counted and a
-- no-timezone series; a hidden event still answers with row security; a row on
-- file on a dropped date can be re-sent, declined, deleted and marked but not
-- changed; an organiser's edit carries RSVPs, stray ones included; a called-off
-- date keeps its own refusal; a seat bought before an edit is still given; and
-- nobody is promoted onto a dropped date.

begin;

select plan(44);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab3a0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab3aeeee-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.sign_in(n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.person(n), 'role', 'authenticated')::text, true);
$$;
-- The statement a client's RSVP sends.
create function pg_temp.rsvp(p_ev int, p_who int, p_at text, p_status text) returns text language sql immutable as $$
  select format(
    'insert into event_attendees (event_id, user_id, status, instance_start) values (%L, %L, %L, %L)
     on conflict (event_id, user_id, instance_start) do update set status = excluded.status',
    pg_temp.ev(p_ev), pg_temp.person(p_who), p_status, p_at);
$$;
create function pg_temp.answer(p_ev int, p_who int) returns text language sql stable as $$
  select string_agg(status || ' ' || to_char(instance_start at time zone 'UTC', 'MM-DD HH24:MI'), ', '
                    order by instance_start)
    from public.event_attendees where event_id = pg_temp.ev(p_ev) and user_id = pg_temp.person(p_who);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'p' || n || '@rsvpdate.local', '', now(), now()
  from generate_series(1, 5) n;

insert into clubs (id, owner_id, name, slug, is_public) values
  ('ab3acccc-0000-0000-0000-000000000001', pg_temp.person(1), 'Date Club', 'rsvpdate-club', true),
  ('ab3acccc-0000-0000-0000-000000000002', pg_temp.person(1), 'Hidden Date Club', 'rsvpdate-hidden', false);
insert into club_members (club_id, user_id, role, status) values
  ('ab3acccc-0000-0000-0000-000000000001', pg_temp.person(1), 'owner', 'active'),
  ('ab3acccc-0000-0000-0000-000000000002', pg_temp.person(1), 'owner', 'active')
on conflict do nothing;

-- 1 one-off, 2 weekly, 3 weekly twice, 4 weekly with no timezone, 5 hidden,
-- 6 one-off edited later, 7 weekly sold then cut short, 8 one place,
-- 9 monthly with no timezone.
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq, recurrence_count, capacity, is_public)
select pg_temp.ev(v.n), v.club::uuid, pg_temp.person(1), 'Event ' || v.n, '2031-06-07 09:00:00+00',
       v.tz, v.freq, v.cnt, v.cap, v.n <> 5
  from (values
    (1, 'ab3acccc-0000-0000-0000-000000000001', 'UTC', null,     null::int, null::int),
    (2, 'ab3acccc-0000-0000-0000-000000000001', 'UTC', 'weekly', null, null),
    (3, 'ab3acccc-0000-0000-0000-000000000001', 'UTC', 'weekly', 2,    null),
    (4, 'ab3acccc-0000-0000-0000-000000000001', null,  'weekly', null, null),
    (5, 'ab3acccc-0000-0000-0000-000000000002', 'UTC', null,     null, null),
    (6, 'ab3acccc-0000-0000-0000-000000000001', 'UTC', null,     null, null),
    (7, 'ab3acccc-0000-0000-0000-000000000001', 'UTC', 'weekly', null, null),
    (8, 'ab3acccc-0000-0000-0000-000000000001', 'UTC', null,     null, 1),
    (9, 'ab3acccc-0000-0000-0000-000000000001', null,  'monthly', 14, null)
  ) v(n, club, tz, freq, cnt, cap);

-- ── A runner, through the API ───────────────────────────────────────────────

select pg_temp.sign_in(2);
set local role authenticated;
select lives_ok(pg_temp.rsvp(1, 2, '2031-06-07 11:00:00+02', 'going'), 'a one-off takes an RSVP for its start, however spelled');
select throws_ok(pg_temp.rsvp(1, 2, '2099-01-01 03:17:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'a one-off refuses any other instant');
select throws_ok(pg_temp.rsvp(1, 2, '2031-06-07 09:00:01+00', 'maybe'), 'P0001', 'event_occurrence_not_found',
  'a second off included');
select throws_ok(pg_temp.rsvp(1, 2, '2031-06-14 09:00:00+00', 'declined'), 'P0001', 'event_occurrence_not_found',
  'and a new decline, which would be a row about nothing');
select lives_ok(pg_temp.rsvp(2, 2, '2031-06-21 09:00:00+00', 'going'), 'a weekly event takes a later week');
select throws_ok(pg_temp.rsvp(2, 2, '2031-06-22 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'but not the day after');
select throws_ok(pg_temp.rsvp(2, 2, '2031-05-31 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'nor a week before it began');
select lives_ok(pg_temp.rsvp(3, 2, '2031-06-14 09:00:00+00', 'going'), 'a series of two takes its second date');
select throws_ok(pg_temp.rsvp(3, 2, '2031-06-21 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'and refuses a third');
select lives_ok(pg_temp.rsvp(4, 2, '2031-06-14 09:00:00+00', 'going'), 'a series with no timezone takes its date');
select throws_ok(pg_temp.rsvp(4, 2, '2031-06-14 15:17:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'and refuses an hour it never runs at');
-- 09:00 UTC on the 7th is still the 6th in Hawaii and never the 8th.
select lives_ok(pg_temp.rsvp(9, 2, '2031-07-07 09:00:00+00', 'going'), 'a monthly series with no timezone takes its day of the month');
select lives_ok(pg_temp.rsvp(9, 2, '2031-12-07 10:00:00+00', 'going'), 'and the hour a clock change moves it');
select throws_ok(pg_temp.rsvp(9, 2, '2031-07-08 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'not the day after');
select throws_ok(pg_temp.rsvp(9, 2, '2031-07-07 13:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'nor another time that day');
select throws_ok(pg_temp.rsvp(9, 2, '2099-01-01 03:17:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'nor any instant at all');
select throws_ok(pg_temp.rsvp(9, 2, '2032-08-07 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'nor a month past its count');
select throws_ok(
  format($$ update event_attendees set instance_start = '2031-06-22 09:00:00+00'
             where event_id = %L and user_id = %L $$, pg_temp.ev(2), pg_temp.person(2)),
  '42501', null, 'a runner cannot walk a row onto another date at all');
select throws_ok(pg_temp.rsvp(5, 2, '2099-01-01 03:17:00+00', 'going'), '42501', null,
  'a hidden event answers with row security for a made-up date');
select throws_ok(pg_temp.rsvp(5, 2, '2031-06-07 09:00:00+00', 'going'), '42501', null,
  'exactly as it does for its real one');
reset role;
select ok(
  private.legacy_monthly_is_occurrence('2031-01-31 20:00:00+00', null, '2031-02-28 20:00:00+00')
  and private.legacy_monthly_is_occurrence('2031-01-31 20:00:00+00', null, '2031-03-01 20:00:00+00') = false
  and private.legacy_monthly_is_occurrence('2031-01-31 20:00:00+00', null, '2031-03-31 20:00:00+00')
  and private.legacy_monthly_is_occurrence('2031-01-31 06:00:00+00', null, '2031-03-01 06:00:00+00')
  and private.legacy_monthly_is_occurrence('2031-01-31 20:00:00+00', null, 'infinity') = false,
  'the 31st clamps to a short month''s end, in UTC and where the start is still the 30th, and infinity is no date');

-- ── Writers row security does not hold ──────────────────────────────────────

select pg_temp.sign_in(1);
set local role authenticated;
select throws_ok(pg_temp.rsvp(1, 1, '2031-06-08 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'the organiser is held to the event''s dates too');
reset role;
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select throws_ok(pg_temp.rsvp(1, 3, '2031-06-08 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'and so is the service role');
select lives_ok(pg_temp.rsvp(1, 3, '2031-06-07 09:00:00+00', 'going'), 'which can still seat someone on a real date');
select throws_ok(
  format($$ update event_attendees set instance_start = '2031-06-22 09:00:00+00'
             where event_id = %L and user_id = %L $$, pg_temp.ev(2), pg_temp.person(2)),
  'P0001', 'event_occurrence_not_found', 'nor can it walk a row onto a made-up date');
reset role;

-- ── A row on file on a date the event does not have ─────────────────────────

alter table event_attendees disable trigger event_attendees_occurrence_guard;
insert into event_attendees (event_id, user_id, status, instance_start) values
  (pg_temp.ev(1), pg_temp.person(4), 'going', '2031-09-01 03:17:00+00'),
  (pg_temp.ev(6), pg_temp.person(4), 'going', '2031-09-01 03:17:00+00');
alter table event_attendees enable trigger event_attendees_occurrence_guard;

select pg_temp.sign_in(4);
set local role authenticated;
select lives_ok(pg_temp.rsvp(1, 4, '2031-09-01 03:17:00+00', 'going'), 'the answer on file can be re-sent');
select throws_ok(pg_temp.rsvp(1, 4, '2031-09-01 03:17:00+00', 'maybe'), 'P0001', 'event_occurrence_not_found',
  'but not changed');
select pg_temp.sign_in(1);
select lives_ok(
  format($$ select mark_attendance(%L, %L, '2031-09-01 03:17:00+00', 'attended') $$, pg_temp.ev(1), pg_temp.person(4)),
  'the organiser can still mark it');
select pg_temp.sign_in(4);
select lives_ok(pg_temp.rsvp(1, 4, '2031-09-01 03:17:00+00', 'declined'), 'it can be declined');
select is(pg_temp.answer(1, 4), 'declined 09-01 03:17', 'which is stored');
select throws_ok(pg_temp.rsvp(1, 4, '2031-09-01 03:17:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'and not taken up again');
select lives_ok(
  format('delete from event_attendees where event_id = %L and user_id = %L', pg_temp.ev(1), pg_temp.person(4)),
  'and it can be deleted');
reset role;

-- ── The organiser moves the event ───────────────────────────────────────────

select pg_temp.sign_in(2);
set local role authenticated;
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(6), pg_temp.person(2), 'going', '2031-06-07 09:00:00+00');
select pg_temp.sign_in(1);
select lives_ok(
  format($$ update events set starts_at = '2031-06-08 10:30:00+00' where id = %L $$, pg_temp.ev(6)),
  'an edit is not refused over an RSVP on no date of the event');
select is(pg_temp.answer(6, 2), 'going 06-08 10:30', 'and it carries the RSVPs');
select pg_temp.sign_in(3);
select throws_ok(pg_temp.rsvp(6, 3, '2031-06-07 09:00:00+00', 'going'), 'P0001', 'event_occurrence_not_found',
  'a page still showing the old time is told the date is gone');
select lives_ok(pg_temp.rsvp(6, 3, '2031-06-08 10:30:00+00', 'going'), 'the new time takes the RSVP');

-- ── A called-off date ───────────────────────────────────────────────────────

select pg_temp.sign_in(1);
insert into event_exceptions (event_id, instance_start, cancelled_by)
values (pg_temp.ev(2), '2031-06-28 09:00:00+00', pg_temp.person(1));
select pg_temp.sign_in(3);
select throws_ok(pg_temp.rsvp(2, 3, '2031-06-28 09:00:00+00', 'going'), 'P0001', 'event_occurrence_called_off',
  'a called-off date is still the event''s: it keeps its own refusal');
select lives_ok(pg_temp.rsvp(2, 3, '2031-06-28 09:00:00+00', 'declined'), 'and still takes a decline');
reset role;

-- ── A seat already bought ───────────────────────────────────────────────────

set local "request.jwt.claims" = '{"role":"service_role"}';
insert into event_orders (id, event_id, instance_start, buyer_user_id, host_user_id, amount_cents, status, paid_at)
values ('ab3adddd-0000-0000-0000-000000000001', pg_temp.ev(7), '2031-06-14 09:00:00+00',
        pg_temp.person(2), pg_temp.person(1), 2000, 'paid', now());
-- One place, one going and one waiting, while the event still has the date.
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(8), pg_temp.person(2), 'going', '2031-06-07 09:00:00+00');
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(8), pg_temp.person(3), 'going', '2031-06-07 09:00:00+00');

-- Both events drop the date with the mover off, as an edit before it did.
alter table events disable trigger user;
update events set recurrence_count = 1 where id = pg_temp.ev(7);
update events set starts_at = '2031-06-10 09:00:00+00' where id = pg_temp.ev(8);
alter table events enable trigger user;

set local role service_role;
select throws_ok(
  format($$ insert into event_attendees (event_id, user_id, status, instance_start, order_id)
            values (%L, %L, 'going', '2031-06-14 09:00:00+00', 'ab3adddd-0000-0000-0000-000000000001') $$,
         pg_temp.ev(7), pg_temp.person(3)),
  '23514', 'event_order_backs_no_seat_here', 'a seat bought for a date the event has since dropped is not given to anyone else');
select lives_ok(
  format($$ insert into event_attendees (event_id, user_id, status, instance_start, order_id)
            values (%L, %L, 'going', '2031-06-14 09:00:00+00', 'ab3adddd-0000-0000-0000-000000000001') $$,
         pg_temp.ev(7), pg_temp.person(2)),
  'and is still given to its buyer');
reset role;

-- ── The waitlist on a dropped date ──────────────────────────────────────────

select is(pg_temp.answer(8, 3), 'waitlisted 06-07 09:00', 'fixture: one runner waits for the only place');
select pg_temp.sign_in(2);
set local role authenticated;
select lives_ok(
  format('delete from event_attendees where event_id = %L and user_id = %L', pg_temp.ev(8), pg_temp.person(2)),
  'leaving a date the event dropped is not refused');
reset role;
select is(pg_temp.answer(8, 3), 'waitlisted 06-07 09:00', 'and promotes nobody onto it');

select ok(
  not has_function_privilege('authenticated', 'private.event_attendees_occurrence_guard()', 'execute')
  and not has_function_privilege('anon', 'private.event_attendees_occurrence_guard()', 'execute'),
  'no client can call the guard');

select * from finish();
rollback;
