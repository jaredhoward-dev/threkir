-- Explore's Events layer (issue #1596): public club events inside the map's
-- view, pinned at the club's public point.
--
-- One row per event. The pin and the bbox test are the CLUB's
-- location_point; events.meet_lat / meet_lng stay revoked from anon and
-- authenticated (20260723_001, 20260806_001) and are not read here. Public,
-- not shadow-hidden clubs and public events only. An event counts while it
-- has an occurrence ahead within p_days: a one-off by its starts_at, a series
-- by its next occurrence, computed here so a series that has ended (by
-- recurrence_until or by recurrence_count) is dropped before the cap rather
-- than taking a place under it. An occurrence the organiser called off
-- (an event_exceptions row) is not a next occurrence: the series' next date
-- is the first one not cancelled, and an event whose every occurrence in the
-- window is cancelled is dropped. The client still expands a series itself
-- with the recurrence parity pair (web social/recurrence.ts, mobile
-- recurrence.dart), which is why the recurrence columns come back, with
-- cancelled_starts, the called-off occurrences from now on, so it skips the
-- same dates.
--
-- The cap applies after ordering by that next occurrence, soonest first, so
-- a dense view keeps the events that are coming up rather than whichever
-- clubs sort first by uuid. The clients group rows by club through a map, so
-- they do not rely on club order.
--
-- SECURITY INVOKER, as search_public_events is: everything it reads is
-- already readable by anon under RLS and the column grants, so a signed-out
-- reader gets the same rows a signed-in one does (event_exceptions is
-- readable by anon for a public club's event, 20261019_001). The one
-- privileged step is
-- the next-occurrence arithmetic, private.public_event_next_occurrence, a
-- SECURITY DEFINER wrapper over private.recurrence_occurrences that takes
-- only the event's own (already readable) columns as arguments and reads no
-- table, so granting it to anon exposes nothing.
--
-- Creating a function takes no lock on any table (migration_locks.md).

set search_path = public, extensions;

-- The first occurrence of a series (or the one-off itself) at or after
-- p_from and no later than p_to that is not in p_skip (the cancelled
-- occurrences), by the same rule as private.event_occurrences (a series with
-- no timezone has none). Arguments only: no table is read. At most
-- cardinality(p_skip) occurrences can be skipped, so expanding one more than
-- that is enough to find the first one left.
create or replace function private.public_event_next_occurrence(
  p_starts_at timestamptz,
  p_freq      text,
  p_byday     text[],
  p_until     timestamptz,
  p_count     integer,
  p_timezone  text,
  p_from      timestamptz,
  p_to        timestamptz,
  p_skip      timestamptz[]
)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_freq is null then
      case when p_starts_at >= p_from and p_starts_at <= p_to
                and not p_starts_at = any(coalesce(p_skip, '{}'))
           then p_starts_at end
    when p_timezone is null then null
    else (
      select min(o.at)
        from private.recurrence_occurrences(
          p_starts_at, p_freq, p_byday, p_until, p_count,
          private.recurrence_zone(p_timezone), p_from, p_to,
          coalesce(cardinality(p_skip), 0) + 1) as o(at)
       where not o.at = any(coalesce(p_skip, '{}'))
    )
  end;
$$;

revoke execute on function private.public_event_next_occurrence(
  timestamptz, text, text[], timestamptz, integer, text, timestamptz, timestamptz, timestamptz[]
) from public, anon;
grant execute on function private.public_event_next_occurrence(
  timestamptz, text, text[], timestamptz, integer, text, timestamptz, timestamptz, timestamptz[]
) to anon, authenticated, service_role;

create or replace function public_events_in_bbox(
  p_min_lng double precision,
  p_min_lat double precision,
  p_max_lng double precision,
  p_max_lat double precision,
  p_limit integer default 200,
  p_days integer default 183
)
returns table (
  id uuid,
  title text,
  category text,
  starts_at timestamptz,
  timezone text,
  duration_min integer,
  recurrence_freq text,
  recurrence_byday text[],
  recurrence_until timestamptz,
  recurrence_count integer,
  cancelled_starts timestamptz[],
  club_id uuid,
  club_name text,
  club_slug text,
  lng double precision,
  lat double precision
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  with candidates as (
    select
      e.id,
      e.title,
      e.category,
      e.starts_at,
      e.timezone,
      e.duration_min,
      e.recurrence_freq,
      e.recurrence_byday,
      e.recurrence_until,
      e.recurrence_count,
      x.cancelled_starts,
      c.id as club_id,
      c.name as club_name,
      c.slug as club_slug,
      ST_X(c.location_point::geometry) as lng,
      ST_Y(c.location_point::geometry) as lat,
      private.public_event_next_occurrence(
        e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_until,
        e.recurrence_count, e.timezone, now(),
        now() + make_interval(days => least(greatest(coalesce(p_days, 183), 1), 366)),
        x.cancelled_starts
      ) as next_at
    from events e
    join clubs c
      on c.id = e.club_id
     and c.is_public = true
     and c.shadow_hidden = false
     and c.location_point is not null
    cross join lateral (
      select coalesce(array_agg(q.instance_start order by q.instance_start), '{}') as cancelled_starts
        from event_exceptions q
       where q.event_id = e.id
         and q.instance_start >= now()
    ) x
    where e.is_public = true
      and c.location_point::geometry
          && ST_MakeEnvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326)
      and (e.recurrence_freq is not null or e.starts_at >= now())
      and (e.recurrence_until is null or e.recurrence_until >= now())
  )
  select
    k.id, k.title, k.category, k.starts_at, k.timezone, k.duration_min,
    k.recurrence_freq, k.recurrence_byday, k.recurrence_until, k.recurrence_count,
    k.cancelled_starts, k.club_id, k.club_name, k.club_slug, k.lng, k.lat
  from candidates k
  where k.next_at is not null
  order by k.next_at, k.id
  limit least(greatest(coalesce(p_limit, 200), 1), 500);
$$;

comment on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) is
  'Explore''s Events layer (issue #1596): public events of public, not '
  'shadow-hidden clubs whose public location_point is inside the bbox, pinned '
  'at that point. Events with an uncancelled occurrence within p_days (a '
  'series that has ended by date or count is dropped), soonest next '
  'occurrence first, then capped; the client expands a series itself, '
  'skipping cancelled_starts. The meeting point is never '
  'read. Security invoker, anon-safe.';

revoke execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) from public;
grant execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) to anon, authenticated;
