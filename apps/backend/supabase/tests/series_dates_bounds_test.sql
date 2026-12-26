-- The dates of a series, tightened and bounded (migration 20280628130000,
-- decisions § 3409).
--
-- Pins: a weekly series with no timezone refuses a weekday, a week or a count
-- it does not have and takes what a reader in any zone is offered; a series
-- with a count gives the same dates from a window years on; a planted RSVP
-- keeps a posted run open to a blocked runner no further than 366 days past
-- the block or the first start; and a group run called off before a time
-- started does not choose its course for that time.
--
-- The case marked "needs 20280628100000" fails without that migration: the
-- mover before it adds the start's delta to every row of such a series.
-- The shared vectors (event_occurrence_vectors_test.sql) hold the date rules
-- to the clients, and recurrence_walk_near_window_test.sql the walk.

begin;

select plan(29);

create function pg_temp.person(n int) returns uuid language sql immutable as $$
  select ('ab3f0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.ev(n int) returns uuid language sql immutable as $$
  select ('ab3feeee-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.has_date(n int, p_at timestamptz) returns boolean language sql stable as $$
  select private.is_event_occurrence(pg_temp.ev(n), p_at);
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.person(n), 'authenticated', 'authenticated', 'p' || n || '@seriesdates.local', '', now(), now()
  from generate_series(1, 3) n;

insert into clubs (id, owner_id, name, slug, is_public)
values ('ab3fcccc-0000-0000-0000-000000000001', pg_temp.person(1), 'Series Dates Club', 'series-dates-club', true);

-- 2031-06-07 is a Saturday. At 12:00 UTC the start is Saturday everywhere from
-- UTC-12 to below UTC+12 and Sunday from there to UTC+14.
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq, recurrence_byday, recurrence_count, is_public)
select pg_temp.ev(v.n), 'ab3fcccc-0000-0000-0000-000000000001', pg_temp.person(1), 'Series ' || v.n,
       '2031-06-07 12:00:00+00', null, v.freq, v.byday, v.cnt, true
  from (values
    (1, 'weekly',   null::text[],       null::int),
    (2, 'weekly',   array['SA'],        3),
    (3, 'biweekly', array['SA'],        null),
    (4, 'biweekly', array['SA', 'TU'],  3),
    (5, 'weekly',   array['SA'],        null)
  ) v(n, freq, byday, cnt);

-- ── A weekly series with no timezone ────────────────────────────────────────

select ok(pg_temp.has_date(1, '2031-06-07 12:00:00+00') and pg_temp.has_date(1, '2031-06-28 12:00:00+00'),
  'its start and a later week are dates of it');
select ok(pg_temp.has_date(1, '2031-11-29 13:00:00+00') and pg_temp.has_date(1, '2031-11-29 11:00:00+00'),
  'and so is the hour either way a clock change moves it');
select ok(not pg_temp.has_date(1, '2031-06-10 12:00:00+00'), 'a Tuesday is not');
select ok(not pg_temp.has_date(1, '2031-06-28 14:00:00+00'), 'nor two hours late');
select ok(not pg_temp.has_date(1, '2031-05-31 12:00:00+00'), 'nor a week before it began');
select ok(not pg_temp.has_date(1, 'infinity'), 'nor infinity');
select ok(pg_temp.has_date(5, '2031-06-13 12:00:00+00'),
  'a Friday noon is Saturday to a reader at UTC+14, whose picker offers it');
select ok(not pg_temp.has_date(5, '2031-06-15 12:00:00+00'), 'a Sunday noon is Saturday nowhere');
select ok(pg_temp.has_date(2, '2031-06-21 12:00:00+00') and not pg_temp.has_date(2, '2031-06-28 12:00:00+00'),
  'a series of three has its third Saturday and no fourth');
select ok(not pg_temp.has_date(3, '2031-06-14 12:00:00+00') and pg_temp.has_date(3, '2031-06-21 12:00:00+00'),
  'a biweekly one skips the week between');
-- Week of 2 June: SA 7. Week of 16 June: TU 17, SA 21. Then TU 1 July.
select ok(pg_temp.has_date(4, '2031-06-21 12:00:00+00') and not pg_temp.has_date(4, '2031-07-01 12:00:00+00'),
  'and counts its dates over the weeks it runs');

select throws_ok(
  format($$ insert into event_attendees (event_id, user_id, status, instance_start)
            values (%L, %L, 'going', '2031-06-10 12:00:00+00') $$, pg_temp.ev(1), pg_temp.person(2)),
  'P0001', 'event_occurrence_not_found', 'an RSVP to the Tuesday is refused');
select lives_ok(
  format($$ insert into event_attendees (event_id, user_id, status, instance_start)
            values (%L, %L, 'going', '2031-06-14 12:00:00+00') $$, pg_temp.ev(5), pg_temp.person(2)),
  'one to the Saturday is taken');

-- needs 20280628100000
update events set starts_at = '2031-06-08 12:00:00+00' where id = pg_temp.ev(5);
select is(
  (select array_agg(private.is_event_occurrence(event_id, instance_start))
     from event_attendees where event_id = pg_temp.ev(5)),
  array[true], 'a Saturday series whose start moves to the Sunday keeps its RSVP on a date it has');

-- ── A counted series from a window years on ─────────────────────────────────

select is(
  array(select private.recurrence_occurrences(
    '2020-01-06 07:00-05', 'weekly', array['MO', 'TH'], null, 540, 'America/New_York',
    '2025-02-24 00:00+00', '2026-01-01 00:00+00')),
  array['2025-02-24 07:00-05', '2025-02-27 07:00-05', '2025-03-03 07:00-05', '2025-03-06 07:00-05']::timestamptz[],
  'a series of 540 ends on its 540th date');
select is(
  array(select private.recurrence_occurrences(
    '2020-01-31 12:00+00', 'monthly', null, null, 62, 'UTC', '2025-01-01 00:00+00', '2026-01-01 00:00+00')),
  array['2025-01-31 12:00+00', '2025-02-28 12:00+00']::timestamptz[],
  'and a monthly one of 62 on its 62nd');
select is(
  (select count(*)::int from private.recurrence_occurrences(
    '2020-01-06 07:00-05', 'weekly', null, null, 10, 'America/New_York', '2025-01-01 00:00+00', '2026-01-01 00:00+00')),
  0, 'one that ran out has none left');

-- ── An RSVP far ahead and a block ───────────────────────────────────────────

-- 6 weekly since 2025; 7 a one-off three years from now.
insert into events (id, club_id, author_id, title, starts_at, timezone, recurrence_freq, is_public) values
  (pg_temp.ev(6), 'ab3fcccc-0000-0000-0000-000000000001', pg_temp.person(1), 'Series 6', '2025-01-04 09:00:00+00', 'UTC', 'weekly', true),
  (pg_temp.ev(7), 'ab3fcccc-0000-0000-0000-000000000001', pg_temp.person(1), 'Series 7',
   date_trunc('day', now()) + interval '1100 days', 'UTC', null, true);
insert into user_blocks (blocker_id, blocked_id, created_at)
values (pg_temp.person(1), pg_temp.person(3), now() - interval '10 days');

-- The first Saturday of series 6 after p_at.
create function pg_temp.saturday_after(p_at timestamptz) returns timestamptz language sql stable as $$
  select min(d) from generate_series(timestamptz '2025-01-04 09:00:00+00', p_at + interval '8 days', interval '7 days') d
   where d > p_at;
$$;
create function pg_temp.blocked(n int) returns boolean language sql stable as $$
  select private.posted_run_blocked_for(pg_temp.ev(n), pg_temp.person(1), pg_temp.person(3));
$$;

select ok(pg_temp.blocked(6), 'fixture: a blocked runner with no RSVP is kept out');
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(6), pg_temp.person(3), 'going', pg_temp.saturday_after(now() - interval '10 days' + interval '366 days'));
select ok(pg_temp.blocked(6), 'an RSVP more than 366 days after the block does not let them in');
insert into user_blocks (blocker_id, blocked_id, created_at)
values (pg_temp.person(3), pg_temp.person(1), now());
select ok(pg_temp.blocked(6), 'nor does the runner blocking the host later move that day on');
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(6), pg_temp.person(3), 'going', pg_temp.saturday_after(now() - interval '10 days' + interval '358 days'));
select ok(not pg_temp.blocked(6), 'one inside it does');
insert into event_attendees (event_id, user_id, status, instance_start)
select id, pg_temp.person(3), 'going', starts_at from events where id = pg_temp.ev(7);
select ok(not pg_temp.blocked(7), 'and so does the only date of a run that starts later than that');

