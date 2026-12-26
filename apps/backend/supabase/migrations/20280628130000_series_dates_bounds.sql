-- The dates of a series, tightened and bounded (decisions § 3409).
--
-- ── 1. A weekly series with no timezone ──
--
-- private.is_event_occurrence held one only to its bounds and its time of day
-- within an hour, so a Tuesday passed on a Saturday run, and so did a date
-- past its count, for RSVPs, photos, races and orders. Clients expand such a
-- series in each reader's own zone, where three things depend on the zone: the
-- local date of the start, so the default weekday and the biweekly week, and
-- the hour a clock change moves an occurrence. An occurrence is always a whole
-- number of days after the start, so private.legacy_weekly_is_occurrence tries
-- the up to three local dates the start can have somewhere on earth, as
-- legacy_monthly_is_occurrence does (20280626100000), and holds each to the
-- weekdays, the week and the count. Every date a client offers in any zone
-- still passes. Rows on file are not checked again.
--
-- ── 2. A counted series is walked from its window ──
--
-- private.recurrence_occurrences started a series with a count at its first
-- start, because what is left of the count depends on what came before. The
-- number before is arithmetic: private.recurrence_dates_through, lifted out of
-- recurrence_is_occurrence, which now calls it. The set returned is unchanged.
--
-- ── 3. An RSVP years ahead and a block ──
--
-- A blocked runner with an RSVP ahead keeps a posted run's page (§ 3367), and
-- a weekly run with no end has a date in 2099. Such an RSVP now counts only up
-- to 366 days after the block, or after the run's first start when that is
-- later. That is as far as the app's date pickers and post_group_run reach, so
-- everybody who answered in the app keeps the meeting point and the way out.
-- It is measured from the block and not from today, so RSVPs planted for every
-- year to come do not each take over from the last. The RSVP itself is kept.
--
-- ── 4. A group run that was called off ──
--
-- private.run_chose_global_segment counted a going runner's time in the window
-- of a group run that had been called off. The time is still the runner's and
-- Add to board still puts it on the board, but nobody going to a run that is
-- off has chosen its course, and the phone, which leaves such runs out, says
-- "Not on the board". A run called off after the time started still counts:
-- the runner was at it, and the phone read its list before then.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL only: no table is locked, scanned or rewritten, no signature
-- changes and no generated type moves.

set local lock_timeout = '5s';

-- How many dates a weekly (p_step 1) or biweekly (2) series has from its
-- start's local date to p_day, both included. Weeks count from the Monday of
-- p_day0.
create function private.recurrence_dates_through(
  p_day0  date,
  p_byday text[],
  p_step  int,
  p_day   date
)
returns bigint
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_codes  text[] := array['MO','TU','WE','TH','FR','SA','SU'];
  v_anchor date := p_day0 - (extract(isodow from p_day0)::int - 1);
  v_n      bigint := 0;
  v_first  date;
begin
  for v_i in 1..7 loop
    continue when not (v_codes[v_i] = any (p_byday));
    v_first := p_day0 + ((v_i - extract(isodow from p_day0)::int + 7) % 7);
    v_first := v_first + 7 * (((v_first - v_anchor) / 7) % p_step);
    if v_first <= p_day then
      v_n := v_n + (p_day - v_first) / (7 * p_step) + 1;
    end if;
  end loop;
  return v_n;
end;
$$;

revoke execute on function private.recurrence_dates_through(date, text[], int, date)
  from public, anon, authenticated;

-- Body from 20270808000011 with the count lifted out.
create or replace function private.recurrence_is_occurrence(
  p_starts_at timestamptz,
  p_freq      text,
  p_byday     text[],
  p_until     timestamptz,
  p_count     int,
  p_zone      text,
  p_instance  timestamptz
)
returns boolean
language plpgsql
stable
set search_path = ''
as $$
declare
  v_codes  text[] := array['MO','TU','WE','TH','FR','SA','SU'];
  v_start  timestamptz := date_trunc('second', p_starts_at);
  v_day0   date;
  v_tod    interval;
  v_byday  text[];
  v_step   int;
  v_anchor date;
  v_cand   date;
  v_day    date;
  v_months int;
