-- Host clubs stay out of every club reader, and posted runs join the event
-- readers behind the flag (issue #1623, decisions § 2982,
-- docs/features/clubless_group_runs.md § Where a host club must not appear).
--
-- A host club (clubs.kind = 'host') is the hidden container of one posted
-- group run, so every reader that lists, counts or picks CLUBS adds
-- `kind = 'club'`, and every reader that lists EVENTS keeps a posted run but
-- says it is one. While the clubless_group_runs flag is off, the event
-- readers leave posted runs out as well; a run already posted stays reachable
-- by its link (the event page reads the row directly, not through these).
--
--   * clubs_in_bbox (20271021000031): host clubs left out.
--   * happening_near (20280203100000): the club arm leaves host clubs out;
--     the event arm keeps posted runs while the flag is on and adds
--     `host_run` to `details` (`club_name` is then the host's display name,
--     what "Hosted by" shows).
--   * public_events_in_bbox (20280202120000) and search_public_events
--     (20270817000031) gain a `host_run boolean` output column, appended
--     last. A return type cannot change in place, so each is dropped and
--     created again and its grants restated.
--   * explore_nearest (20280202130000): the 'events' arm returns a club (the
--     row the Events layer pins), so host clubs are left out of it.
--   * admin_near_you_supply (20280130120100): counts what happening_near can
--     show, so the club count leaves host clubs out and the event count keeps
--     posted runs only while the flag is on.
--   * admin_new_account_activation_weeks (20280131160000): posting a run makes
--     the poster the owner of a host club, which is not joining a club, so
--     joined_club counts memberships of clubs of kind 'club' only.
--
-- Each body is the live one with only those changes.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL, REVOKE and GRANT only: no lock on any table.

set search_path = public, extensions;

-- ── clubs_in_bbox (20271021000031) ──
create or replace function clubs_in_bbox(
  p_min_lng double precision,
  p_min_lat double precision,
  p_max_lng double precision,
  p_max_lat double precision,
  p_limit integer default 100
)
returns table (
  id uuid,
  name text,
  slug text,
  avatar_url text,
  location_label text,
  member_count integer,
  lng double precision,
  lat double precision,
  is_verified boolean
)
language sql
stable
parallel safe
security definer
set search_path = public, extensions
as $$
  with bbox as (
    select ST_MakeEnvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326) as g
  )
  select
    c.id,
    c.name,
    c.slug,
    c.avatar_url,
    c.location_label,
    c.member_count,
    ST_X(c.location_point::geometry) as lng,
    ST_Y(c.location_point::geometry) as lat,
    c.is_verified
  from clubs c, bbox
  where c.is_public = true
    and c.shadow_hidden = false
    and c.kind = 'club'
    and c.location_point is not null
    and c.location_point::geometry && bbox.g
  order by c.is_verified desc, c.member_count desc, c.created_at desc, c.id
  limit p_limit;
$$;

grant execute on function clubs_in_bbox(
  double precision, double precision, double precision, double precision, integer
) to anon, authenticated;