-- ── A group run that was called off ─────────────────────────────────────────

insert into global_segments (id, name, waypoints, distance_m, is_active)
values ('ab3f1111-0000-0000-0000-0000000000d1', 'Series Dates Loop',
        '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true);
insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('ab3f1111-0000-0000-0000-0000000000a1', 'series-dates-park', 'Series Dates Park',
        'state', 'US-VA', 'US', 'America/New_York', true);
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
values ('ab3f1111-0000-0000-0000-0000000000c1', 'ab3f1111-0000-0000-0000-0000000000a1',
        'ab3f1111-0000-0000-0000-0000000000d1', 'series-dates-loop', 'loop', 'osm');
insert into events (id, club_id, author_id, title, starts_at, timezone, is_public, park_course_id)
values (pg_temp.ev(8), 'ab3fcccc-0000-0000-0000-000000000001', pg_temp.person(1), 'Series 8',
        '2026-10-17 13:00:00+00', 'UTC', true, 'ab3f1111-0000-0000-0000-0000000000c1');
insert into event_attendees (event_id, user_id, status, instance_start)
values (pg_temp.ev(8), pg_temp.person(2), 'going', '2026-10-17 13:00:00+00');
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type)
values ('ab3f2222-0000-0000-0000-000000000001', pg_temp.person(2), '2026-10-17 12:50:00+00', 5000, 1200, 'app', 'run');