begin
  if p_instance is null then
    return false;
  end if;
  if p_freq is null then
    return p_instance = p_starts_at;
  end if;
  if p_instance < v_start
     or (p_until is not null and p_instance > p_until)
     or p_instance <> date_trunc('second', p_instance)
     or (p_count is not null and p_count <= 0) then
    return false;
  end if;

  v_day0 := (v_start at time zone p_zone)::date;
  v_tod := (v_start at time zone p_zone) - v_day0::timestamp;
  v_cand := (p_instance at time zone p_zone)::date;
  v_byday := coalesce(nullif(p_byday, '{}'::text[]),
                      array[v_codes[extract(isodow from v_day0)::int]]);
  v_step := case when p_freq = 'biweekly' then 2 else 1 end;
  v_anchor := v_day0 - (extract(isodow from v_day0)::int - 1);

  foreach v_day in array array[v_cand, v_cand - 1] loop
    continue when v_day < v_day0;
    continue when p_instance <> case when v_day = v_day0 then v_start
                                     else private.wallclock_instant(v_day + v_tod, p_zone) end;
    if p_freq = 'monthly' then
      v_months := (extract(year from v_day)::int - extract(year from v_day0)::int) * 12
                + (extract(month from v_day)::int - extract(month from v_day0)::int);
      continue when extract(day from v_day)::int <> least(
        extract(day from v_day0)::int,
        extract(day from ((date_trunc('month', v_day::timestamp) + interval '1 month')::date - 1))::int
      );
      return p_count is null or v_months + 1 <= p_count;
    end if;

    continue when not (v_codes[extract(isodow from v_day)::int] = any (v_byday));
    continue when ((v_day - v_anchor) / 7) % v_step <> 0;
    if p_count is null then
      return true;
    end if;
    -- Counted, never walked: every eligible local date from the start date to
    -- v_day is an occurrence no later than p_instance.
    return private.recurrence_dates_through(v_day0, v_byday, v_step, v_day) <= p_count;
  end loop;
  return false;
end;
$$;

