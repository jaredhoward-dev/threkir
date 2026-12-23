-- The trails a park course walks, and an alert matched to a course by one
-- (issue #1647, decisions § DEC-CLOSURES).
--
-- The closures sweep matched an NPS alert to a course by the course's own name
-- or by a park-wide phrase, so "Laurel Falls Trail is closed" said nothing
-- about a differently named course that walks the Laurel Falls Trail.
--
--   * park_courses.trail_names: the OSM names of the ways the course's line
--     walks, written by the catalogue build into the park's manifest and by
--     private.load_park_catalogue here. Empty until the first catalogue sync
--     after this migration, and for a course on unnamed ways.
--   * private.load_park_catalogue is the 20280226100100 body with one change:
--     it checks, writes and compares trail_names. It queues no backfill. The
--     first sync after this migration reports every course that walks a named
--     way as updated, once.
--   * park_nps_sweep_targets hands each course's trail_names to the sweep.
--   * park_course_nps_alerts takes two more match kinds, `trail` (the alert
--     closes a trail the course walks) and `trail_unclear` (it closes a section
--     of one, or words it so that only a person can tell), and the evidence:
--     matched_trail, the trail as the catalogue names it, and matched_text, the
--     words of the alert that matched. Both kinds must carry both.
--   * record_park_nps_alerts writes the evidence. A flag dismissed for one
--     match kind stays dismissed when a later sweep words the match
--     differently: only a changed alert sends it back to pending, as before.
--   * admin_park_nps_alerts returns the evidence, so it is dropped and created
--     again (the return type changed) with the same grants.
--
-- Nothing here closes or reopens a course.
--
-- Locks (docs/backend/migration_locks.md): park_courses is a small catalogue
-- table (a few hundred rows) and park_course_nps_alerts is empty until the
-- sweep has its key. The added columns are metadata-only (nullable, or a
-- constant default). Each new CHECK is added NOT VALID and validated in the
-- same file, over rows that all hold the default. Functions are replaced in
-- place.

alter table public.park_courses
  add column trail_names text[] not null default '{}';

alter table public.park_courses
  add constraint park_courses_trail_names_ck
  check (cardinality(trail_names) <= 60 and array_position(trail_names, null) is null) not valid;

alter table public.park_courses
  validate constraint park_courses_trail_names_ck;

comment on column public.park_courses.trail_names is
  'The OSM names of the ways the course line walks ("Laurel Falls Trail"), at most 60, from the catalogue build. '
  'The closures sweep matches a land manager''s alert against them. Empty until a catalogue sync writes it, and for '
  'a course on unnamed ways. Written by load_park_catalogue (decisions § DEC-CLOSURES).';

create or replace function private.load_park_catalogue(
  p_manifest jsonb,
  p_club_id uuid,
  p_author_id uuid,
  p_enqueue_backfill boolean default false
)
returns table (
  course_slug text,
  park_course_id uuid,
  global_segment_id uuid,
  route_id uuid,
  action text,
  backfill_job_id bigint
)
language plpgsql
security definer
set search_path = public, private, pg_temp
set timezone = 'UTC'
as $$
#variable_conflict use_column
declare
  c_removed_note constant text := 'Removed from the park catalogue.';
  v_park jsonb := p_manifest -> 'park';
  v_courses jsonb := p_manifest -> 'courses';
  v_attribution text := nullif(btrim(p_manifest ->> 'attribution'), '');
  v_park_id uuid;
  v_course jsonb;
  v_waypoints jsonb;
  v_description text;
  v_laps integer;
  v_bad_laps boolean;
  v_guide jsonb;
  v_guide_checked date;
  v_shared_use text;
  v_closures jsonb;
  v_walk_in jsonb;
  v_short_name text;
  v_trail_names text[];
  v_checkpoints jsonb;
  v_existing record;
  v_segment_id uuid;
  v_route_id uuid;
  v_course_id uuid;
  v_action text;
  v_geometry_changed boolean;
  v_rows int;
  v_written int;
  v_job bigint;
  v_box record;
  v_start jsonb;
  v_end jsonb;
  v_closed record;
begin
  if not private.is_official_publisher(p_club_id, p_author_id) then
    raise exception 'load_park_catalogue: % is not an active owner or admin of the verified public club %',
      p_author_id, p_club_id
      using errcode = '42501';
  end if;

  if jsonb_typeof(v_park) is distinct from 'object' or nullif(v_park ->> 'slug', '') is null then
    raise exception 'load_park_catalogue: the manifest names no park slug' using errcode = '22023';
  end if;
  if jsonb_typeof(v_courses) is distinct from 'array' or jsonb_array_length(v_courses) = 0 then
    raise exception 'load_park_catalogue: the manifest has no courses' using errcode = '22023';
  end if;
  if v_attribution is null then
    raise exception 'load_park_catalogue: the manifest carries no attribution' using errcode = '22023';
  end if;
  if length(v_attribution) > 300 then
    raise exception 'load_park_catalogue: the attribution is longer than 300 characters' using errcode = '22023';
  end if;
  if (select count(distinct c ->> 'slug') from jsonb_array_elements(v_courses) c)
     <> jsonb_array_length(v_courses) then
    raise exception 'load_park_catalogue: course slugs must be present and unique' using errcode = '22023';
  end if;

  for v_course in select * from jsonb_array_elements(v_courses) loop
    v_waypoints := v_course -> 'waypoints';
    if jsonb_typeof(v_waypoints) is distinct from 'array'
       or jsonb_array_length(v_waypoints) < 2
       or jsonb_array_length(private.global_segment_line(v_waypoints)) <> jsonb_array_length(v_waypoints) then
      raise exception 'load_park_catalogue: course % needs at least two waypoints, each a lat and lng in range',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
    if jsonb_typeof(coalesce(v_course -> 'start_gate', 'null')) not in ('object', 'null')
       or jsonb_typeof(coalesce(v_course -> 'end_gate', 'null')) not in ('object', 'null') then
      raise exception 'load_park_catalogue: course % has a start_gate or end_gate that is not an object',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
    v_bad_laps := case jsonb_typeof(coalesce(v_course -> 'laps', 'null'))
                    when 'null' then false
                    when 'number' then (v_course ->> 'laps')::numeric not between 1 and 1000
                                       or (v_course ->> 'laps')::numeric <> trunc((v_course ->> 'laps')::numeric)
                    else true
                  end;
    if v_bad_laps then
      raise exception 'load_park_catalogue: course % has laps that is not a whole number from 1 to 1000',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
    if jsonb_typeof(coalesce(v_course -> 'route_guide', 'null')) <> 'null'
       and not private.park_course_route_guide_ok(v_course -> 'route_guide') then
      raise exception 'load_park_catalogue: course % has a route_guide that is not a valid step list',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
    if jsonb_typeof(coalesce(v_course -> 'walk_in', 'null')) <> 'null'
       and not private.park_course_walk_in_ok(v_course -> 'walk_in') then
      raise exception 'load_park_catalogue: course % has a walk_in that is not a valid walk to the start',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
    if jsonb_typeof(coalesce(v_course -> 'seasonal_closures', 'null')) <> 'null'
       and not private.park_course_seasonal_closures_ok(v_course -> 'seasonal_closures') then
      raise exception 'load_park_catalogue: course % has seasonal_closures that are not a valid closure list',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
    if jsonb_typeof(coalesce(v_course -> 'trail_names', 'null')) not in ('array', 'null')
       or exists (
         select 1 from jsonb_array_elements(
           case when jsonb_typeof(v_course -> 'trail_names') = 'array' then v_course -> 'trail_names' else '[]'::jsonb end
         ) n
          where jsonb_typeof(n) <> 'string' or btrim(n #>> '{}') = ''
       ) then
      raise exception 'load_park_catalogue: course % has trail_names that are not a list of names',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
    if jsonb_typeof(coalesce(v_course -> 'route_guide_checked_at', 'null')) <> 'null'
       and (jsonb_typeof(v_course -> 'route_guide_checked_at') <> 'string'
            or (v_course ->> 'route_guide_checked_at') !~ '^\d{4}-\d{2}-\d{2}$'
            or jsonb_typeof(coalesce(v_course -> 'route_guide', 'null')) = 'null') then
      raise exception 'load_park_catalogue: course % has a route_guide_checked_at that is not a date of a guide',
        v_course ->> 'slug'
        using errcode = '22023';
    end if;
  end loop;

  select min((p ->> 0)::float8) as min_lat, max((p ->> 0)::float8) as max_lat,
         min((p ->> 1)::float8) as min_lng, max((p ->> 1)::float8) as max_lng
    into v_box
    from jsonb_array_elements(v_courses) c,
         jsonb_array_elements(private.global_segment_line(c -> 'waypoints')) p;

  insert into parks as pk (slug, name, description, kind, agency, region_code, country_code, timezone, website_url,
                           nps_park_code, designation, unit_name,
                           centroid_lat, centroid_lng, bbox_min_lat, bbox_min_lng, bbox_max_lat, bbox_max_lng)
  values (
    v_park ->> 'slug', v_park ->> 'name', v_park ->> 'description', v_park ->> 'kind', v_park ->> 'agency',
    v_park ->> 'region_code', v_park ->> 'country_code', v_park ->> 'timezone', v_park ->> 'website_url',
    v_park ->> 'nps_park_code', v_park ->> 'designation', v_park ->> 'unit_name',
    (v_box.min_lat + v_box.max_lat) / 2, (v_box.min_lng + v_box.max_lng) / 2,
    v_box.min_lat, v_box.min_lng, v_box.max_lat, v_box.max_lng
  )
  on conflict (slug) do update set
    name = excluded.name,
    description = coalesce(excluded.description, pk.description),
    kind = excluded.kind,
    agency = excluded.agency,
    region_code = excluded.region_code,
    country_code = excluded.country_code,
    timezone = excluded.timezone,
    website_url = excluded.website_url,
    nps_park_code = excluded.nps_park_code,
    designation = excluded.designation,
    unit_name = excluded.unit_name,
    centroid_lat = excluded.centroid_lat,
    centroid_lng = excluded.centroid_lng,
    bbox_min_lat = excluded.bbox_min_lat,
    bbox_min_lng = excluded.bbox_min_lng,
    bbox_max_lat = excluded.bbox_max_lat,
    bbox_max_lng = excluded.bbox_max_lng
  where (pk.name, pk.description, pk.kind, pk.agency, pk.region_code, pk.country_code, pk.timezone, pk.website_url,
         pk.nps_park_code, pk.designation, pk.unit_name,
         pk.centroid_lat, pk.centroid_lng, pk.bbox_min_lat, pk.bbox_min_lng, pk.bbox_max_lat, pk.bbox_max_lng)
        is distinct from
        (excluded.name, coalesce(excluded.description, pk.description), excluded.kind, excluded.agency, excluded.region_code,
         excluded.country_code, excluded.timezone, excluded.website_url, excluded.nps_park_code,
         excluded.designation, excluded.unit_name,
         excluded.centroid_lat, excluded.centroid_lng, excluded.bbox_min_lat, excluded.bbox_min_lng,
         excluded.bbox_max_lat, excluded.bbox_max_lng)
  returning pk.id into v_park_id;

  -- The guarded `do update` returns no row when nothing differed.
  if v_park_id is null then
    select pk.id into v_park_id from parks pk where pk.slug = v_park ->> 'slug';
  end if;

  for v_course in select * from jsonb_array_elements(v_courses) loop
    v_description := nullif(btrim(v_course ->> 'description'), '');
    v_laps := (v_course ->> 'laps')::integer;
    v_guide := nullif(v_course -> 'route_guide', 'null'::jsonb);
    v_guide_checked := (v_course ->> 'route_guide_checked_at')::date;
    v_shared_use := nullif(v_course ->> 'shared_use', '');
    v_closures := coalesce(nullif(v_course -> 'seasonal_closures', 'null'::jsonb), '[]'::jsonb);
    v_walk_in := nullif(v_course -> 'walk_in', 'null'::jsonb);
    v_short_name := nullif(btrim(v_course ->> 'short_name'), '');
    v_trail_names := array(
      select jsonb_array_elements_text(coalesce(nullif(v_course -> 'trail_names', 'null'::jsonb), '[]'::jsonb))
    );
    v_checkpoints := coalesce(v_course -> 'checkpoints', jsonb_build_array());
    v_start := nullif(v_course -> 'start_gate', 'null'::jsonb);
    v_end := nullif(v_course -> 'end_gate', 'null'::jsonb);
    v_written := 0;

    select pc.id, pc.global_segment_id, pc.route_id, pc.checkpoints, pc.status, pc.status_note,
           gs.waypoints,
           gs.start_gate_source, gs.start_gate_lat, gs.start_gate_lng,
           gs.start_gate_bearing_deg, gs.start_gate_half_width_m,
           gs.end_gate_source, gs.end_gate_lat, gs.end_gate_lng,
           gs.end_gate_bearing_deg, gs.end_gate_half_width_m
      into v_existing
      from park_courses pc
      join global_segments gs on gs.id = pc.global_segment_id
     where pc.park_id = v_park_id and pc.slug = v_course ->> 'slug'
       for update of pc, gs;

    if found then
      v_action := 'updated';
      v_course_id := v_existing.id;
      v_segment_id := v_existing.global_segment_id;

      -- A derived end is compared by its source only: the gates trigger
      -- derives its values from the line, which is compared on its own. A
      -- curator end is compared value for value, its bearing wrapped the way
      -- the trigger stores it.
      v_geometry_changed :=
        v_existing.waypoints is distinct from v_course -> 'waypoints'
        or v_existing.checkpoints is distinct from v_checkpoints
        or case
             when v_start is null then coalesce(v_existing.start_gate_source, 'derived') <> 'derived'
             else (v_existing.start_gate_source, v_existing.start_gate_lat, v_existing.start_gate_lng,
                   v_existing.start_gate_bearing_deg, v_existing.start_gate_half_width_m)
                  is distinct from
                  ('curator'::text, (v_start ->> 'lat')::float8, (v_start ->> 'lng')::float8,
                   (((v_start ->> 'bearing_deg')::numeric % 360 + 360) % 360)::float8,
                   (v_start ->> 'half_width_m')::float8)
           end
        or case
             when v_end is null then coalesce(v_existing.end_gate_source, 'derived') <> 'derived'
             else (v_existing.end_gate_source, v_existing.end_gate_lat, v_existing.end_gate_lng,
                   v_existing.end_gate_bearing_deg, v_existing.end_gate_half_width_m)
                  is distinct from
                  ('curator'::text, (v_end ->> 'lat')::float8, (v_end ->> 'lng')::float8,
                   (((v_end ->> 'bearing_deg')::numeric % 360 + 360) % 360)::float8,
                   (v_end ->> 'half_width_m')::float8)
           end;

      update global_segments gs set
        name = v_course ->> 'name',
        description = v_description,
        waypoints = v_course -> 'waypoints',
        distance_m = (v_course ->> 'distance_m')::numeric,
        elevation_m = (v_course ->> 'elevation_m')::numeric,
        surface = v_course ->> 'surface',
        region = p_manifest ->> 'region',
        country_code = v_park ->> 'country_code',
        start_gate_lat = (v_start ->> 'lat')::float8,
        start_gate_lng = (v_start ->> 'lng')::float8,
        start_gate_bearing_deg = (v_start ->> 'bearing_deg')::float8,
        start_gate_half_width_m = (v_start ->> 'half_width_m')::float8,
        start_gate_source = case when v_start is null then 'derived' else 'curator' end,
        end_gate_lat = (v_end ->> 'lat')::float8,
        end_gate_lng = (v_end ->> 'lng')::float8,
        end_gate_bearing_deg = (v_end ->> 'bearing_deg')::float8,
        end_gate_half_width_m = (v_end ->> 'half_width_m')::float8,
        end_gate_source = case when v_end is null then 'derived' else 'curator' end
       where gs.id = v_segment_id
         and (v_geometry_changed
              or (gs.name, gs.description, gs.distance_m, gs.elevation_m, gs.surface, gs.region, gs.country_code)
                 is distinct from
                 (v_course ->> 'name', v_description, (v_course ->> 'distance_m')::numeric,
                  (v_course ->> 'elevation_m')::numeric, v_course ->> 'surface', p_manifest ->> 'region',
                  v_park ->> 'country_code'));
      get diagnostics v_rows = row_count;
      v_written := v_written + v_rows;
      v_route_id := v_existing.route_id;
    else
      v_action := 'created';
      v_geometry_changed := true;
      v_course_id := null;
      insert into global_segments (name, description, waypoints, distance_m, elevation_m, surface, region,
                                   country_code, created_by,
                                   start_gate_lat, start_gate_lng, start_gate_bearing_deg,
                                   start_gate_half_width_m, start_gate_source,
                                   end_gate_lat, end_gate_lng, end_gate_bearing_deg,
                                   end_gate_half_width_m, end_gate_source)
      values (
        v_course ->> 'name', v_description, v_course -> 'waypoints', (v_course ->> 'distance_m')::numeric,
        (v_course ->> 'elevation_m')::numeric, v_course ->> 'surface', p_manifest ->> 'region',
        v_park ->> 'country_code', p_author_id,
        (v_start ->> 'lat')::float8, (v_start ->> 'lng')::float8, (v_start ->> 'bearing_deg')::float8,
        (v_start ->> 'half_width_m')::float8, case when v_start is null then 'derived' else 'curator' end,
        (v_end ->> 'lat')::float8, (v_end ->> 'lng')::float8, (v_end ->> 'bearing_deg')::float8,
        (v_end ->> 'half_width_m')::float8, case when v_end is null then 'derived' else 'curator' end
      )
      returning id into v_segment_id;
      v_route_id := null;
    end if;

    if v_route_id is not null then
      update routes r set
        user_id = p_author_id,
        club_id = p_club_id,
        name = v_course ->> 'name',
        description = v_description,
        waypoints = v_course -> 'waypoints',
        distance_m = (v_course ->> 'distance_m')::numeric,
        elevation_m = (v_course ->> 'elevation_m')::numeric,
        official_distance_m = (v_course ->> 'official_distance_m')::numeric,
        surface = v_course ->> 'surface',
        is_public = true,
        updated_at = now()
       where r.id = v_route_id
         and (r.user_id, r.club_id, r.name, r.description, r.waypoints, r.distance_m, r.elevation_m,
              r.official_distance_m, r.surface, r.is_public)
             is distinct from
             (p_author_id, p_club_id, v_course ->> 'name', v_description, v_course -> 'waypoints',
              (v_course ->> 'distance_m')::numeric, (v_course ->> 'elevation_m')::numeric,
              (v_course ->> 'official_distance_m')::numeric, v_course ->> 'surface', true);
      get diagnostics v_rows = row_count;
      v_written := v_written + v_rows;
    else
      insert into routes (user_id, club_id, name, description, waypoints, distance_m, elevation_m,
                          official_distance_m, surface, is_public)
      values (
        p_author_id, p_club_id, v_course ->> 'name', v_description, v_course -> 'waypoints',
        (v_course ->> 'distance_m')::numeric, (v_course ->> 'elevation_m')::numeric,
        (v_course ->> 'official_distance_m')::numeric, v_course ->> 'surface', true
      )
      returning id into v_route_id;
      v_written := v_written + 1;
    end if;

    if v_course_id is not null then
      update park_courses pc set
        route_id = v_route_id,
        course_shape = v_course ->> 'course_shape',
        geometry_source = v_course ->> 'geometry_source',
        source_ref = v_course ->> 'source_ref',
        source_checked_at = (v_course ->> 'source_checked_at')::timestamptz,
        difficulty = v_course ->> 'difficulty',
        checkpoints = v_checkpoints,
        laps = v_laps,
        attribution = v_attribution,
        route_guide = v_guide,
        route_guide_checked_at = v_guide_checked,
        shared_use = v_shared_use,
        seasonal_closures = v_closures,
        walk_in = v_walk_in,
        short_name = v_short_name,
        trail_names = v_trail_names,
        status = case when pc.status = 'closed' and pc.status_note = c_removed_note then 'open' else pc.status end,
        -- A course the catalogue reopens takes its season afresh (§ 2660).
        season_reopens_on = case when pc.status = 'closed' and pc.status_note = c_removed_note then null
                                 else pc.season_reopens_on end,
        season_open_ended = case when pc.status = 'closed' and pc.status_note = c_removed_note then false
                                 else pc.season_open_ended end,
        status_note = case when pc.status = 'closed' and pc.status_note = c_removed_note then null
                           else pc.status_note end,
        status_checked_at = case when pc.status = 'closed' and pc.status_note = c_removed_note then now()
                                 else pc.status_checked_at end
       where pc.id = v_course_id
         and ((pc.route_id, pc.course_shape, pc.geometry_source, pc.source_ref, pc.source_checked_at,
               pc.difficulty, pc.checkpoints, pc.laps, pc.attribution, pc.route_guide, pc.route_guide_checked_at,
               pc.shared_use, pc.seasonal_closures, pc.walk_in, pc.short_name, pc.trail_names)
              is distinct from
              (v_route_id, v_course ->> 'course_shape', v_course ->> 'geometry_source', v_course ->> 'source_ref',
               (v_course ->> 'source_checked_at')::timestamptz, v_course ->> 'difficulty', v_checkpoints,
               v_laps, v_attribution, v_guide, v_guide_checked, v_shared_use, v_closures, v_walk_in, v_short_name,
               v_trail_names)
              or (pc.status = 'closed' and pc.status_note = c_removed_note));
      get diagnostics v_rows = row_count;
      v_written := v_written + v_rows;
      if v_written = 0 then
        v_action := 'unchanged';
      end if;
    else
      insert into park_courses (park_id, global_segment_id, route_id, slug, course_shape, geometry_source,
                                source_ref, source_checked_at, difficulty, checkpoints, laps, attribution,
                                route_guide, route_guide_checked_at, shared_use, seasonal_closures, walk_in,
                                short_name, trail_names)
      values (
        v_park_id, v_segment_id, v_route_id, v_course ->> 'slug', v_course ->> 'course_shape',
        v_course ->> 'geometry_source', v_course ->> 'source_ref',
        (v_course ->> 'source_checked_at')::timestamptz, v_course ->> 'difficulty', v_checkpoints,
        v_laps, v_attribution, v_guide, v_guide_checked, v_shared_use, v_closures, v_walk_in,
        v_short_name, v_trail_names
      )
      returning id into v_course_id;
    end if;

    v_job := case when p_enqueue_backfill and v_geometry_changed
                  then public.enqueue_segment_backfill(v_segment_id) end;

    course_slug := v_course ->> 'slug';
    park_course_id := v_course_id;
    global_segment_id := v_segment_id;
    route_id := v_route_id;
    action := v_action;
    backfill_job_id := v_job;
    return next;
  end loop;

  -- The loaded courses take the status their closures give today (§ 2660).
  perform private.sync_park_course_seasons(v_park_id);

  for v_closed in
    update park_courses pc set
      status = 'closed',
      status_note = c_removed_note,
      status_checked_at = now()
     where pc.park_id = v_park_id
       and pc.status <> 'closed'
       and not exists (select 1 from jsonb_array_elements(v_courses) c where c ->> 'slug' = pc.slug)
       -- A course the go-live gate holds out is never closed by its absence (§ 2602).
       and not exists (
         select 1 from jsonb_array_elements_text(
           case when jsonb_typeof(p_manifest -> 'held') = 'array' then p_manifest -> 'held' else '[]'::jsonb end
         ) h
          where h = pc.slug
       )
    returning pc.slug, pc.id, pc.global_segment_id, pc.route_id
  loop
    course_slug := v_closed.slug;
    park_course_id := v_closed.id;
    global_segment_id := v_closed.global_segment_id;
    route_id := v_closed.route_id;
    action := 'closed';
    backfill_job_id := null;
    return next;
  end loop;
end;
$$;

comment on function private.load_park_catalogue(jsonb, uuid, uuid, boolean) is
  'Upserts one park and its courses (catalogue segment, park_courses row, public official route) from the '
  'payload scripts/parks/load.mjs and sync.mjs print, updating existing rows in place so ids and efforts survive. '
  'Idempotent: a course that already matches reports unchanged and writes nothing; the backfill flag queues a '
  'backfill only for a created course or changed matching geometry; a course the payload no longer names is '
  'closed, never deleted, unless the payload lists it in held (the go-live gate holds it out; it is left as it is). The manifest attribution is written to park_courses.attribution, each course''s laps '
  'to park_courses.laps, and its route guide and ground-check date to park_courses.route_guide and '
  'route_guide_checked_at, its shared_use to park_courses.shared_use, and its seasonal_closures to '
  'park_courses.seasonal_closures (then syncing the park''s seasonal statuses), and its walk_in to '
  'park_courses.walk_in, and its short_name to park_courses.short_name, and its trail_names to park_courses.trail_names, none of which queues a backfill; the '
  'park''s NPS park code to parks.nps_park_code, its kind (park or trail) to parks.kind, and its designation and '
  'unit name to parks.designation and parks.unit_name. '
  'Service role only; refuses an author who is not an official publisher of the club (decisions § 2425, '
  '§ 2429, § 2438, § 2448, § 2454, § 2460, § 2581, § 2602, § 2660, § 2872, § 2890, § 2928, § 3103, § DEC-CLOSURES).';

revoke execute on function private.load_park_catalogue(jsonb, uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function private.load_park_catalogue(jsonb, uuid, uuid, boolean) to service_role;

-- ── The match kinds and their evidence ──────────────────────────────────────

alter table public.park_course_nps_alerts
  add column matched_trail text,
  add column matched_text text;

alter table public.park_course_nps_alerts
  drop constraint park_course_nps_alerts_match_check;

alter table public.park_course_nps_alerts
  add constraint park_course_nps_alerts_match_check
  check (match in ('named', 'trail', 'trail_unclear', 'park_wide')) not valid;
alter table public.park_course_nps_alerts
  validate constraint park_course_nps_alerts_match_check;

alter table public.park_course_nps_alerts
  add constraint park_course_nps_alerts_evidence_ck
  check ((matched_trail is null or char_length(matched_trail) between 1 and 120)
         and (matched_text is null or char_length(matched_text) between 1 and 300)
         and (match not in ('trail', 'trail_unclear')
              or (matched_trail is not null and matched_text is not null))) not valid;
alter table public.park_course_nps_alerts
  validate constraint park_course_nps_alerts_evidence_ck;

comment on column public.park_course_nps_alerts.matched_trail is
  'The trail of the course the alert names, as park_courses.trail_names has it. Set for the match kinds trail and '
  'trail_unclear (decisions § DEC-CLOSURES).';
comment on column public.park_course_nps_alerts.matched_text is
  'The words of the alert that matched matched_trail, at most 300 characters, for the reviewer.';

-- ── The sweep's two calls ───────────────────────────────────────────────────

create or replace function public.park_nps_sweep_targets()
returns table (park_id uuid, nps_park_code text, courses jsonb)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select pk.id, pk.nps_park_code,
         jsonb_agg(jsonb_build_object('id', pc.id, 'name', gs.name, 'trail_names', pc.trail_names) order by pc.slug)
    from parks pk
    join park_courses pc on pc.park_id = pk.id and pc.status <> 'closed'
    join global_segments gs on gs.id = pc.global_segment_id
   where pk.is_active and pk.agency = 'nps' and pk.nps_park_code is not null
   group by pk.id, pk.nps_park_code
   order by pk.nps_park_code;
$$;

revoke execute on function public.park_nps_sweep_targets() from public, anon, authenticated;
grant execute on function public.park_nps_sweep_targets() to service_role;

create or replace function public.record_park_nps_alerts(
  p_park_id uuid,
  p_flags jsonb,
  p_seen_alert_ids text[]
)
returns table (created integer, seen integer, gone integer)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_flag jsonb;
  v_created integer := 0;
  v_seen integer := 0;
  v_gone integer := 0;
  v_row record;
begin
  if jsonb_typeof(p_flags) is distinct from 'array' or p_seen_alert_ids is null then
    raise exception 'record_park_nps_alerts: flags must be a list and the seen ids given' using errcode = '22023';
  end if;
  if not exists (select 1 from parks where id = p_park_id and agency = 'nps') then
    raise exception 'record_park_nps_alerts: % is not a National Park Service park', p_park_id using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_flags) f
     where not exists (select 1 from park_courses pc
                        where pc.id = (f ->> 'course_id')::uuid and pc.park_id = p_park_id)
  ) then
    raise exception 'record_park_nps_alerts: a flag names a course outside the park' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_flags) f
     where not (f ->> 'alert_id' = any (p_seen_alert_ids))
  ) then
    raise exception 'record_park_nps_alerts: a flag names an alert the sweep did not see' using errcode = '22023';
  end if;

  for v_flag in select * from jsonb_array_elements(p_flags) loop
    insert into park_course_nps_alerts as a
      (park_course_id, alert_id, category, title, description, url, match, matched_trail, matched_text)
    values (
      (v_flag ->> 'course_id')::uuid, v_flag ->> 'alert_id', coalesce(v_flag ->> 'category', ''),
      v_flag ->> 'title', coalesce(v_flag ->> 'description', ''), nullif(v_flag ->> 'url', ''), v_flag ->> 'match',
      nullif(v_flag ->> 'matched_trail', ''), nullif(v_flag ->> 'matched_text', '')
    )
    on conflict (park_course_id, alert_id) do update set
      category = excluded.category,
      title = excluded.title,
      description = excluded.description,
      url = excluded.url,
      match = excluded.match,
      matched_trail = excluded.matched_trail,
      matched_text = excluded.matched_text,
      last_seen_at = now(),
      gone_at = null,
      review_status = case
        when (a.title, a.description, a.category) is distinct from
             (excluded.title, excluded.description, excluded.category) then 'pending'
        else a.review_status
      end,
      reviewed_by = case
        when (a.title, a.description, a.category) is distinct from
             (excluded.title, excluded.description, excluded.category) then null
        else a.reviewed_by
      end,
      reviewed_at = case
        when (a.title, a.description, a.category) is distinct from
             (excluded.title, excluded.description, excluded.category) then null
        else a.reviewed_at
      end
    returning (xmax = 0) as inserted into v_row;
    if v_row.inserted then
      v_created := v_created + 1;
    else
      v_seen := v_seen + 1;
    end if;
  end loop;

  update park_course_nps_alerts a
     set gone_at = now()
    from park_courses pc
   where pc.id = a.park_course_id
     and pc.park_id = p_park_id
     and a.gone_at is null
     and not (a.alert_id = any (p_seen_alert_ids));
  get diagnostics v_gone = row_count;

  return query select v_created, v_seen, v_gone;
