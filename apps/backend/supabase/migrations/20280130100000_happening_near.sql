-- One read for the Near you section (issue #1596): what is happening around a
-- point, blended from everything that already has a public location, so a new
-- account's Home is never blank where no club has posted an event yet.
--
-- Five kinds, in the order the section lists them: club events (a recurring
-- series as its next occurrence, expanded in the event's own timezone by
-- private.event_occurrences, decisions § 1918), clubs, verified upcoming races,
-- park courses, popular public routes. Within a kind rows rank by distance;
-- across kinds the order is fixed. Each kind is capped, then the whole result
-- is, so one kind cannot crowd the others out.
--
-- When nothing is within the radius the search widens once to the widened
-- radius; when nothing is within that either, one row of kind 'fallback' comes
-- back so the client shows the place-independent content (official challenges,
-- the official plan). Every row carries the radius that found it and whether
-- it was the widened one. The four numbers below are owner decisions and the
-- place to change them (issue #1596 § Owner decisions):
--
--   default radius 50 km, widened radius 200 km, 5 per kind, 20 in all.
--
-- Privacy: an event's distance and pin are the CLUB's public location_point;
-- events.meet_lat / meet_lng stay revoked (20260723_001, 20260806_001) and are
-- not read here. Public, not shadow-hidden clubs and public events only; a
-- race is pinned where upcoming_races_in_bbox pins it (the course start when
-- the course passes the public_routes gate, else the listing's point); a park
-- course at its official route's start, else the park's centroid.
--
-- SECURITY DEFINER with the visibility predicates in its own WHERE, as
-- explore_nearest, clubs_in_bbox and upcoming_races_in_bbox are: the
-- recurrence helper it needs is service-role-only by design (20270808000011),
-- so an invoker-mode body could not call it for a signed-out reader. The
-- pgtap suite proves the predicates (happening_near_test.sql).
--
-- Creating a function takes no lock on any table (migration_locks.md).

set search_path = public, extensions;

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
        'duration_min', e.duration_min
      ) as details
    from events e
    join clubs c
      on c.id = e.club_id
     and c.is_public = true
     and c.shadow_hidden = false
     and c.location_point is not null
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
  'shadow-hidden clubs and public events only.';

revoke execute on function happening_near(double precision, double precision, double precision) from public;
grant execute on function happening_near(double precision, double precision, double precision) to anon, authenticated;
