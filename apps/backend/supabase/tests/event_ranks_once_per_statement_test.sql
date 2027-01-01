-- Pins migration 20280821100000: a race is ranked once per statement, whatever
-- the number of its results the statement writes, and the ranks are the same.
--
--   1.    Every rank trigger on event_results is a statement trigger.
--   2.    A sheet filed in one statement is ranked, each course by itself.
--   3.    One statement over two races ranks both.
--   4.    A corrected time renumbers the runners between.
--   5.    A change of anything else leaves the ranks and updated_at alone.
--   6.    Moving a result to another course ranks both courses.
--   7.    Deleting several in one statement closes the gaps.
--   8.    A did-not-finish loses its rank and the others move up.
--   9.    An upsert that adds one and corrects another ranks both.

begin;
select plan(9);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('e3685000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'ranks@evt.local', '', now(), now());
insert into clubs (id, owner_id, name, slug, is_public)
values ('e3685000-0000-0000-0000-0000000000c1', 'e3685000-0000-0000-0000-000000000001', 'Ranks', 'ranks-once', true);
insert into events (id, club_id, title, starts_at, author_id, is_public)
values ('e3685000-0000-0000-0000-0000000000e1', 'e3685000-0000-0000-0000-0000000000c1', 'Ranks A',
        now(), 'e3685000-0000-0000-0000-000000000001', true),
       ('e3685000-0000-0000-0000-0000000000e2', 'e3685000-0000-0000-0000-0000000000c1', 'Ranks B',
        now(), 'e3685000-0000-0000-0000-000000000001', true);
insert into event_courses (id, event_id, name, distance_m)
values ('e3685000-0000-0000-0000-0000000000d1', 'e3685000-0000-0000-0000-0000000000e1', 'Long', 10000),
       ('e3685000-0000-0000-0000-0000000000d2', 'e3685000-0000-0000-0000-0000000000e1', 'Short', 5000);

create function pg_temp.ranks(p_event text) returns text language sql as $$
  select string_agg(bib || '=' || coalesce(rank::text, '-'), ' ' order by bib)
    from event_results where event_id = ('e3685000-0000-0000-0000-0000000000' || p_event)::uuid;
$$;

select is(
  (select count(*)::int from pg_trigger
    where tgrelid = 'public.event_results'::regclass
      and tgname like 'event_results_rerank_%' and (tgtype & 1) = 0),
  3,
  'the three rank triggers fire once per statement'
);

insert into event_results (event_id, instance_start, bib, finisher_name, duration_s, distance_m, course_id)
values
  ('e3685000-0000-0000-0000-0000000000e1', '2026-07-04 10:00+00', 'A1', 'A1', 1300, 5000, 'e3685000-0000-0000-0000-0000000000d2'),
  ('e3685000-0000-0000-0000-0000000000e1', '2026-07-04 10:00+00', 'A2', 'A2', 1100, 5000, 'e3685000-0000-0000-0000-0000000000d2'),
  ('e3685000-0000-0000-0000-0000000000e1', '2026-07-04 10:00+00', 'A3', 'A3', 1200, 5000, 'e3685000-0000-0000-0000-0000000000d2'),
  ('e3685000-0000-0000-0000-0000000000e1', '2026-07-04 10:00+00', 'L1', 'L1', 3000, 10000, 'e3685000-0000-0000-0000-0000000000d1');
select is(pg_temp.ranks('e1'), 'A1=3 A2=1 A3=2 L1=1', 'a sheet is ranked, each course by itself');

insert into event_results (event_id, instance_start, bib, finisher_name, duration_s, distance_m, course_id)
values
  ('e3685000-0000-0000-0000-0000000000e1', '2026-07-04 10:00+00', 'A4', 'A4', 1000, 5000, 'e3685000-0000-0000-0000-0000000000d2'),
  ('e3685000-0000-0000-0000-0000000000e2', '2026-07-04 10:00+00', 'B1', 'B1', 900, 5000, null),
  ('e3685000-0000-0000-0000-0000000000e2', '2026-07-04 10:00+00', 'B2', 'B2', 800, 5000, null);
select is(pg_temp.ranks('e1') || ' | ' || pg_temp.ranks('e2'),
  'A1=4 A2=2 A3=3 A4=1 L1=1 | B1=2 B2=1', 'one statement over two races ranks both');

update event_results set duration_s = 950 where bib = 'A1';
select is(pg_temp.ranks('e1'), 'A1=1 A2=3 A3=4 A4=2 L1=1', 'a corrected time renumbers the runners between');

update event_results set updated_at = '2026-01-01';
update event_results set note = 'x' where bib = 'A1';
select is(
  (select count(*)::int from event_results where event_id = 'e3685000-0000-0000-0000-0000000000e1'
     and updated_at <> '2026-01-01'),
  0, 'a note ranks nobody again'
);

update event_results set course_id = 'e3685000-0000-0000-0000-0000000000d2' where bib = 'L1';
select is(pg_temp.ranks('e1'), 'A1=1 A2=3 A3=4 A4=2 L1=5', 'a result moved between courses is ranked in the new one');

delete from event_results where bib in ('A1', 'A2');
select is(pg_temp.ranks('e1'), 'A3=2 A4=1 L1=3', 'deleting several closes the gaps');

update event_results set finisher_status = 'dnf' where bib = 'A4';
select is(pg_temp.ranks('e1'), 'A3=1 A4=- L1=2', 'a did-not-finish has no rank and the others move up');

insert into event_results (event_id, instance_start, bib, finisher_name, duration_s, distance_m, course_id)
values
  ('e3685000-0000-0000-0000-0000000000e1', '2026-07-04 10:00+00', 'A5', 'A5', 700, 5000, 'e3685000-0000-0000-0000-0000000000d2'),
  ('e3685000-0000-0000-0000-0000000000e1', '2026-07-04 10:00+00', 'L1', 'L1', 600, 5000, 'e3685000-0000-0000-0000-0000000000d2')
on conflict (event_id, instance_start, bib) do update set duration_s = excluded.duration_s;
select is(pg_temp.ranks('e1'), 'A3=3 A4=- A5=2 L1=1', 'an upsert ranks what it added and what it corrected');

select * from finish();
rollback;