-- ── happening_near (20280203100000) ──
create or replace function happening_near(
  p_lat double precision,
  p_lng double precision,
  p_radius_m double precision default null
)
returns table (
  kind text,
  id uuid,
  name text,
  lat double precision,
  lng double precision,
  distance_m double precision,
  starts_at timestamptz,
  details jsonb,
  search_radius_m double precision,
  widened boolean,
  fallback boolean
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  with cfg as (
    select
      50000::double precision  as default_radius_m,
      200000::double precision as widened_radius_m,
      5  as cap_per_kind,
      20 as cap_total
  ),
  here as (
    select
      ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography as g,
      least(greatest(coalesce(p_radius_m, cfg.default_radius_m), 1000), cfg.widened_radius_m) as asked_m,
      cfg.widened_radius_m,
      cfg.cap_per_kind,
      cfg.cap_total
    from cfg
  ),
  ev as (
    select
      1 as kind_rank,
      'event'::text as kind,
      e.id,
      e.title as name,
      c.location_point as pt,
      ST_Distance(c.location_point, here.g) as distance_m,
      nx.starts_at,
      jsonb_build_object(
        'club_id', c.id,
        'club_name', c.name,
        'club_slug', c.slug,
        'category', e.category,
        'discipline', e.discipline,
        'recurrence_freq', e.recurrence_freq,
        'timezone', e.timezone,
        'duration_min', e.duration_min,
        'host_run', c.kind = 'host'
      ) as details
    from events e
    join clubs c
      on c.id = e.club_id
     and c.is_public = true
     and c.shadow_hidden = false
     and c.location_point is not null
     and (c.kind = 'club' or private.clubless_group_runs_enabled())
    cross join here
    cross join lateral (
      select case
        when e.recurrence_freq is null then e.starts_at
        else (select min(t) from private.event_occurrences(e.id, now(), now() + interval '35 days') as t)
      end as starts_at
    ) nx
    where e.is_public = true
      and ST_DWithin(c.location_point, here.g, here.widened_radius_m)
      and nx.starts_at is not null
      and nx.starts_at >= now()
    order by ST_Distance(c.location_point, here.g), nx.starts_at, e.id
    limit (select cap_per_kind from cfg)
  ),
  cl as (
    select
      2 as kind_rank,
      'club'::text as kind,
      c.id,
      c.name,
      c.location_point as pt,
      ST_Distance(c.location_point, here.g) as distance_m,
      null::timestamptz as starts_at,
      jsonb_build_object(
        'slug', c.slug,
        'avatar_url', c.avatar_url,
        'location_label', c.location_label,
        'member_count', c.member_count,
        'is_verified', c.is_verified
      ) as details
    from clubs c
    cross join here
    where c.is_public = true
      and c.shadow_hidden = false
      and c.kind = 'club'
      and c.location_point is not null
      and ST_DWithin(c.location_point, here.g, here.widened_radius_m)
    order by ST_Distance(c.location_point, here.g), c.id
    limit (select cap_per_kind from cfg)
  ),
  ra as (
    select
      3 as kind_rank,
      'race'::text as kind,
      l.id,
      l.name,
      coalesce(cr.start_point, l.location_point) as pt,
      ST_Distance(coalesce(cr.start_point, l.location_point), here.g) as distance_m,
      (l.race_date::timestamp at time zone 'UTC') as starts_at,
      jsonb_build_object(
        'race_date', l.race_date,
        'distance_m', l.distance_m,
        'location_label', l.location_label,
        'has_course', cr.id is not null
      ) as details
    from race_listings l
    left join public_routes pr on pr.id = l.route_id
    left join routes cr on cr.id = pr.id
    cross join here
    where l.is_verified = true
      and l.race_date >= current_date
      and l.race_date <= current_date + 183
      and coalesce(cr.start_point, l.location_point) is not null
      and ST_DWithin(coalesce(cr.start_point, l.location_point), here.g, here.widened_radius_m)
    order by ST_Distance(coalesce(cr.start_point, l.location_point), here.g), l.race_date, l.id
    limit (select cap_per_kind from cfg)
  ),
  pc as (
    select
      4 as kind_rank,
      'park_course'::text as kind,
      k.id,
      gs.name,
      coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography) as pt,
      ST_Distance(
        coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography),
        here.g
      ) as distance_m,
      null::timestamptz as starts_at,
      jsonb_build_object(
        'park_id', p.id,
        'park_name', p.name,
        'park_slug', p.slug,
        'park_region_code', p.region_code,
        'course_slug', k.slug,
        'course_shape', k.course_shape,
        'status', k.status,
        'difficulty', k.difficulty,
        'distance_m', gs.distance_m
      ) as details
    from park_courses k
    join parks p on p.id = k.park_id and p.is_active = true
    join global_segments gs on gs.id = k.global_segment_id
    left join routes r on r.id = k.route_id
    cross join here
    where k.status <> 'closed'
      and ST_DWithin(
        coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography),
        here.g, here.widened_radius_m
      )
    order by ST_Distance(
        coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography),
        here.g
      ), k.id
    limit (select cap_per_kind from cfg)
  ),
  rt as (
    select
      5 as kind_rank,
      'route'::text as kind,
      r.id,
      r.name,
      r.start_point as pt,
      ST_Distance(r.start_point, here.g) as distance_m,
      null::timestamptz as starts_at,
      jsonb_build_object(
        'slug', pr.slug,
        'distance_m', pr.distance_m,
        'elevation_m', pr.elevation_m,
        'surface', pr.surface,
        'run_count', pr.run_count,
        'is_featured', pr.is_featured,
        'is_official', pr.is_official
      ) as details
    from public_routes pr
    join routes r on r.id = pr.id
    cross join here
    where r.start_point is not null
      and r.followers_only = false
      and (pr.is_featured = true or pr.is_official = true or coalesce(pr.run_count, 0) > 0)
      and ST_DWithin(r.start_point, here.g, here.widened_radius_m)
    order by ST_Distance(r.start_point, here.g), r.id
    limit (select cap_per_kind from cfg)
  ),
  cand as (
    select * from ev
    union all select * from cl
    union all select * from ra
    union all select * from pc
    union all select * from rt
  ),
  pick as (
    select
      case when exists (select 1 from cand, here where cand.distance_m <= here.asked_m)
           then here.asked_m else here.widened_radius_m end as radius_m,
      not exists (select 1 from cand, here where cand.distance_m <= here.asked_m) as widened
    from here
  ),
  chosen as (
    select cand.*
    from cand, pick
    where cand.distance_m <= pick.radius_m
    order by cand.kind_rank, cand.distance_m, cand.id
    limit (select cap_total from cfg)
  )
  select x.kind, x.id, x.name, x.lat, x.lng, x.distance_m, x.starts_at, x.details,
         x.search_radius_m, x.widened, x.fallback
  from (
    select
      chosen.kind_rank,
      chosen.kind,
      chosen.id,
      chosen.name,
      ST_Y(chosen.pt::geometry) as lat,
      ST_X(chosen.pt::geometry) as lng,
      chosen.distance_m,
      chosen.starts_at,
      chosen.details,
      pick.radius_m as search_radius_m,
      pick.widened,
      false as fallback
    from chosen, pick
    union all
    select
      99, 'fallback'::text, null, null, null, null, null, null, '{}'::jsonb,
      here.widened_radius_m, here.asked_m < here.widened_radius_m, true
    from here
    where not exists (select 1 from chosen)
  ) x
  order by x.kind_rank, x.distance_m, x.id;
