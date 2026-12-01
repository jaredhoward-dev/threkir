-- Seasonal closures on park courses (decisions § 2660).
--
-- A park's spec records its closures in `trail_review.seasonal_closures`; a
-- dated one (a yearly season such as "closed 11-01, reopens 05-15", or a
-- one-off closure with its reopening date) is carried by the build and the
-- payload onto each course it closes. This stores it on the course and
-- derives the `seasonal` status from it.
--
-- `park_courses.seasonal_closures`: the course's dated closures, each
-- `{closed_from, reopens_on}` in park-local dates, "MM-DD" for a yearly season
-- (which may wrap the new year) or "YYYY-MM-DD" for a one-off (whose
-- closed_from may be null: in force now). `park_courses.season_reopens_on`:
-- the season the job last derived, i.e. while the park's calendar day is
-- inside the course's closures, the first open day after them (closures that
-- meet or overlap are chained); null otherwise. It is kept whatever the
-- status, so it also records where the course stands between boundaries.
--
-- The status is derived by the database clock, not at load alone: a course
-- loaded in summer has to read `seasonal` in winter without a backend
-- release. `private.sync_park_course_seasons` runs hourly (the switch lands
-- within the hour after the park's midnight) and at the end of every
-- catalogue load for the loaded park. It acts on boundaries only: when the
-- derived reopening day differs from the stored one it stores the new one,
-- and only when the course crosses into its season (none stored, one
-- derived) does an open course become `seasonal`, and only when it crosses
-- out (one stored, none derived) does a seasonal course become `open`. So an
-- operator's change between boundaries (a course opened early in its season,
-- or marked seasonal out of it) holds until the next boundary, a `closed`
-- course is never reopened or made seasonal (it still records the boundary),
-- and a course with no closures is never touched. Each status change is
-- logged in `park_course_status_actions` with no actor ('close' into a
-- season, 'reopen' out of one, as the attempt-closures sweep logs its
-- closes), which the admin history shows and which resets that sweep's
-- evidence. Every course is locked (`for update`) and its status re-read
-- before it is changed, so an operator's or a sweep's concurrent closure is
-- never overwritten. A seasonal course keeps timing, as before (§ 2465).
--
-- `private.load_park_catalogue` is the 20280107011432 body with four
-- changes: it refuses a course whose `seasonal_closures` is malformed, writes
-- the course's closures (a change reports `updated` and queues no backfill),
-- clears the stored season of a course it reopens after removal (so the
-- sync treats it as entering its season afresh), and calls the season sync
-- for its park before the close loop. The signature does not change.
--
-- Locks (docs/backend/migration_locks.md): two columns added to
-- `park_courses`, the closures one with a constant default (metadata only),
-- then the CHECK added plainly: it scans the table under ACCESS EXCLUSIVE,
-- which is brief because park_courses holds one row per catalogue course
-- (well under a thousand), and NOT VALID + VALIDATE in the same file would
-- buy nothing. Three functions created and one replaced; one pg_cron job.

create function private.park_course_seasonal_closures_ok(p_closures jsonb)
returns boolean
language plpgsql
immutable
set search_path = pg_catalog, pg_temp
as $$
declare
  v_c jsonb;
  v_from text;
  v_reopens text;
