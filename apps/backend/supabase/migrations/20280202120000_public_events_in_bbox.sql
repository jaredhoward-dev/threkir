-- Explore's Events layer (issue #1596): public club events inside the map's
-- view, pinned at the club's public point.
--
-- One row per event. The pin and the bbox test are the CLUB's
-- location_point; events.meet_lat / meet_lng stay revoked from anon and
-- authenticated (20260723_001, 20260806_001) and are not read here. Public,
-- not shadow-hidden clubs and public events only. A one-off counts while it
-- is still ahead (within p_days); a recurring series counts while it has not
-- ended by recurrence_until, and the client expands it to its next
-- occurrence with the recurrence parity pair (web social/recurrence.ts,
-- mobile recurrence.dart), which is why the recurrence columns come back.
-- A series ended by recurrence_count comes back too and the client drops it
-- when nothing is left to expand.
--
-- SECURITY INVOKER, as search_public_events is: everything it reads is
-- already readable by anon under RLS and the column grants, so a signed-out
-- reader gets the same rows a signed-in one does. Rows come back in club
-- order so the client's per-club grouping is a single pass.
--
-- Creating a function takes no lock on any table (migration_locks.md).

set search_path = public, extensions;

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
    c.id,
    c.name,
    c.slug,
    ST_X(c.location_point::geometry),
    ST_Y(c.location_point::geometry)
  from events e
  join clubs c
    on c.id = e.club_id
   and c.is_public = true
   and c.shadow_hidden = false
   and c.location_point is not null
  where e.is_public = true
    and c.location_point::geometry
        && ST_MakeEnvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326)
    and (
      (e.recurrence_freq is null
        and e.starts_at >= now()
        and e.starts_at <= now() + make_interval(days => least(greatest(coalesce(p_days, 183), 1), 366)))
      or (e.recurrence_freq is not null
        and (e.recurrence_until is null or e.recurrence_until >= now()))
    )
  order by c.id, e.starts_at, e.id
  limit least(greatest(coalesce(p_limit, 200), 1), 500);
$$;

comment on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) is
  'Explore''s Events layer (issue #1596): public events of public, not '
  'shadow-hidden clubs whose public location_point is inside the bbox, pinned '
  'at that point. Upcoming one-offs within p_days and recurring series not yet '
  'past recurrence_until; the client expands a series to its next occurrence. '
  'The meeting point is never read. Security invoker, anon-safe.';

revoke execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) from public;
grant execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) to anon, authenticated;
