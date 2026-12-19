-- The three event discovery reads say which park course an event runs
-- (issue #1627, decisions § 3023, docs/features/park_courses.md § Group runs
-- on a course):
--
--   * happening_near (20280214150000): details.park_course on an event row.
--   * public_events_in_bbox (20280214150000): a trailing park_course column.
--   * search_public_events (20280214150000): a trailing park_course column.
--
-- Each carries the course in the shape the event reads' embed
-- (EVENT_PARK_COURSE_EMBED) returns, so one parser reads all of them: id,
-- slug, status, season_reopens_on, global_segments {name, distance_m} and
-- parks {name, slug, region_code}; null when the event names no course, the
-- course's park is not active (the park_courses select policy) or its segment
-- is not (the global_segments one). happening_near is SECURITY DEFINER, so the
-- joins state both policies themselves; the other two are SECURITY INVOKER
-- and read under the caller's row security as well.
--
-- happening_near keeps its return type, so it is `create or replace` with the
-- live body plus the course. The other two gain a column, which `create or
-- replace` cannot do, so each is dropped and created again with its grants
-- restated as 20280214100005 left them; search_public_events also takes the
-- PUBLIC revoke the other two already carry, as its grant is to anon and
-- authenticated by name.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL, COMMENT, REVOKE and GRANT only: no lock on any table.

set search_path = public, extensions;

-- ── happening_near (20280214150000) ──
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
        'host_run', c.kind = 'host',
        'park_course', pk.course
      ) as details
    from events e
    join clubs c
      on c.id = e.club_id
     and c.is_public = true
     and c.shadow_hidden = false
     and c.location_point is not null
     and (c.kind = 'club' or private.clubless_group_runs_enabled())
     and (c.kind = 'club' or not private.viewer_blocks(c.owner_id))
    cross join here
    left join lateral (
      select jsonb_build_object(
        'id', k.id,
        'slug', k.slug,
        'status', k.status,
        'season_reopens_on', k.season_reopens_on,
        'global_segments', jsonb_build_object('name', gs.name, 'distance_m', gs.distance_m),
        'parks', jsonb_build_object('name', p.name, 'slug', p.slug, 'region_code', p.region_code)
      ) as course
        from park_courses k
        join parks p on p.id = k.park_id and p.is_active = true
        join global_segments gs on gs.id = k.global_segment_id and gs.is_active = true
       where k.id = e.park_course_id
    ) pk on true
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
  'true while the clubless_group_runs flag is on (issue #1623), left out for a '
  'caller blocked either way with its host (decisions § 2993). '
  'details.park_course is the park course an event names (issue #1627), in '
  'the shape of the event reads'' park_course embed, null when it names none '
  'or the course''s park or segment is not active.';

revoke execute on function happening_near(double precision, double precision, double precision) from public;
grant execute on function happening_near(double precision, double precision, double precision) to anon, authenticated;

-- ── public_events_in_bbox (20280214150000) ──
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
  host_run boolean,
  park_course jsonb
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
      pk.course as park_course,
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
     and (c.kind = 'club' or not private.viewer_blocks(c.owner_id))
    left join lateral (
      select jsonb_build_object(
        'id', k.id,
        'slug', k.slug,
        'status', k.status,
        'season_reopens_on', k.season_reopens_on,
        'global_segments', jsonb_build_object('name', gs.name, 'distance_m', gs.distance_m),
        'parks', jsonb_build_object('name', p.name, 'slug', p.slug, 'region_code', p.region_code)
      ) as course
        from park_courses k
        join parks p on p.id = k.park_id and p.is_active = true
        join global_segments gs on gs.id = k.global_segment_id and gs.is_active = true
       where k.id = e.park_course_id
    ) pk on true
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
    k.cancelled_starts, k.club_id, k.club_name, k.club_slug, k.lng, k.lat, k.host_run,
    k.park_course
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
  'the clubless_group_runs flag is on (issue #1623), and not to a caller '
  'blocked either way with its host (decisions § 2993). park_course is the '
  'park course the event names (issue #1627), in the shape of the event '
  'reads'' park_course embed, null when it names none or row security hides '
  'the course, its park or its segment.';

revoke execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) from public;
grant execute on function public_events_in_bbox(
  double precision, double precision, double precision, double precision, integer, integer
) to anon, authenticated;

-- ── search_public_events (20280214150000) ──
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
  host_run        boolean,
  park_course     jsonb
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
    c.kind = 'host' as host_run,
    pk.course as park_course
  from events e
  join clubs c
    on c.id = e.club_id
   and c.is_public = true
   and (c.kind = 'club' or private.clubless_group_runs_enabled())
   and (c.kind = 'club' or not private.viewer_blocks(c.owner_id))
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
  left join lateral (
    select jsonb_build_object(
      'id', k.id,
      'slug', k.slug,
      'status', k.status,
      'season_reopens_on', k.season_reopens_on,
      'global_segments', jsonb_build_object('name', gs.name, 'distance_m', gs.distance_m),
      'parks', jsonb_build_object('name', p.name, 'slug', p.slug, 'region_code', p.region_code)
    ) as course
      from park_courses k
      join parks p on p.id = k.park_id and p.is_active = true
      join global_segments gs on gs.id = k.global_segment_id and gs.is_active = true
     where k.id = e.park_course_id
  ) pk on true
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

revoke execute on function search_public_events(
  text, text, text, text, text, text, double precision, double precision, double precision, int
) from public;
grant execute on function search_public_events(
  text, text, text, text, text, text, double precision, double precision, double precision, int
) to authenticated, anon;
