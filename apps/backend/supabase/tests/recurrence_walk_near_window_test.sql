-- Pins the walk in 20280618100000 (decisions § 3367) and 20280628130000
-- (§ 3409): private.recurrence_occurrences starts just before p_from instead of
-- at the series' first start, a count's earlier dates worked out and not
-- walked, and returns exactly what the full walk returned.
--
-- pg_temp.full_walk is the body 20270808000011 shipped, copied unchanged. Both
-- run over every combination of: zones with and without clock changes, one at
-- UTC+14 and a half-hour one; starts at 02:30 (inside a
-- spring-forward gap), 01:30 (inside a fall-back overlap), late evening and a
-- month's 29th, 30th and 31st; weekly, biweekly and monthly; one weekday, two
-- weekdays and the default; with and without an until-date and a count;
-- and windows opening before the start, on clock-change days, on an exact
-- occurrence, one second after it, and past the until-date.

begin;
set local statement_timeout = '60s';
select plan(12);

create function pg_temp.full_walk(
  p_starts_at timestamptz,
  p_freq      text,
  p_byday     text[],
  p_until     timestamptz,
  p_count     int,
  p_zone      text,
  p_from      timestamptz,
  p_to        timestamptz,
  p_max       int default null
)
returns setof timestamptz
language plpgsql
stable
set search_path = ''
as $$
declare
  v_codes    text[] := array['MO','TU','WE','TH','FR','SA','SU'];
  v_start    timestamptz := date_trunc('second', p_starts_at);
  v_local    timestamp := date_trunc('second', p_starts_at) at time zone p_zone;
  v_day0     date := (date_trunc('second', p_starts_at) at time zone p_zone)::date;
  v_tod      interval;
  v_last     date;
  v_byday    text[];
  v_step     int;
  v_anchor   date;
  v_day      date;
  v_at       timestamptz;
  v_produced bigint := 0;
  v_emitted  bigint := 0;
  v_i        int := 0;
  v_total    int;
  v_first_of date;
  v_budget   int;
begin
  if p_freq is null then
    if p_starts_at >= p_from and p_starts_at <= p_to then
      return next p_starts_at;
    end if;
    return;
  end if;
  if p_count is not null and p_count <= 0 then
    return;
  end if;

  v_tod := v_local - v_day0::timestamp;
  v_last := (least(p_to, coalesce(p_until, p_to)) at time zone p_zone)::date + 1;

  if p_freq = 'monthly' then
    v_budget := (extract(year from v_last)::int - extract(year from v_day0)::int) * 12
              + (extract(month from v_last)::int - extract(month from v_day0)::int) + 1;
    loop
      exit when p_count is not null and v_produced >= p_count;
      exit when v_i > v_budget;
      v_total := extract(month from v_day0)::int - 1 + v_i;
      v_first_of := make_date(extract(year from v_day0)::int + v_total / 12, v_total % 12 + 1, 1);
      v_day := v_first_of + (least(
        extract(day from v_day0)::int,
        ((v_first_of + interval '1 month')::date - v_first_of)
      ) - 1);
      v_at := case when v_day = v_day0 then v_start
                   else private.wallclock_instant(v_day + v_tod, p_zone) end;
      exit when p_until is not null and v_at > p_until;
      v_produced := v_produced + 1;
      exit when v_at > p_to;
      if v_at >= p_from then
        return next v_at;
        v_emitted := v_emitted + 1;
        exit when p_max is not null and v_emitted >= p_max;
      end if;
      v_i := v_i + 1;
    end loop;
    return;
  end if;

  v_byday := coalesce(nullif(p_byday, '{}'::text[]),
                      array[v_codes[extract(isodow from v_day0)::int]]);
  v_step := case when p_freq = 'biweekly' then 2 else 1 end;
  v_anchor := v_day0 - (extract(isodow from v_day0)::int - 1);
  v_day := v_day0;
  while v_day <= v_last loop
    if ((v_day - v_anchor) / 7) % v_step = 0
       and v_codes[extract(isodow from v_day)::int] = any (v_byday) then
      v_at := case when v_day = v_day0 then v_start
                   else private.wallclock_instant(v_day + v_tod, p_zone) end;
      if not ((p_until is not null and v_at > p_until) or v_at > p_to or v_at < v_start) then
        exit when p_count is not null and v_produced >= p_count;
        v_produced := v_produced + 1;
        if v_at >= p_from then
          return next v_at;
          v_emitted := v_emitted + 1;
          exit when p_max is not null and v_emitted >= p_max;
        end if;
      end if;
    end if;
    v_day := v_day + 1;
  end loop;
end;
$$;

create temp table series on commit drop as
select z.zone, s.wall at time zone z.zone as starts_at, f.freq, b.byday, u.until, c.cnt
  from (values ('UTC'), ('America/New_York'), ('Pacific/Auckland'), ('Asia/Kolkata'),
               ('Pacific/Kiritimati')) z(zone)
  cross join (values (timestamp '2022-10-30 02:30'), (timestamp '2023-01-31 01:30'),
                     (timestamp '2020-02-29 23:45:07'), (timestamp '2023-11-05 01:30')) s(wall)
  cross join (values ('weekly'), ('biweekly'), ('monthly')) f(freq)
  cross join (values (null::text[]), (array['SU']), (array['MO','SA'])) b(byday)
  cross join (values (null::timestamptz), (timestamptz '2024-03-10 07:00+00')) u(until)
  cross join (values (null::int), (30), (125)) c(cnt)
 where f.freq <> 'monthly' or b.byday is null;

