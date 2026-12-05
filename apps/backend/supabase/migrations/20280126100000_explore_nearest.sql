-- The closest route and the closest race to a point, for Explore's empty view
-- (issue #1558): a map with nothing in view offers the nearest thing per
-- layer it shows, with its distance, instead of a bare "nothing here".
--
-- The two layers whose rows the map reads by viewport (routes, races) are
-- looked up here; the park and segment catalogues are read whole by the page,
-- so their nearest is the page's own.
--
-- Each arm is the same visibility as the layer's viewport read, so the empty
-- view never names a row the map would not draw:
--
--   * routes: `discoverable_routes_in_bbox` (20271021000031) -- public, not
--     shadow-hidden, with a start, through the same lens (`p_filter`) and an
--     optional length range (`p_dist_min` inclusive, `p_dist_max` exclusive,
--     either null for open-ended);
--   * races: `upcoming_races_in_bbox` (20271125002408) -- verified, dated
--     today to six months out, pinned at a public course's start else the
--     listing's location.
--
-- The route arm orders by `start_point <-> point` on geography, which the
-- routes start-point index answers as a nearest-neighbour scan, so the cost is
-- a few index probes whatever the catalogue's size. Race listings are a small
-- table and resolve their pin point per row, as the bbox read does.
--
-- Creating a function takes no lock on any table (migration_locks.md).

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
    where 'races' = any(coalesce(p_layers, array[]::text[]))
      and l.is_verified = true
      and l.race_date >= current_date
      and l.race_date <= current_date + 183
      and coalesce(cr.start_point, l.location_point) is not null
    order by coalesce(cr.start_point, l.location_point) <-> (select g from here), l.id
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
  from race, here;
$$;

revoke execute on function explore_nearest(
  double precision, double precision, text[], text, numeric, numeric
) from public;
grant execute on function explore_nearest(
  double precision, double precision, text[], text, numeric, numeric
) to anon, authenticated;