begin
  if jsonb_typeof(p_closures) is distinct from 'array' or jsonb_array_length(p_closures) > 20 then
    return false;
  end if;
  for v_c in select * from jsonb_array_elements(p_closures) loop
    if jsonb_typeof(v_c) <> 'object'
       or exists (select 1 from jsonb_object_keys(v_c) k where k not in ('closed_from', 'reopens_on'))
       or jsonb_typeof(v_c -> 'reopens_on') is distinct from 'string'
       or jsonb_typeof(coalesce(v_c -> 'closed_from', 'null'::jsonb)) not in ('string', 'null') then
      return false;
    end if;
    v_from := v_c ->> 'closed_from';
    v_reopens := v_c ->> 'reopens_on';
    begin
      if v_reopens ~ '^\d{2}-\d{2}$' then
        -- A yearly season: both ends MM-DD, never 02-29, not the same day.
        if v_from is null or v_from !~ '^\d{2}-\d{2}$' or v_from = v_reopens
           or '02-29' in (v_from, v_reopens) then
          return false;
        end if;
        perform make_date(2001, split_part(v_from, '-', 1)::int, split_part(v_from, '-', 2)::int),
                make_date(2001, split_part(v_reopens, '-', 1)::int, split_part(v_reopens, '-', 2)::int);
      elsif v_reopens ~ '^\d{4}-\d{2}-\d{2}$' then
        -- A one-off closure: dates, closed_from absent or before reopens_on.
        if make_date(split_part(v_reopens, '-', 1)::int, split_part(v_reopens, '-', 2)::int,
                     split_part(v_reopens, '-', 3)::int) is null then
          return false;
        end if;
        if v_from is not null and (
             v_from !~ '^\d{4}-\d{2}-\d{2}$'
             or make_date(split_part(v_from, '-', 1)::int, split_part(v_from, '-', 2)::int,
                          split_part(v_from, '-', 3)::int) >= v_reopens::date) then
          return false;
        end if;
      else
        return false;
      end if;
    exception when others then
      return false;
    end;
  end loop;
  return true;
end;
$$;

comment on function private.park_course_seasonal_closures_ok(jsonb) is
  'True when the value is an array of at most 20 {closed_from, reopens_on} closures: a yearly season (both '
  'MM-DD, never 02-29, not equal) or a one-off (reopens_on YYYY-MM-DD, closed_from a date before it or null). '
  'The CHECK on park_courses.seasonal_closures and the catalogue load (decisions § 2660).';


-- A CHECK runs as the writing role, so every role may execute it, as
-- private.park_course_route_guide_ok.
grant execute on function private.park_course_seasonal_closures_ok(jsonb) to public;

create function private.park_course_season_reopens_on(p_closures jsonb, p_today date)
returns date
language plpgsql
immutable
set search_path = pg_catalog, pg_temp
as $$
declare
  v_day date := p_today;
  v_c jsonb;
  v_from text;
  v_reopens text;
  v_md text;
  v_next date;
  v_step date;
  v_hops integer := 0;
begin
  -- Walk forward: while the day is inside a closure, jump to that closure's
  -- reopening day; a closure that starts on or before it (back to back, or
  -- overlapping) carries the walk on. Bounded, so closures that cover every
  -- day of the year (the build refuses them) cannot loop.
  loop
    v_md := to_char(v_day, 'MM-DD');
    v_step := null;
    for v_c in select * from jsonb_array_elements(coalesce(p_closures, '[]'::jsonb)) loop
      v_from := v_c ->> 'closed_from';
      v_reopens := v_c ->> 'reopens_on';
      v_next := null;
      if length(v_reopens) = 5 then
        if (v_from < v_reopens and v_md >= v_from and v_md < v_reopens)
           or (v_from > v_reopens and (v_md >= v_from or v_md < v_reopens)) then
          v_next := make_date(extract(year from v_day)::int,
                              split_part(v_reopens, '-', 1)::int, split_part(v_reopens, '-', 2)::int);
          if v_next <= v_day then
            v_next := (v_next + interval '1 year')::date;
          end if;
        end if;
      elsif v_day < v_reopens::date and (v_from is null or v_day >= v_from::date) then
        v_next := v_reopens::date;
      end if;
      v_step := greatest(v_step, v_next);
    end loop;
    exit when v_step is null or v_hops >= 50;
    v_day := v_step;
    v_hops := v_hops + 1;
  end loop;
  return case when v_day = p_today then null else v_day end;
end;
$$;

comment on function private.park_course_season_reopens_on(jsonb, date) is
  'The first open day after p_today (park-local) for a course with these seasonal closures, chaining closures '
  'that meet or overlap; null when p_today is inside none (decisions § 2660).';

alter table park_courses
  add column seasonal_closures jsonb not null default '[]'::jsonb,
  add column season_reopens_on date;