create temp table windows on commit drop as
select w.at as p_from, w.at + interval '40 days' as p_to
  from (values (timestamptz '-infinity'), (timestamptz '2019-01-01 00:00+00'),
               (timestamptz '2020-03-08 07:30+00'), (timestamptz '2023-09-23 14:30+00'),
               (timestamptz '2024-02-29 12:00+00'), (timestamptz '2024-03-10 06:30+00'),
               (timestamptz '2024-03-10 07:30+00'), (timestamptz '2024-11-03 05:30+00'),
               (timestamptz '2024-11-03 06:30+00'), (timestamptz '2025-03-01 00:00+00')) w(at);
update windows set p_to = timestamptz '2023-06-01 00:00+00' where p_from = '-infinity';

create temp table walked on commit drop as
select s.*, w.p_from, w.p_to,
       array(select private.recurrence_occurrences(
         s.starts_at, s.freq, s.byday, s.until, s.cnt, s.zone, w.p_from, w.p_to)) as got,
       array(select pg_temp.full_walk(
         s.starts_at, s.freq, s.byday, s.until, s.cnt, s.zone, w.p_from, w.p_to)) as want
  from series s cross join windows w;

select is(
  (select count(*)::int from walked where got is distinct from want),
  0, 'the near-window walk returns what the full walk returned, in the same order');
select ok(
  (select bool_and(n > 0) from (
     select freq, zone, count(*) filter (where cardinality(want) > 0 and cnt is null and p_from > starts_at + interval '6 months') as n
       from walked group by freq, zone) x),
  'every zone and frequency has windows six months or more past the start that hold occurrences');
select ok(
  (select bool_and(n > 0) from (
     select freq, zone, count(*) filter (where cardinality(want) > 0 and cnt is not null and p_from > starts_at + interval '6 months') as n
       from walked group by freq, zone) x),
  'so does every zone and frequency with a count');
select ok(
  (select count(*) > 0 from walked w join walked f using (zone, starts_at, freq, p_from, p_to)
    where f.byday is not distinct from w.byday and f.until is null and w.until is null
      and f.cnt is null and w.cnt is not null
      and cardinality(w.want) between 1 and cardinality(f.want) - 1),
  'and some counts run out inside a window');
select ok(
  (select count(*) > 0 from walked where cardinality(want) = 0 and until is not null and p_from > until),
  'windows past the until-date are covered, and empty');

-- A window opening exactly on each occurrence keeps it; a second later drops it.
create temp table edges on commit drop as
select s.*, o.at
  from series s
  cross join lateral pg_temp.full_walk(
    s.starts_at, s.freq, s.byday, s.until, s.cnt, s.zone,
    '2024-02-20 00:00+00', '2024-04-15 00:00+00') as o(at)
 where s.cnt is null and s.until is null;
select ok((select count(*) > 100 from edges), 'the edge cases were built');
select is(
  (select count(*)::int from edges e
    where (select min(t) from private.recurrence_occurrences(
             e.starts_at, e.freq, e.byday, e.until, e.cnt, e.zone, e.at, e.at + interval '90 days', 1) t)
          is distinct from e.at),
  0, 'a window that opens on an occurrence returns it first');
select is(
  (select count(*)::int from edges e
    where exists (select 1 from private.recurrence_occurrences(
             e.starts_at, e.freq, e.byday, e.until, e.cnt, e.zone,
             e.at + interval '1 second', e.at + interval '90 days') t where t <= e.at)),
  0, 'a window that opens a second later does not');

-- Named cases, readable without the reference body.
select is(
  array(select private.recurrence_occurrences(
    '2020-01-31 12:00+00', 'monthly', null, null, null, 'UTC',
    '2025-02-01 00:00+00', '2025-04-30 23:00+00')),
  array['2025-02-28 12:00+00', '2025-03-31 12:00+00', '2025-04-30 12:00+00']::timestamptz[],
  'a monthly series on the 31st keeps its day after a short month');
select is(
  array(select private.recurrence_occurrences(
    '2020-01-06 07:00-05', 'biweekly', null, null, null, 'America/New_York',
    '2025-02-20 00:00+00', '2025-03-15 00:00+00')),
  array['2025-02-24 07:00-05', '2025-03-10 07:00-04']::timestamptz[],
  'a biweekly series keeps its week and its local time across a clock change five years on');

-- A NULL end once made a monthly walk run until the server died, so the
-- timeout is what fails here if the check goes.
set local statement_timeout = '10s';
select is(
  (select count(*)::int
     from (values ('weekly'), ('biweekly'), ('monthly')) f(freq)
     cross join (values (null::int), (5)) c(cnt)
     cross join (values (timestamptz '2025-01-01 00:00+00', null::timestamptz),
                        (null, '2025-06-01 00:00+00'),
                        (null, null),
                        ('2025-01-01 00:00+00', 'infinity'),
                        ('infinity', '2025-06-01 00:00+00'),
                        ('infinity', 'infinity'),
                        ('2025-01-01 00:00+00', '-infinity')) w(p_from, p_to)
     cross join lateral private.recurrence_occurrences(
       '2024-01-31 12:00+00', f.freq, null, null, c.cnt, 'UTC', w.p_from, w.p_to)),
  0, 'a series has no occurrences in a window with a NULL or infinite bound');
select is(
  array(select private.recurrence_occurrences(
    '2024-01-31 12:00+00', 'monthly', null, null, null, 'UTC', '-infinity', '2024-03-31 12:00+00')),
  array['2024-01-31 12:00+00', '2024-02-29 12:00+00', '2024-03-31 12:00+00']::timestamptz[],
  'a window from -infinity still starts at the first start, as the reschedule asks');

select * from finish();
rollback;