$$;

comment on function happening_near(double precision, double precision, double precision) is
  'What is happening near a point for the Near you section (issue #1596): up to '
  '5 per kind and 20 in all of club events (a recurring series as its next '
  'occurrence in its own timezone), public clubs, verified upcoming races, park '
  'courses and popular public routes within p_radius_m (default 50 km), widened '
  'once to 200 km, else one row of kind fallback. Event pins and distances are '
  'the club''s public point; the meeting point is never read. Public, not '
  'shadow-hidden clubs and public events only. Host clubs (posted group '
  'runs) are never club rows; their run is an event row with details.host_run '
  'true while the clubless_group_runs flag is on (issue #1623).';

revoke execute on function happening_near(double precision, double precision, double precision) from public;
grant execute on function happening_near(double precision, double precision, double precision) to anon, authenticated;

-- ── public_events_in_bbox (20280202120000) ──
drop function if exists public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
);
create function public_events_in_bbox(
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
  lat double precision,
  host_run boolean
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
      c.kind = 'host' as host_run,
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
     and (c.kind = 'club' or private.clubless_group_runs_enabled())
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
    k.cancelled_starts, k.club_id, k.club_name, k.club_slug, k.lng, k.lat, k.host_run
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
  'read. Security invoker, anon-safe. host_run marks a posted group run '
  '(a host club; club_name is the host''s display name), listed only while '
  'the clubless_group_runs flag is on (issue #1623).';

revoke execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) from public;
grant execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) to anon, authenticated;

