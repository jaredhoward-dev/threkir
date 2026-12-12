-- Explore's empty view names the closest club event too (issue #1596).
--
-- explore_nearest gains an 'events' arm beside routes and races: the closest
-- public, not shadow-hidden club with a public location_point that holds a
-- public event with an occurrence in the next 183 days that was not called
-- off, by the same rule public_events_in_bbox uses (a series ended by date or
-- count, or a one-off already started, does not count; event_exceptions
-- dates are skipped through private.public_event_next_occurrence). The row is
-- the club: its id, name and public point, which is where the Events layer
-- pins it. events.meet_lat / meet_lng are never read. The arm runs only when
-- p_layers names 'events'; the default stays routes and races, so existing
-- callers are unchanged.
--
-- Same signature, so `create or replace` keeps the grants; they are restated
-- below as the original did. Replacing a function takes no lock on any table
-- (migration_locks.md).

set search_path = public, extensions;

create or replace function explore_nearest(
  p_lat double precision,
  p_lng double precision,
  p_layers text[] default array['routes', 'races'],
  p_filter text default 'popular',
  p_dist_min numeric default null,
  p_dist_max numeric default null
)
returns table (
  layer text,
  id uuid,
  name text,
  lng double precision,
  lat double precision,
  distance_m double precision
)
language sql
stable
parallel safe
security definer
set search_path = public, extensions
as $$
  with here as (
    select ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography as g
  ),
  route as (
    select
      r.id,
      r.name,
      r.start_point
    from routes r, here
    where 'routes' = any(coalesce(p_layers, array[]::text[]))
      and r.is_public = true
      and r.shadow_hidden = false
      and r.start_point is not null
      and (p_dist_min is null or r.distance_m >= p_dist_min)
      and (p_dist_max is null or r.distance_m < p_dist_max)
      and case coalesce(p_filter, 'popular')
        when 'official' then r.club_id is not null and private.is_official_publisher(r.club_id, r.user_id)
        when 'featured' then r.is_featured = true
        when 'friends' then r.user_id in (
          select uf.followee_id from user_follows uf where uf.follower_id = auth.uid()
        )
        when 'hidden_gems' then
          not (r.club_id is not null and private.is_official_publisher(r.club_id, r.user_id))
          and r.is_featured = false
          and coalesce(r.run_count, 0) = 0
          and r.distance_m >= 1000
        else
          (r.club_id is not null and private.is_official_publisher(r.club_id, r.user_id))
          or r.is_featured = true
          or r.run_count > 0
      end
    order by r.start_point <-> here.g, r.id
    limit 1
  ),
  race as (
    select
      l.id,
      l.name,
      coalesce(cr.start_point, l.location_point) as pt
    from race_listings l
    left join public_routes pr on pr.id = l.route_id
    left join routes cr on cr.id = pr.id
    left join clubs oc on oc.id = l.organiser_club_id
    where 'races' = any(coalesce(p_layers, array[]::text[]))
      and l.is_verified = true
      and (coalesce(p_filter, 'popular') <> 'official'
           or coalesce(oc.is_verified and oc.is_public and not oc.shadow_hidden, false))
      and l.race_date >= current_date
      and l.race_date <= current_date + 183
      and coalesce(cr.start_point, l.location_point) is not null
    order by coalesce(cr.start_point, l.location_point) <-> (select g from here), l.id
    limit 1
  ),
  club_event as (
    select
      c.id,
      c.name,
      c.location_point as pt
    from clubs c
    where 'events' = any(coalesce(p_layers, array[]::text[]))
      and c.is_public = true
      and c.shadow_hidden = false
      and c.location_point is not null
      and exists (
        select 1
          from events e
         where e.club_id = c.id
           and e.is_public = true
           and (e.recurrence_freq is not null or e.starts_at >= now())
           and (e.recurrence_until is null or e.recurrence_until >= now())
           and private.public_event_next_occurrence(
                 e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_until,
                 e.recurrence_count, e.timezone, now(), now() + interval '183 days',
                 array(
                   select q.instance_start
                     from event_exceptions q
                    where q.event_id = e.id
                      and q.instance_start >= now()
                 )
               ) is not null
      )
    order by c.location_point <-> (select g from here), c.id
    limit 1
  )
  select
    'routes'::text,
    route.id,
    route.name,
    ST_X(route.start_point::geometry),
    ST_Y(route.start_point::geometry),
    ST_Distance(route.start_point, here.g)
  from route, here
  union all
  select
    'races'::text,
    race.id,
    race.name,
    ST_X(race.pt::geometry),
    ST_Y(race.pt::geometry),
    ST_Distance(race.pt, here.g)
  from race, here
  union all
  select
    'events'::text,
    club_event.id,
    club_event.name,
    ST_X(club_event.pt::geometry),
    ST_Y(club_event.pt::geometry),
    ST_Distance(club_event.pt, here.g)
  from club_event, here;
$$;

revoke execute on function explore_nearest(
  double precision, double precision, text[], text, numeric, numeric
) from public;
grant execute on function explore_nearest(
  double precision, double precision, text[], text, numeric, numeric
) to anon, authenticated;
