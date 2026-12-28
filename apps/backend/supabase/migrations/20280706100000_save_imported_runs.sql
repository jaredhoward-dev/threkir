-- A run read from a file or a health app is not saved beside the copy Strava
-- delivered while the import was running (issue #1638, decisions § 3448).
--
-- insert_strava_run (20280704100000) closed this for the worker and the Edge
-- Functions. The web and phone importers still compared on the device and then
-- wrote, so a run saved in between was kept twice. This is the same ask for a
-- signed-in runner, for up to 200 of their own runs: each names the runs the
-- caller has compared it with (seen), and one that starts within p_tolerance_s
-- of any other is not saved but answered with those. Whether two runs are the
-- same stays the caller's to say, as in § 3439. Two runs of one call are not
-- compared with each other: the importer has done that.
--
-- p_runs: [{"run": {column: value, ...}, "seen": [run id, ...]}, ...].
-- Rows, by run_index (from 0):
--   saved  the run, inserted
--   held   the account already has it under its own id or its external id: id
--          is that run
--   near   a run not compared yet; one row for each
--   none   the database kept no row (Recently deleted, or a held activity)
--
-- SECURITY INVOKER: a runner may already read and insert their own runs, so
-- row-level security, grants, CHECKs, foreign keys and triggers all hold as for
-- a plain insert. The user_id each run carries is checked as well, before the
-- locks, so a batch stamped for another account is refused whole. updated_at, created_at, concluded_at, safety_audience and
-- hr_series_url are no importer's to set, and any column not listed is refused
-- rather than dropped.
--
-- One insert statement for all of them, so the statement triggers (personal
-- records, badges, challenges) run once, as for the batch the phone sends
-- today. One refused row refuses the call, and nothing in it is saved.
--
-- Locks (docs/backend/migration_locks.md): a new function only.

create or replace function public.save_imported_runs(
  p_runs jsonb,
  p_tolerance_s integer
)
returns table (
  run_index integer,
  outcome text,
  id uuid,
  started_at timestamptz,
  distance_m numeric,
  duration_s integer,
  source text
)
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_item jsonb;
  v_key text;
  v_run public.runs;
  v_runs public.runs[] := '{}';
  v_new public.runs[] := '{}';
  v_new_index integer[] := '{}';
  v_seen uuid[];
begin
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_tolerance_s is null or p_tolerance_s < 0 or p_tolerance_s > 3600 then
    raise exception 'p_tolerance_s must be between 0 and 3600' using errcode = '22023';
  end if;
  if p_runs is null or pg_catalog.jsonb_typeof(p_runs) <> 'array' then
    raise exception 'p_runs must be an array' using errcode = '22023';
  end if;
  if pg_catalog.jsonb_array_length(p_runs) > 200 then
    raise exception 'at most 200 runs at a time' using errcode = '22023';
  end if;

  for v_index in 0 .. pg_catalog.jsonb_array_length(p_runs) - 1 loop
    v_item := p_runs -> v_index -> 'run';
    if v_item is null or pg_catalog.jsonb_typeof(v_item) <> 'object' then
      raise exception 'each item needs a run' using errcode = '22023';
    end if;
    select k into v_key from pg_catalog.jsonb_object_keys(v_item) k
     where k not in ('id', 'user_id', 'started_at', 'distance_m', 'duration_s', 'source', 'activity_type',
                     'is_public', 'followers_only', 'is_dnf', 'external_id', 'elevation_gain_m', 'metadata',
                     'route_id', 'event_id', 'race_listing_id', 'track_url',
                     'fastest_5k_s', 'fastest_10k_s', 'fastest_half_marathon_s', 'fastest_marathon_s')
     limit 1;
    if found then
      raise exception 'save_imported_runs has no column "%"', v_key using errcode = '0A000';
    end if;
    v_run := pg_catalog.jsonb_populate_record(null::public.runs, v_item);
    if v_run.user_id is distinct from v_uid then
      -- The answer a plain insert gives.
      raise exception 'new row violates row-level security policy for table "runs"' using errcode = '42501';
    end if;
    -- What the column defaults give a plain insert that leaves these out.
    v_run.id := coalesce(v_run.id, pg_catalog.gen_random_uuid());
    v_run.external_id := nullif(v_run.external_id, '');
    v_run.activity_type := coalesce(v_run.activity_type, 'run');
    v_run.is_public := coalesce(v_run.is_public, false);
    v_run.followers_only := coalesce(v_run.followers_only, false);
    v_run.is_dnf := coalesce(v_run.is_dnf, false);
    v_runs := pg_catalog.array_append(v_runs, v_run);
  end loop;

  -- insert_strava_run's two locks, in its order.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('mcp_log_manual_run:' || v_uid, 0));
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtext('achievements:' || v_uid::text));

  -- Statements of their own after the locks, so they see what the last holder
  -- committed.
  for v_index in 0 .. pg_catalog.jsonb_array_length(p_runs) - 1 loop
    v_run := v_runs[v_index + 1];

    return query
      select v_index, 'held'::text, r.id, r.started_at, r.distance_m::numeric, r.duration_s, r.source
        from public.runs r
       where r.user_id = v_uid
         and (r.id = v_run.id or r.external_id = v_run.external_id)
       order by (r.id = v_run.id) desc
       limit 1;
    if found then
      continue;
    end if;

    v_seen := array(
      select s::uuid
        from pg_catalog.jsonb_array_elements_text(
               coalesce(nullif(p_runs -> v_index -> 'seen', 'null'::jsonb), '[]'::jsonb)) s);
    return query
      select v_index, 'near'::text, r.id, r.started_at, r.distance_m::numeric, r.duration_s, r.source
        from public.runs r
       where r.user_id = v_uid
         and r.started_at between v_run.started_at - pg_catalog.make_interval(secs => p_tolerance_s)
                              and v_run.started_at + pg_catalog.make_interval(secs => p_tolerance_s)
         and r.id <> all (v_seen)
       order by abs(extract(epoch from r.started_at - v_run.started_at)),
                abs(r.distance_m - v_run.distance_m), r.id;
    if found then
      continue;
    end if;

    v_new := pg_catalog.array_append(v_new, v_run);
    v_new_index := pg_catalog.array_append(v_new_index, v_index);
  end loop;

  if pg_catalog.cardinality(v_new) = 0 then
    return;
  end if;

  return query
    with saved as (
      insert into public.runs as r (
        id, user_id, started_at, distance_m, duration_s, source, activity_type,
        is_public, followers_only, is_dnf, external_id, elevation_gain_m, metadata,
        route_id, event_id, race_listing_id, track_url,
        fastest_5k_s, fastest_10k_s, fastest_half_marathon_s, fastest_marathon_s
      )
      select n.id, v_uid, n.started_at, n.distance_m, n.duration_s, n.source, n.activity_type,
             n.is_public, n.followers_only, n.is_dnf, n.external_id, n.elevation_gain_m, n.metadata,
             n.route_id, n.event_id, n.race_listing_id, n.track_url,
             n.fastest_5k_s, n.fastest_10k_s, n.fastest_half_marathon_s, n.fastest_marathon_s
        from pg_catalog.unnest(v_new) n
      returning r.id, r.started_at, r.distance_m, r.duration_s, r.source
    )
    select i.run_index, 'saved'::text, s.id, s.started_at, s.distance_m::numeric, s.duration_s, s.source
      from saved s
      join (
        select v_new_index[g.n] as run_index, (v_new[g.n]).id as id
          from pg_catalog.generate_series(1, pg_catalog.cardinality(v_new)) as g(n)
      ) i on i.id = s.id;
end;
$$;

revoke execute on function public.save_imported_runs(jsonb, integer) from public, anon;
grant execute on function public.save_imported_runs(jsonb, integer) to authenticated;

comment on function public.save_imported_runs(jsonb, integer) is
  'Saves the caller''s own imported runs under the runner''s lock, except one the account already holds (held) or one that starts within p_tolerance_s of a run the caller has not compared (near), which it names (decisions § 3448).';