-- ── search_public_events (20270817000031) ──
drop function if exists search_public_events(
  text, text, text, text, text, text, double precision, double precision, double precision, int
);
create function search_public_events(
  p_query      text default null,
  p_category   text default null,
  p_cadence    text default null,
  p_byday      text default null,
  p_paid       text default null,
  p_time       text default null,
  p_center_lng double precision default null,
  p_center_lat double precision default null,
  p_radius_m   double precision default 50000,
  p_limit      int  default 60
) returns table (
  id              uuid,
  club_id         uuid,
  club_name       text,
  club_slug       text,
  title           text,
  category        text,
  discipline      text,
  starts_at       timestamptz,
  timezone        text,
  duration_min    integer,
  recurrence_freq text,
  recurrence_byday text[],
  capacity        integer,
  price_cents     integer,
  currency        text,
  distance_m      double precision,
  host_run        boolean
) language sql stable security invoker set search_path = public, extensions as $$
  with center as (
    select case
      when p_center_lng is not null and p_center_lat is not null
      then ST_SetSRID(ST_MakePoint(p_center_lng, p_center_lat), 4326)::geography
    end as pt
  )
  select
    e.id,
    e.club_id,
    c.name,
    c.slug,
    e.title,
    e.category,
    e.discipline,
    e.starts_at,
    e.timezone,
    e.duration_min,
    e.recurrence_freq,
    e.recurrence_byday,
    e.capacity,
    pr.price_cents,
    pr.currency,
    case when center.pt is not null and c.location_point is not null
      then ST_Distance(c.location_point, center.pt)
      else null
    end as distance_m,
    c.kind = 'host' as host_run
  from events e
  join clubs c
    on c.id = e.club_id
   and c.is_public = true
   and (c.kind = 'club' or private.clubless_group_runs_enabled())
  cross join center
  cross join lateral (
    select case extract(
                  isodow from e.starts_at at time zone coalesce(e.timezone, 'UTC')
                )::int
             when 1 then 'MO' when 2 then 'TU' when 3 then 'WE'
             when 4 then 'TH' when 5 then 'FR' when 6 then 'SA'
             when 7 then 'SU' end as code
  ) wd
  left join lateral (
    select min(price_cents) as price_cents,
           (array_agg(currency order by price_cents))[1] as currency
    from event_pricing ep
    where ep.event_id = e.id
  ) pr on true
  where
    e.is_public = true
    and (e.recurrence_freq is not null or e.starts_at >= now())
    and (
      p_query is null
      or e.discipline ilike '%' || private.like_escape(p_query) || '%'
      or e.title ilike '%' || private.like_escape(p_query) || '%'
    )
    and (p_category is null or e.category = p_category)
    and (
      p_cadence is null
      or (p_cadence = 'one_off' and e.recurrence_freq is null)
      or (p_cadence <> 'one_off' and e.recurrence_freq = p_cadence)
    )
    and (
      p_byday is null
      or (
        e.recurrence_freq in ('weekly', 'biweekly')
        and coalesce(nullif(e.recurrence_byday, '{}'::text[]), array[wd.code]) @> array[p_byday]
      )
      or (e.recurrence_freq is null and wd.code = p_byday)
    )
    and (
      p_paid is null
      or (p_paid = 'paid' and pr.price_cents is not null)
      or (p_paid = 'free' and pr.price_cents is null)
    )
    and (
      p_time is null
      or case
           when extract(hour from e.starts_at at time zone coalesce(e.timezone, 'UTC'))::int
                between 5 and 11 then 'morning'
           when extract(hour from e.starts_at at time zone coalesce(e.timezone, 'UTC'))::int
                between 12 and 16 then 'afternoon'
           else 'evening'
         end = p_time
    )
    and (
      center.pt is null
      or (
        c.location_point is not null
        and ST_DWithin(c.location_point, center.pt, p_radius_m)
      )
    )
  order by
    case when center.pt is not null and c.location_point is not null
      then ST_Distance(c.location_point, center.pt)
      else null
    end asc nulls last,
    e.starts_at asc nulls last,
    e.created_at desc
  limit greatest(1, least(p_limit, 200));
$$;

grant execute on function search_public_events(
  text, text, text, text, text, text, double precision, double precision, double precision, int
) to authenticated, anon;

-- ── explore_nearest (20280202130000) ──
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
      and c.kind = 'club'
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

