-- One run, uploaded to Strava twice or held from another provider too, is
-- saved once even when both arrive at the same moment (issue #1638, decisions
-- § 3439).
--
-- The worker and the Edge Functions read the runs near a new Strava activity,
-- decide whether it is one of them, and insert it. Two events handled at once
-- could both read before either had inserted. The rule that tells a copy from
-- a second run lives in Go and TypeScript, held together by
-- fixtures/strava_other_upload_cases.json, and is not repeated here. The
-- caller says which runs it has compared (p_seen); this function takes the
-- runner's lock and inserts only if no other run starts within p_tolerance_s.
-- If one does, nothing is inserted, those runs are returned, and the caller
-- compares them and asks again. The lock lasts for this one statement: no
-- caller holds it while talking to Strava.
--
-- The lock is the one mcp_log_manual_run and its undo take
-- (20280625100000), so a run logged by hand through a connected app and the
-- same run arriving from Strava take turns too. The second lock is the one
-- the triggers on runs hold for every other writer; mcp's undo takes the two in
-- this order. A phone or web import that compared before this run was saved, and
-- writes after, is not covered: it does not ask this function.
--
-- Rows: one with inserted = true is the saved run; rows with inserted = false
-- are the runs not compared yet; no row means the database kept none (the run
-- is in Recently deleted, or held; decisions § 3224).
--
-- SECURITY INVOKER and service_role only: runs_keep_import_provenance reads
-- the writer's role, and this must stay the write the importers made before.
--
-- Locks (docs/backend/migration_locks.md): a new function only.

create or replace function public.insert_strava_run(
  p_run jsonb,
  p_tolerance_s integer,
  p_seen uuid[] default '{}'
)
returns table (
  id uuid,
  inserted boolean,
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
  v_run public.runs;
  v_key text;
begin
  if p_tolerance_s is null or p_tolerance_s < 0 then
    raise exception 'p_tolerance_s is required' using errcode = '22023';
  end if;
  -- A column this insert does not name would be dropped without a word.
  select k into v_key from pg_catalog.jsonb_object_keys(p_run) k
   where k not in ('user_id', 'started_at', 'distance_m', 'duration_s', 'source', 'activity_type',
                   'is_public', 'followers_only', 'external_id', 'elevation_gain_m', 'metadata')
   limit 1;
  if found then
    raise exception 'insert_strava_run has no column "%"', v_key using errcode = '22023';
  end if;
  v_run := pg_catalog.jsonb_populate_record(null::public.runs, p_run);
  if v_run.user_id is null or v_run.started_at is null then
    raise exception 'user_id and started_at are required' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('mcp_log_manual_run:' || v_run.user_id, 0));
  -- And the one every write to runs takes in runs_lock_owner, so an import a
  -- phone or the web is saving right now is waited for and seen.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtext('achievements:' || v_run.user_id::text));

  -- A statement of its own after the lock, so it sees what the last holder
  -- committed.
  return query
    select r.id, false, r.started_at, r.distance_m::numeric, r.duration_s, r.source
      from public.runs r
     where r.user_id = v_run.user_id
       and r.started_at between v_run.started_at - pg_catalog.make_interval(secs => p_tolerance_s)
                            and v_run.started_at + pg_catalog.make_interval(secs => p_tolerance_s)
       and r.id <> all (coalesce(p_seen, '{}'::uuid[]));
  if found then
    return;
  end if;

  return query
    insert into public.runs as r (
      user_id, started_at, distance_m, duration_s, source, activity_type,
      is_public, followers_only, external_id, elevation_gain_m, metadata
    ) values (
      v_run.user_id, v_run.started_at, v_run.distance_m, v_run.duration_s, v_run.source, v_run.activity_type,
      v_run.is_public, v_run.followers_only, v_run.external_id, v_run.elevation_gain_m, v_run.metadata
    )
    returning r.id, true, r.started_at, r.distance_m::numeric, r.duration_s, r.source;
end;
$$;

revoke execute on function public.insert_strava_run(jsonb, integer, uuid[]) from public, anon, authenticated;
grant execute on function public.insert_strava_run(jsonb, integer, uuid[]) to service_role;

comment on function public.insert_strava_run(jsonb, integer, uuid[]) is
  'Inserts a Strava run under the runner''s lock, unless a run the caller has not compared (p_seen) starts within p_tolerance_s; then it returns those runs and inserts nothing. Service role only (decisions § 3439).';