alter table park_courses
  add constraint park_courses_seasonal_closures_ok
  check (private.park_course_seasonal_closures_ok(seasonal_closures));

comment on column park_courses.seasonal_closures is
  'The course''s dated closures from its park spec, [{closed_from, reopens_on}] in park-local dates (MM-DD '
  'yearly, YYYY-MM-DD one-off). Written by the catalogue load; read by the season sync (decisions § 2660).';
comment on column park_courses.season_reopens_on is
  'The season the sync last derived from the closures: while the park''s day is inside them, the first open '
  'day after them; null otherwise. Kept whatever the status; the clients show it on a seasonal course. '
  'Kept by private.sync_park_course_seasons (decisions § 2660).';

create function private.sync_park_course_seasons(p_park_id uuid default null)
returns integer
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_course record;
  v_reopens date;
  v_status text;
  v_changed integer := 0;
begin
  for v_course in
    select pc.id, pc.slug, pc.status, pc.season_reopens_on, pc.seasonal_closures, p.timezone
      from park_courses pc
      join parks p on p.id = pc.park_id
     where (jsonb_array_length(pc.seasonal_closures) > 0 or pc.season_reopens_on is not null)
       and (p_park_id is null or pc.park_id = p_park_id)
     order by pc.id
       for update of pc
  loop
    -- The row lock re-reads a row another transaction changed, so the status
    -- below is the committed one, an operator's or a sweep's closure included.
    v_reopens := private.park_course_season_reopens_on(
      v_course.seasonal_closures, (now() at time zone v_course.timezone)::date);
    continue when v_reopens is not distinct from v_course.season_reopens_on;

    v_status := case
      when v_course.status = 'open' and v_course.season_reopens_on is null then 'seasonal'
      when v_course.status = 'seasonal' and v_reopens is null then 'open'
      else v_course.status
    end;

    update park_courses pc set
      season_reopens_on = v_reopens,
      status = v_status,
      status_checked_at = case when v_status <> v_course.status then now() else pc.status_checked_at end
     where pc.id = v_course.id
       and pc.status = v_course.status;

    if found and v_status <> v_course.status then
      insert into park_course_status_actions
        (park_course_id, course_slug, actor_id, action, status_before, note, reports_resolved)
      values (
        v_course.id, v_course.slug, null,
        case v_status when 'seasonal' then 'close' else 'reopen' end,
        v_course.status,
        case v_status when 'seasonal' then 'Seasonal closure: reopens ' || v_reopens::text || '.'
                      else 'Seasonal closure over.' end,
        0);
      v_changed := v_changed + 1;
    end if;
  end loop;
  return v_changed;
end;
$$;

comment on function private.sync_park_course_seasons(uuid) is
  'Acts on season boundaries: stores the reopening day the closures give on the park''s calendar day when it '
  'changes, turns an open course seasonal as it enters its season and a seasonal one open as it leaves, never '
  'touches a closed course''s status or a course with neither closures nor a stored season, and logs each status '
  'change in park_course_status_actions with no actor. An operator''s change between boundaries holds. One park, '
  'or every park when null. Returns the status changes. Run hourly by pg_cron and by the catalogue load '
  '(decisions § 2660).';

revoke execute on function private.sync_park_course_seasons(uuid) from public, anon, authenticated;
grant execute on function private.sync_park_course_seasons(uuid) to service_role;