-- ── admin_near_you_supply (20280130120100) ──
create or replace function public.admin_near_you_supply()
returns table (
  public_upcoming_events  bigint,
  located_public_clubs    bigint,
  upcoming_verified_races bigint,
  open_park_courses       bigint,
  discoverable_routes     bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_near_you_supply: not authorized'
      using errcode = '42501';
  end if;

  return query
    select
      (select count(*)
         from public.events e
         join public.clubs c on c.id = e.club_id
        where c.is_public = true
          and c.shadow_hidden = false
          and c.location_point is not null
          and (c.kind = 'club' or private.clubless_group_runs_enabled())
          and e.is_public = true
          and ((e.recurrence_freq is null and e.starts_at >= now())
               or (e.recurrence_freq is not null and e.timezone is not null)))::bigint,
      (select count(*)
         from public.clubs c
        where c.is_public = true
          and c.shadow_hidden = false
          and c.kind = 'club'
          and c.location_point is not null)::bigint,
      (select count(*)
         from public.race_listings l
        where l.is_verified = true
          and l.race_date >= current_date
          and l.race_date <= current_date + 183)::bigint,
      (select count(*)
         from public.park_courses k
         join public.parks p on p.id = k.park_id
        where p.is_active = true
          and k.status <> 'closed')::bigint,
      (select count(*)
         from public.routes r
        where r.is_public = true
          and r.shadow_hidden = false
          and r.followers_only = false
          and r.start_point is not null
          and (r.is_featured = true
               or coalesce(r.run_count, 0) > 0
               or (r.club_id is not null and private.is_official_publisher(r.club_id, r.user_id))))::bigint;
end;
$$;

comment on function public.admin_near_you_supply() is
  'Operator-only (app_admins): how many public upcoming club events (one-offs '
  'from now and timezoned recurring series), located public clubs, verified '
  'races dated today through today + 183, open park courses and discoverable '
  'routes exist in all, the supply happening_near draws on (issue #1596). '
  'Host clubs are not clubs; posted runs count as events while the '
  'clubless_group_runs flag is on (issue #1623). '
  'Aggregates only. Raises 42501 for anyone else.';

revoke execute on function public.admin_near_you_supply() from public, anon;
grant execute on function public.admin_near_you_supply() to authenticated;

-- ── admin_new_account_activation_weeks (20280131160000) ──
create or replace function public.admin_new_account_activation_weeks()
returns table (
  week_start    date,
  complete      boolean,
  new_accounts  bigint,
  rsvped        bigint,
  joined_club   bigint,
  saved_route   bigint,
  recorded_run  bigint,
  any_action    bigint
)
language plpgsql
stable
security definer
set search_path = ''
set timezone = 'UTC'
as $$
declare
  v_now   timestamptz := now();
  v_today date := (v_now at time zone 'UTC')::date;
  v_first date;
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_new_account_activation_weeks: not authorized'
      using errcode = '42501';
  end if;

  v_first := v_today - (extract(isodow from v_today)::int - 1) - 175;

  return query
    with weeks as (
      select (v_first + 7 * g)::date as wk
      from pg_catalog.generate_series(0, 25) as g
    ),
    cohort as (
      select
        (u.created_at at time zone 'UTC')::date
          - (extract(isodow from (u.created_at at time zone 'UTC'))::int - 1) as wk,
        exists (
          select 1 from public.event_attendees a
          where a.user_id = u.id
            and a.status in ('going', 'maybe', 'waitlisted')
            and a.joined_at >= u.created_at
            and a.joined_at < u.created_at + interval '7 days'
        ) as did_rsvp,
        exists (
          select 1 from public.club_members cm
          join public.clubs jc on jc.id = cm.club_id and jc.kind = 'club'
          where cm.user_id = u.id
            and cm.status = 'active'
            and cm.joined_at >= u.created_at
            and cm.joined_at < u.created_at + interval '7 days'
        ) as did_join,
        exists (
          select 1 from public.saved_routes s
          where s.user_id = u.id
            and s.saved_at >= u.created_at
            and s.saved_at < u.created_at + interval '7 days'
        ) as did_save,
        exists (
          select 1 from public.runs r
          where r.user_id = u.id
            and r.started_at >= u.created_at
            and r.started_at < u.created_at + interval '7 days'
            and r.source in ('app', 'watch')
            and coalesce(r.metadata ->> 'manual_entry', 'false') <> 'true'
        ) as did_record
      from auth.users u
      where u.created_at >= (v_first::timestamp at time zone 'UTC')
    )
    select
      w.wk,
      v_now >= ((w.wk + 14)::timestamp at time zone 'UTC'),
      count(c.wk)::bigint,
      (count(*) filter (where c.did_rsvp))::bigint,
      (count(*) filter (where c.did_join))::bigint,
      (count(*) filter (where c.did_save))::bigint,
      (count(*) filter (where c.did_record))::bigint,
      (count(*) filter (where c.did_rsvp or c.did_join or c.did_save or c.did_record))::bigint
    from weeks w
    left join cohort c on c.wk = w.wk
    group by w.wk
    order by w.wk;
end;
$$;

comment on function public.admin_new_account_activation_weeks() is
  'Operator-only (app_admins): for each of the last 26 ISO weeks (UTC, Monday '
  'start), the accounts created that week and how many of them, within 7 days '
  'of signing up, RSVP''d to an event, joined a club, saved a route, recorded '
  'a run, or did any of the four. complete is false until 7 days after the '
  'week ends. Aggregates only. Raises 42501 for anyone else. Issue #1596.';

revoke execute on function public.admin_new_account_activation_weeks() from public, anon;
grant execute on function public.admin_new_account_activation_weeks() to authenticated;