-- Body from 20280618100000; a counted series starts near its window too.
create or replace function private.recurrence_occurrences(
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
  v_near     date;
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
  if p_from is null or p_to is null or not isfinite(p_to)
     or p_from = 'infinity' or p_until = '-infinity' then
    return;
  end if;

  v_tod := v_local - v_day0::timestamp;
  v_last := (least(p_to, coalesce(p_until, p_to)) at time zone p_zone)::date + 1;
  v_near := case when p_from > p_starts_at
                 then (p_from at time zone p_zone)::date - 3 end;

  if p_freq = 'monthly' then
    v_i := greatest(0,
      (extract(year from v_near)::int - extract(year from v_day0)::int) * 12
      + (extract(month from v_near)::int - extract(month from v_day0)::int) - 1);
    v_produced := v_i;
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
  v_day := greatest(v_day0, v_near);
  if p_count is not null then
    v_produced := private.recurrence_dates_through(v_day0, v_byday, v_step, v_day - 1);
  end if;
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

create function private.legacy_weekly_is_occurrence(
  p_starts_at timestamptz,
  p_freq      text,
  p_byday     text[],
  p_count     int,
  p_instance  timestamptz
)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_codes text[] := array['MO','TU','WE','TH','FR','SA','SU'];
  v_start timestamp := date_trunc('second', p_starts_at) at time zone 'UTC';
  v_tod   interval := v_start - date_trunc('day', v_start);
  v_step  int := case when p_freq = 'biweekly' then 2 else 1 end;
  v_secs  numeric;
  v_days  int;
  v_day0  date;
  v_day   date;
  v_byday text[];
begin
  if not isfinite(p_instance) then
    return false;
  end if;
  v_secs := extract(epoch from p_instance - date_trunc('second', p_starts_at));
  v_days := round(v_secs / 86400);
  if v_days < 0 or abs(v_secs - v_days * 86400::numeric) > 3600 then
    return false;
  end if;
  -- k: the reader's local date of the start, in days from the UTC one. Zones
  -- run from UTC-12 to UTC+14.
  for k in -1..1 loop
    continue when (k = -1 and v_tod >= interval '12 hours')
               or (k = 1 and v_tod < interval '10 hours');
    v_day0 := v_start::date + k;
    v_day := v_day0 + v_days;
    v_byday := coalesce(nullif(p_byday, '{}'::text[]),
                        array[v_codes[extract(isodow from v_day0)::int]]);
    continue when not (v_codes[extract(isodow from v_day)::int] = any (v_byday));
    continue when ((v_day - (v_day0 - (extract(isodow from v_day0)::int - 1))) / 7) % v_step <> 0;
    if p_count is null
       or private.recurrence_dates_through(v_day0, v_byday, v_step, v_day) <= p_count then
      return true;
    end if;
  end loop;
  return false;
end;
$$;

revoke execute on function private.legacy_weekly_is_occurrence(timestamptz, text, text[], int, timestamptz)
  from public, anon, authenticated;

-- Body from 20280626100000 with the weekly rule of a series with no timezone.
create or replace function private.is_event_occurrence(
  p_event_id     uuid,
  p_instance     timestamptz,
  p_allow_legacy boolean default true
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  e           record;
  v_start_sec timestamptz;
  v_zone      text;
begin
  if p_event_id is null or p_instance is null then
    return false;
  end if;

  select starts_at, recurrence_freq, recurrence_byday, recurrence_until,
         recurrence_count, timezone
    into e
    from public.events
   where id = p_event_id;
  if not found then
    return false;
  end if;

  if e.recurrence_freq is null then
    return p_instance = e.starts_at;
  end if;

  if e.timezone is null then
    v_start_sec := date_trunc('second', e.starts_at);
    if p_instance < v_start_sec
       or (e.recurrence_until is not null and p_instance > e.recurrence_until) then
      return false;
    end if;
    if e.recurrence_freq = 'monthly' then
      return private.legacy_monthly_is_occurrence(e.starts_at, e.recurrence_count, p_instance);
    end if;
    return private.legacy_weekly_is_occurrence(
      e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_count, p_instance);
  end if;

  v_zone := private.recurrence_zone(e.timezone);
  if private.recurrence_is_occurrence(e.starts_at, e.recurrence_freq, e.recurrence_byday,
       e.recurrence_until, e.recurrence_count, v_zone, p_instance) then
    return true;
  end if;
  return p_allow_legacy
     and v_zone <> 'UTC'
     and private.recurrence_utc_clock_accepted()
     and private.recurrence_is_occurrence(e.starts_at, e.recurrence_freq, e.recurrence_byday,
           e.recurrence_until, e.recurrence_count, 'UTC', p_instance);
end;
$$;

-- Body from 20280626100000 plus the horizon.
create or replace function private.posted_run_blocked_for(
  p_event_id uuid,
  p_host_id  uuid,
  p_user_id  uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.posted_run_block_covers(p_host_id, p_user_id)
     and not exists (
       select 1
         from public.event_attendees a
         join public.events e on e.id = a.event_id
        where a.event_id = p_event_id
          and a.user_id = p_user_id
          and a.status in ('going', 'maybe', 'waitlisted')
          and a.instance_start >= now() - interval '24 hours'
          and a.instance_start <= interval '366 days' + greatest(e.starts_at, (
                select min(b.created_at)
                  from public.user_blocks b
                 where (b.blocker_id = p_host_id and b.blocked_id = p_user_id)
                    or (b.blocker_id = p_user_id and b.blocked_id = p_host_id)))
          and private.is_event_occurrence(a.event_id, a.instance_start)
     );
$$;

-- Body from 20280225100000 plus the called-off check.
create or replace function private.run_chose_global_segment(
  p_run_id uuid,
  p_global_segment_id uuid,
  p_started_at timestamptz default null
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select not exists (
           select 1 from public.park_courses pc
            where pc.global_segment_id = p_global_segment_id
         )
      or exists (
           select 1
             from public.runs r
             join public.park_courses pc on pc.global_segment_id = p_global_segment_id
            where r.id = p_run_id
              and (
                (r.route_id is not null and r.route_id = pc.route_id)
                or exists (
                  select 1 from public.events ev
                   where ev.id = r.event_id
                     and ev.park_course_id = pc.id
                )
                or exists (
                  select 1
                    from public.events ev
                    join public.event_attendees a
                      on a.event_id = ev.id
                     and a.user_id = r.user_id
                     and a.status = 'going'
                   where ev.park_course_id = pc.id
                     and coalesce(p_started_at, r.started_at)
                           >= a.instance_start - private.event_course_times_before()
                     and coalesce(p_started_at, r.started_at)
                           <  a.instance_start + private.event_course_times_after()
                     and not exists (
                       select 1 from public.event_exceptions x
                        where x.event_id = a.event_id
                          and x.instance_start = a.instance_start
                          and x.cancelled_at <= coalesce(p_started_at, r.started_at)
                     )
                )
              )
         );
$$;

comment on function private.run_chose_global_segment(uuid, uuid, timestamptz) is
  'Whether a run chose the park course on a catalogue segment: its route_id is the course''s route, its event_id is an event that names the course, or its runner is going to an occurrence of such an event, not called off by then, and p_started_at (the effort''s start; the run''s when null) is in event_course_times'' window of it. True for a segment that is no park course. Decisions § 3095, § 3409.';