-- Minute 19 of every hour: the switch lands within the hour after midnight in
-- each park's own time zone.
select cron.schedule(
  'sync-park-course-seasons',
  '19 * * * *',
  $$select private.sync_park_course_seasons()$$
);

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
    if jsonb_typeof(coalesce(v_course -> 'seasonal_closures', 'null')) <> 'null'
       and not private.park_course_seasonal_closures_ok(v_course -> 'seasonal_closures') then
      raise exception 'load_park_catalogue: course % has seasonal_closures that are not a valid closure list',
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
                           nps_park_code,
                           centroid_lat, centroid_lng, bbox_min_lat, bbox_min_lng, bbox_max_lat, bbox_max_lng)
  values (
    v_park ->> 'slug', v_park ->> 'name', v_park ->> 'description', v_park ->> 'kind', v_park ->> 'agency',
    v_park ->> 'region_code', v_park ->> 'country_code', v_park ->> 'timezone', v_park ->> 'website_url',
    v_park ->> 'nps_park_code',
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
    centroid_lat = excluded.centroid_lat,
    centroid_lng = excluded.centroid_lng,
    bbox_min_lat = excluded.bbox_min_lat,
    bbox_min_lng = excluded.bbox_min_lng,
    bbox_max_lat = excluded.bbox_max_lat,
    bbox_max_lng = excluded.bbox_max_lng
  where (pk.name, pk.description, pk.kind, pk.agency, pk.region_code, pk.country_code, pk.timezone, pk.website_url,
         pk.nps_park_code,
         pk.centroid_lat, pk.centroid_lng, pk.bbox_min_lat, pk.bbox_min_lng, pk.bbox_max_lat, pk.bbox_max_lng)
        is distinct from
        (excluded.name, coalesce(excluded.description, pk.description), excluded.kind, excluded.agency, excluded.region_code,
         excluded.country_code, excluded.timezone, excluded.website_url, excluded.nps_park_code,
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
        status = case when pc.status = 'closed' and pc.status_note = c_removed_note then 'open' else pc.status end,
        -- A course the catalogue reopens takes its season afresh (§ 2660).
        season_reopens_on = case when pc.status = 'closed' and pc.status_note = c_removed_note then null
                                 else pc.season_reopens_on end,
        status_note = case when pc.status = 'closed' and pc.status_note = c_removed_note then null
                           else pc.status_note end,
        status_checked_at = case when pc.status = 'closed' and pc.status_note = c_removed_note then now()
                                 else pc.status_checked_at end
       where pc.id = v_course_id
         and ((pc.route_id, pc.course_shape, pc.geometry_source, pc.source_ref, pc.source_checked_at,
               pc.difficulty, pc.checkpoints, pc.laps, pc.attribution, pc.route_guide, pc.route_guide_checked_at,
               pc.shared_use, pc.seasonal_closures)
              is distinct from
              (v_route_id, v_course ->> 'course_shape', v_course ->> 'geometry_source', v_course ->> 'source_ref',
               (v_course ->> 'source_checked_at')::timestamptz, v_course ->> 'difficulty', v_checkpoints,
               v_laps, v_attribution, v_guide, v_guide_checked, v_shared_use, v_closures)
              or (pc.status = 'closed' and pc.status_note = c_removed_note));
      get diagnostics v_rows = row_count;
      v_written := v_written + v_rows;
      if v_written = 0 then
        v_action := 'unchanged';
      end if;
    else
      insert into park_courses (park_id, global_segment_id, route_id, slug, course_shape, geometry_source,
                                source_ref, source_checked_at, difficulty, checkpoints, laps, attribution,
                                route_guide, route_guide_checked_at, shared_use, seasonal_closures)
      values (
        v_park_id, v_segment_id, v_route_id, v_course ->> 'slug', v_course ->> 'course_shape',
        v_course ->> 'geometry_source', v_course ->> 'source_ref',
        (v_course ->> 'source_checked_at')::timestamptz, v_course ->> 'difficulty', v_checkpoints,
        v_laps, v_attribution, v_guide, v_guide_checked, v_shared_use, v_closures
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
  'park_courses.seasonal_closures (then syncing the park''s seasonal statuses), none of which queues a backfill; the '
  'park''s NPS park code to parks.nps_park_code, and its kind (park or trail) to parks.kind. '
  'Service role only; refuses an author who is not an official publisher of the club (decisions § 2425, '
  '§ 2429, § 2438, § 2448, § 2454, § 2460, § 2581, § 2602, § 2660).';

revoke execute on function private.load_park_catalogue(jsonb, uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function private.load_park_catalogue(jsonb, uuid, uuid, boolean) to service_role;