end;
$$;

revoke execute on function public.record_park_nps_alerts(uuid, jsonb, text[]) from public, anon, authenticated;
grant execute on function public.record_park_nps_alerts(uuid, jsonb, text[]) to service_role;

-- ── The review queue ────────────────────────────────────────────────────────

drop function public.admin_park_nps_alerts(text);

create function public.admin_park_nps_alerts(p_status text default 'pending')
returns table (
  id bigint,
  park_course_id uuid,
  course_name text,
  course_slug text,
  course_status text,
  park_name text,
  park_slug text,
  region_code text,
  alert_id text,
  category text,
  title text,
  description text,
  url text,
  match text,
  review_status text,
  reviewed_at timestamptz,
  first_seen_at timestamptz,
  last_seen_at timestamptz,
  gone_at timestamptz,
  matched_trail text,
  matched_text text
)
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_park_nps_alerts: not authorized' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('pending', 'reviewed', 'dismissed') then
    raise exception 'admin_park_nps_alerts: invalid status' using errcode = '22023';
  end if;
  return query
    select a.id, a.park_course_id, gs.name, pc.slug, pc.status, pk.name, pk.slug, pk.region_code,
           a.alert_id, a.category, a.title, a.description, a.url, a.match, a.review_status, a.reviewed_at,
           a.first_seen_at, a.last_seen_at, a.gone_at,
           a.matched_trail, a.matched_text
      from park_course_nps_alerts a
      join park_courses pc on pc.id = a.park_course_id
      join parks pk on pk.id = pc.park_id
      join global_segments gs on gs.id = pc.global_segment_id
     where a.review_status = p_status
     order by (a.gone_at is not null), a.first_seen_at, a.id;
end;
$$;

revoke execute on function public.admin_park_nps_alerts(text) from public, anon;
grant execute on function public.admin_park_nps_alerts(text) to authenticated;