create function pg_temp.chose(p_at timestamptz) returns boolean language sql stable as $$
  select private.run_chose_global_segment(
    'ab3f2222-0000-0000-0000-000000000001', 'ab3f1111-0000-0000-0000-0000000000d1', p_at);
$$;

select ok(pg_temp.chose('2026-10-17 13:05:00+00'), 'fixture: a going runner''s time in the window chose the course');
insert into event_exceptions (event_id, instance_start, cancelled_by, cancelled_at)
values (pg_temp.ev(8), '2026-10-17 13:00:00+00', pg_temp.person(1), '2026-10-17 11:00:00+00');
select ok(not pg_temp.chose('2026-10-17 13:05:00+00'), 'not once the run was called off that morning');
select ok(not pg_temp.chose(null), 'read by the run''s own start as well');
update event_exceptions set cancelled_at = '2026-10-17 15:00:00+00' where event_id = pg_temp.ev(8);
select ok(pg_temp.chose('2026-10-17 13:05:00+00'), 'a run called off after the time started still counts');
update event_exceptions set cancelled_at = '2026-10-17 11:00:00+00' where event_id = pg_temp.ev(8);
update runs set event_id = pg_temp.ev(8) where id = 'ab3f2222-0000-0000-0000-000000000001';
select ok(pg_temp.chose('2026-10-17 13:05:00+00'), 'and a run filed under the event names the course itself');

select ok(
  not has_function_privilege('authenticated', 'private.legacy_weekly_is_occurrence(timestamptz, text, text[], int, timestamptz)', 'execute')
  and not has_function_privilege('anon', 'private.recurrence_dates_through(date, text[], int, date)', 'execute')
  and not has_function_privilege('authenticated', 'private.run_chose_global_segment(uuid, uuid, timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'private.posted_run_blocked_for(uuid, uuid, uuid)', 'execute'),
  'no client can call the helpers, and the replaced functions keep their grants');
select ok(
  has_function_privilege('service_role', 'private.run_chose_global_segment(uuid, uuid, timestamptz)', 'execute'),
  'the scorer still can');

select * from finish();
rollback;
