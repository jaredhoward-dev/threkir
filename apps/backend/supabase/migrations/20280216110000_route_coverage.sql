-- Route coverage: one measure of how much of a saved route a finished run
-- covered, in order, scored on the server (issue #1636 § 11, decisions § 3011).
--
-- Until now three readers each had a rule of their own. "Best on this route"
-- and head_to_head ranked every linked run over 100 m, so an abandoned run was
-- the best. Segment times on a linked route were read at the distance run, so
-- a late start or a detour timed stretches the runner never ran. And an
-- unlinked run was offered the first route whose line passed within 100 m of
-- it once and whose ends and length were close.
--
-- The measure is the TS module apps/web/src/lib/routes/route_coverage.ts (the
-- recording's route follower replayed over the stored track), which SQL
-- cannot run, so the `segment-match` Edge Function scores it, as it does the
-- catalogue efforts (decisions § 2392), and writes through
-- record_route_coverage below:
--
--   1. `run_route_coverage`: for a run and the route it is linked to, the
--      metres of the route covered and whether that makes the run an attempt.
--      Location-derived, so no client role holds a grant; the owner reads
--      their own through route_attempts.
--   2. The same pass times the route's segments by position and reconciles
--      `segment_efforts`: a time the run earns is inserted or corrected, one
--      it no longer earns is removed. Client inserts are retired by
--      20280216110400.
--   3. Two new `segment_match` payloads: `{coverage_run_id}` (one run, queued
--      when its link changes or when its turn in a route's walk fails) and
--      `{coverage_route_id, after_run_id?}` (every run on a route, a batch per
--      job, queued when the line, a segment, who can see the route or its
--      owner's privacy zones change, and by the backfill). The job worker
--      checks the payload before it calls the function, so a worker older
--      than these shapes refuses them; finish_job below puts such a job back
--      in the queue until a worker that knows them takes it.
--   4. `route_link_candidates`: the caller's own routes near a track, with
--      their lines, so the client scores each with the same measure and asks
--      when two fit. routes_intersecting_track stays for app builds that
--      still call it.
--   5. head_to_head's route branch ranks attempts only.
--
-- Nothing is deleted from runs: a run that is no attempt keeps its link and
-- stops ranking.
--
-- Locks (docs/backend/migration_locks.md): a new table, its index, and
-- function DDL. The new table's two foreign keys take SHARE ROW EXCLUSIVE on
-- `runs` and `routes`, catalogue-only: reads go on, writes wait until this
-- file commits, and nothing in it scans or rewrites a row. The triggers are
-- attached one table per file (20280216110100..110300, 110500), and the existing runs
-- are scored by an ops task after the function is deployed, one batch per job.

-- ─────────────────── 1. the cache ───────────────────

create table public.run_route_coverage (
  run_id          uuid primary key references public.runs(id) on delete cascade,
  route_id        uuid not null references public.routes(id) on delete cascade,
  track_version   text not null check (length(track_version) between 1 and 200),
  measure_version integer not null check (measure_version > 0),
  route_m         double precision not null check (route_m > 0 and route_m < 1e8),
  covered_m       double precision not null check (covered_m >= 0 and covered_m < 1e8),
  reversed        boolean not null,
  is_attempt      boolean not null,
  scored_at       timestamptz not null default now(),
  check (covered_m <= route_m)
);

alter table public.run_route_coverage enable row level security;
revoke all on public.run_route_coverage from anon, authenticated;
grant select, insert, update, delete on public.run_route_coverage to service_role;

create index run_route_coverage_route on public.run_route_coverage (route_id);

comment on table public.run_route_coverage is
  'How much of its linked route a run covered, scored by segment-match with the '
  'route coverage measure. Service role only; owners read route_attempts. '
  'docs/backend/derived_state.md, decisions § 3011.';

-- ─────────────────── 2. the processor's read and write ───────────────────

-- The line of a route as one runner can see it: whole for its owner, without
-- the ends inside the owner's privacy zones for anyone else, as
-- clip_route_for_viewer gives it. Read when a run is scored and again when the
-- score is written, so both judge the same line.
create or replace function private.route_line_for_runner(
  p_owner_id uuid,
  p_waypoints jsonb,
  p_runner_id uuid
)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select case when p_owner_id = p_runner_id then p_waypoints
              else public.clip_track_for_user(p_owner_id, p_waypoints) end;
$$;

revoke execute on function private.route_line_for_runner(uuid, jsonb, uuid) from public, anon, authenticated;

-- The route a run is linked to, as the processor scores it: the line, where
-- that line starts along the whole route (the segments' distances are measured
-- along the whole of it), a digest of that line to write against, and the
-- route's segments. No row when the run is gone, has no link, or links a
-- route its runner cannot see: a link is not a way to measure a line the
-- runner may not read.
--
-- The line is the one the runner can see. Scored against the whole line, a stranger could link
-- made-up tracks to a public route and read off, from the coverage and the
-- segment times, where its hidden end lies.
create or replace function public.route_coverage_run_source(p_run_id uuid)
returns table (
  route_id uuid,
  waypoints jsonb,
  line_start_m double precision,
  line_md5 text,
  segments jsonb
)
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select ro.id,
         seen.line,
         case when ro.user_id = r.user_id then 0::double precision else coalesce((
           select sum(2 * 6371000 * asin(least(1, sqrt(
                    power(sin(radians(w.lat - w.lat0) / 2), 2)
                    + cos(radians(w.lat0)) * cos(radians(w.lat))
                      * power(sin(radians(w.lng - w.lng0) / 2), 2)))))
             from (
               select p.ord, p.lat, p.lng,
                      lag(p.lat) over (order by p.ord) as lat0,
                      lag(p.lng) over (order by p.ord) as lng0,
                      min(p.ord) filter (
                        where p.lat = (seen.line -> 0 ->> 'lat')::double precision
                          and p.lng = (seen.line -> 0 ->> 'lng')::double precision
                      ) over () as first_seen
                 from (
                   select e.ord,
                          (e.pt ->> 'lat')::double precision as lat,
                          (e.pt ->> 'lng')::double precision as lng
                     from jsonb_array_elements(ro.waypoints) with ordinality as e(pt, ord)
                 ) p
             ) w
            where w.ord > 1 and w.ord <= w.first_seen
         ), 0) end,
         md5(seen.line::text),
         coalesce((
           select jsonb_agg(
                    jsonb_build_object(
                      'id', s.id,
                      'start_distance_m', s.start_distance_m,
                      'end_distance_m', s.end_distance_m)
                    order by s.start_distance_m, s.id)
             from public.segments s
            where s.route_id = ro.id
         ), '[]'::jsonb)
    from public.runs r
    join public.routes ro on ro.id = r.route_id
   cross join lateral (
     select private.route_line_for_runner(ro.user_id, ro.waypoints, r.user_id) as line
   ) seen
   where r.id = p_run_id
     and private.is_route_visible_to(ro.id, r.user_id);
$$;

revoke execute on function public.route_coverage_run_source(uuid) from public, anon, authenticated;
grant execute on function public.route_coverage_run_source(uuid) to service_role;

-- Record one scoring pass. `p_segments` is every segment of the route the
-- pass timed against; `p_efforts` is `[{segment_id, time_seconds,
-- started_at}]`, a subset of them. A `p_route_m` left out says there was
-- nothing to judge (a route with no line, a track with under two positions): the run
-- then holds no coverage row and no effort on those segments.
--
-- Returns 'missing' when the run is gone; 'unlinked' when it no longer links
-- `p_route_id` (final: the new link queued its own job); 'stale' when the
-- track's bytes or the line its runner can see are not the ones scored (the job is
-- retried); else 'recorded'. The run and the route are locked FOR SHARE so
-- neither can change between the comparison and the write.
create or replace function public.record_route_coverage(
  p_run_id uuid,
  p_track_version text,
  p_route_id uuid,
  p_line_md5 text,
  p_measure_version integer,
  p_segments uuid[],
  p_efforts jsonb,
  p_route_m double precision default null,
  p_covered_m double precision default null,
  p_reversed boolean default false,
  p_is_attempt boolean default false
)
returns text
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
  v_route_id uuid;
  v_line_md5 text;
begin
  if p_efforts is null or jsonb_typeof(p_efforts) <> 'array' then
    raise exception 'record_route_coverage: p_efforts must be an array' using errcode = '22023';
  end if;

  select r.user_id, r.track_url, r.route_id into v_user_id, v_track_url, v_route_id
    from public.runs r
   where r.id = p_run_id
   for share;
  if not found then
    return 'missing';
  end if;
  if v_route_id is distinct from p_route_id then
    return 'unlinked';
  end if;
  if v_track_url is null
     or p_track_version is null
     or public.runs_track_object_version(v_track_url) is distinct from p_track_version then
    return 'stale';
  end if;

  select md5(private.route_line_for_runner(ro.user_id, ro.waypoints, v_user_id)::text) into v_line_md5
    from public.routes ro
   where ro.id = p_route_id
   for share;
  if not found then
    return 'unlinked';
  end if;
  if v_line_md5 is distinct from p_line_md5 then
    return 'stale';
  end if;

  if p_route_m is null then
    delete from public.run_route_coverage c where c.run_id = p_run_id;
  else
    insert into public.run_route_coverage
      (run_id, route_id, track_version, measure_version, route_m, covered_m, reversed, is_attempt, scored_at)
    values
      (p_run_id, p_route_id, p_track_version, p_measure_version, p_route_m, p_covered_m,
       coalesce(p_reversed, false), coalesce(p_is_attempt, false), now())
    on conflict (run_id) do update
       set route_id = excluded.route_id,
           track_version = excluded.track_version,
           measure_version = excluded.measure_version,
           route_m = excluded.route_m,
           covered_m = excluded.covered_m,
           reversed = excluded.reversed,
           is_attempt = excluded.is_attempt,
           scored_at = excluded.scored_at;
  end if;

  delete from public.segment_efforts e
   where e.run_id = p_run_id
     and e.segment_id = any (coalesce(p_segments, '{}'::uuid[]))
     and not exists (
       select 1 from jsonb_array_elements(p_efforts) m
        where m ->> 'segment_id' = e.segment_id::text
     );

  insert into public.segment_efforts (segment_id, run_id, user_id, time_seconds, started_at)
  select s.id, p_run_id, v_user_id, (m ->> 'time_seconds')::numeric, (m ->> 'started_at')::timestamptz
    from jsonb_array_elements(p_efforts) m
    join public.segments s
      on s.id = (m ->> 'segment_id')::uuid
     and s.route_id = p_route_id
   where s.id = any (coalesce(p_segments, '{}'::uuid[]))
  on conflict (segment_id, run_id) do update
     set time_seconds = excluded.time_seconds,
         started_at = excluded.started_at;

  return 'recorded';
end;
$$;

revoke execute on function public.record_route_coverage(uuid, text, uuid, text, integer, uuid[], jsonb, double precision, double precision, boolean, boolean)
  from public, anon, authenticated;
grant execute on function public.record_route_coverage(uuid, text, uuid, text, integer, uuid[], jsonb, double precision, double precision, boolean, boolean)
  to service_role;

-- A run whose linked route its runner can no longer see holds no score and no
-- time on that route's segments. True when the run has nothing to score, which
-- is also the answer for a run with no link; false when it can be scored after
-- all (the route was shown again between the read and this call).
create or replace function public.clear_unseen_route_coverage(p_run_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if exists (select 1 from public.route_coverage_run_source(p_run_id)) then
    return false;
  end if;
  delete from public.run_route_coverage c where c.run_id = p_run_id;
  delete from public.segment_efforts e
   using public.runs r, public.segments s
   where r.id = p_run_id
     and s.route_id = r.route_id
     and e.run_id = r.id
     and e.segment_id = s.id;
  return true;
end;
$$;

revoke execute on function public.clear_unseen_route_coverage(uuid) from public, anon, authenticated;
grant execute on function public.clear_unseen_route_coverage(uuid) to service_role;

-- One batch of the runs linked to a route that have a track, keyset by id.
create or replace function public.route_coverage_runs(
  p_route_id uuid,
  p_after_run_id uuid default null,
  p_limit integer default 20
)
returns setof uuid
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select r.id
    from public.runs r
   where r.route_id = p_route_id
     and r.track_url is not null
     and r.track_url <> ''
     and (p_after_run_id is null or r.id > p_after_run_id)
   order by r.id
   limit least(greatest(coalesce(p_limit, 20), 1), 100);
$$;

revoke execute on function public.route_coverage_runs(uuid, uuid, integer) from public, anon, authenticated;
grant execute on function public.route_coverage_runs(uuid, uuid, integer) to service_role;

-- ─────────────────── 3. the queue ───────────────────

-- Queue one run's linked route to be scored. A job still queued for the run is
-- returned, so a run that fails in several walks is tried once. The job keeps
-- the queue's own retries, and one that runs out of them stays as a failed
-- row in the failed-jobs alert; calling this again tries it again.
create or replace function public.enqueue_run_coverage(p_run_id uuid)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_job bigint;
begin
  select j.id into v_job
    from jobs j
   where j.kind = 'segment_match'
     and j.status = 'queued'
     and j.payload ->> 'coverage_run_id' = p_run_id::text
   order by j.id
   limit 1;
  if found then
    return v_job;
  end if;

  insert into jobs (kind, payload, scheduled_at)
  select 'segment_match',
         jsonb_build_object('coverage_run_id', r.id),
         job_scheduled_at_for_user(r.user_id)
    from runs r
   where r.id = p_run_id
  returning id into v_job;
  return v_job;
end;
$$;

revoke execute on function public.enqueue_run_coverage(uuid) from public, anon, authenticated;
grant execute on function public.enqueue_run_coverage(uuid) to service_role;

-- Queue a re-score of every run on a route (no `p_after_run_id`), or the next
-- batch of one under way. A start while another start for the route is still
-- queued returns that job, so a line edited five times is walked once.
create or replace function public.enqueue_route_coverage(
  p_route_id uuid,
  p_after_run_id uuid default null
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_job bigint;
begin
  if p_route_id is null then
    raise exception 'enqueue_route_coverage: p_route_id is required' using errcode = '22023';
  end if;
  if p_after_run_id is null then
    select j.id into v_job
      from jobs j
     where j.kind = 'segment_match'
       and j.status = 'queued'
       and j.payload ->> 'coverage_route_id' = p_route_id::text
       and not (j.payload ? 'after_run_id')
     order by j.id
     limit 1;
    if found then
      return v_job;
    end if;
  end if;

  insert into jobs (kind, payload)
  values (
    'segment_match',
    jsonb_strip_nulls(jsonb_build_object('coverage_route_id', p_route_id, 'after_run_id', p_after_run_id))
  )
  returning id into v_job;
  return v_job;
end;
$$;

revoke execute on function public.enqueue_route_coverage(uuid, uuid) from public, anon, authenticated;
grant execute on function public.enqueue_route_coverage(uuid, uuid) to service_role;

-- Queue every route that has a linked run with a track: the re-check of the
-- attempts recorded before this measure, and the rebuild after a measure
-- version change. Called by an ops task, after the function that understands
-- the payload is deployed. Returns the number of routes queued.
create or replace function private.enqueue_route_coverage_backfill()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_count integer;
begin
  select count(public.enqueue_route_coverage(ro.id)) into v_count
    from public.routes ro
   where exists (
     select 1 from public.runs r
      where r.route_id = ro.id and r.track_url is not null and r.track_url <> ''
   );
  return coalesce(v_count, 0);
end;
$$;

revoke execute on function private.enqueue_route_coverage_backfill() from public, anon, authenticated;

-- A run's link changed. The score for the old link is dropped at once, so the
-- run cannot rank on a route it was never judged against, with its times on
-- the segments of any route it is no longer linked to, and the new link is
-- queued. The enqueue is auxiliary to the owner's write: a failure is logged
-- and never fails it. A new run needs no job from here: its track's own job scores the link.
create or replace function public.runs_route_link_changed()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.route_id is not distinct from old.route_id then
    return null;
  end if;
  delete from run_route_coverage c where c.run_id = new.id;
  delete from segment_efforts e
   using segments s
   where e.run_id = new.id
     and s.id = e.segment_id
     and s.route_id is distinct from new.route_id;
  begin
    if new.route_id is not null and new.track_url is not null and new.track_url <> '' then
      perform enqueue_run_coverage(new.id);
    end if;
  exception when others then
    raise warning 'runs_route_link_changed: run % not queued: % (%)', new.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function public.runs_route_link_changed() from public, anon, authenticated;

-- Whether anyone but a route's owner has a run with a track linked to it. Only
-- those runs depend on who can see the route and on the owner's privacy zones.
create or replace function private.route_has_visiting_run(p_route_id uuid, p_owner_id uuid)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.runs r
     where r.route_id = p_route_id
       and r.user_id <> p_owner_id
       and r.track_url is not null and r.track_url <> ''
  );
$$;

revoke execute on function private.route_has_visiting_run(uuid, uuid) from public, anon, authenticated;

-- A route's line changed: every score against the old line is dropped and the
-- route is queued. The delete is bounded by the runs linked to one route. When
-- only who can see the route changed, the walk drops what a runner who lost it
-- holds and scores one who got it back.
create or replace function public.routes_line_changed_rescore()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_line_changed boolean := new.waypoints is distinct from old.waypoints;
begin
  if not v_line_changed
     and (new.is_public, new.followers_only, new.shadow_hidden, new.club_id)
         is not distinct from (old.is_public, old.followers_only, old.shadow_hidden, old.club_id) then
    return null;
  end if;
  if v_line_changed then
    delete from run_route_coverage c where c.route_id = new.id;
  end if;
  begin
    if v_line_changed or private.route_has_visiting_run(new.id, new.user_id) then
      perform enqueue_route_coverage(new.id);
    end if;
  exception when others then
    raise warning 'routes_line_changed_rescore: route % not queued: % (%)', new.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function public.routes_line_changed_rescore() from public, anon, authenticated;

-- The owner's privacy zones changed, so the line anyone else can see of each
-- of their routes may have: queue the routes with someone else's run on them.
-- A score stands until its walk replaces it. Fired only when the zones differ
-- (20280216110500).
create or replace function public.user_settings_zones_rescore_routes()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  perform enqueue_route_coverage(ro.id)
     from routes ro
    where ro.user_id = new.user_id
      and private.route_has_visiting_run(ro.id, ro.user_id);
  return null;
exception when others then
  raise warning 'user_settings_zones_rescore_routes: % not queued: % (%)', new.user_id, sqlerrm, sqlstate;
  return null;
end;
$$;

revoke execute on function public.user_settings_zones_rescore_routes() from public, anon, authenticated;

-- A segment was added or moved: the runs on its route are timed over it by
-- the server, where a client used to time its own run on view.
create or replace function public.segments_changed_rescore()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE'
     and new.route_id is not distinct from old.route_id
     and new.start_distance_m is not distinct from old.start_distance_m
     and new.end_distance_m is not distinct from old.end_distance_m then
    return null;
  end if;
  begin
    if tg_op = 'UPDATE' then
      delete from segment_efforts e where e.segment_id = new.id;
    end if;
    perform enqueue_route_coverage(new.route_id);
  exception when others then
    raise warning 'segments_changed_rescore: segment % not queued: % (%)', new.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function public.segments_changed_rescore() from public, anon, authenticated;

-- A job worker older than the coverage payloads refuses them for good before
-- calling the function, with the message below; a worker that knows them words
-- its refusal differently. Such a job goes back in the queue for a quarter of
-- an hour with its tries intact, so the order the worker and the backend are
-- released in costs time and never a score. Otherwise 20270719000020's body.
create or replace function finish_job(
  job_id bigint,
  result_status text,
  err text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if result_status not in ('done', 'failed', 'cancelled') then
    raise exception 'finish_job: bad result_status %', result_status
      using errcode = '22023';
  end if;

  if result_status = 'done' then
    update jobs j
       set status = 'queued',
           scheduled_at = now(),
           locked_at = null,
           locked_by = null,
           last_error = 'requeued: the run''s track changed while the job ran'
     where j.id = job_id
       and j.kind = 'map_match'
       and j.status = 'running'
       and j.attempts < j.max_attempts
       and exists (
         select 1 from run_matched_tracks m
          where m.run_id = (j.payload ->> 'run_id')::uuid
            and m.status = 'pending'
       );
    if found then
      return;
    end if;
  end if;

  if result_status = 'failed'
     and err = 'bad payload: need exactly one of run_id or segment_id' then
    update jobs j
       set status = 'queued',
           scheduled_at = now() + interval '15 minutes',
           attempts = 0,
           locked_at = null,
           locked_by = null,
           last_error = 'requeued: the job worker predates route coverage jobs'
     where j.id = job_id
       and j.kind = 'segment_match'
       and j.status = 'running'
       and j.payload ?| array['coverage_run_id', 'coverage_route_id'];
    if found then
      return;
    end if;
  end if;

  update jobs
  set status = result_status,
      finished_at = now(),
      last_error = err
  where id = job_id;
end;
$$;

revoke execute on function finish_job(bigint, text, text) from public, anon, authenticated;
grant execute on function finish_job(bigint, text, text) to service_role;

-- ─────────────────── 4. the readers ───────────────────

-- The caller's own runs linked to a route, with what the measure said of
-- each. `scored` is false while a run waits for its pass, or has no track to
-- judge; such a run is no attempt. A score for another route (the link moved
-- and the old row is not yet replaced) does not count.
create or replace function public.route_attempts(p_route_id uuid)
returns table (
  run_id uuid,
  started_at timestamptz,
  distance_m numeric,
  duration_s integer,
  activity_type text,
  scored boolean,
  is_attempt boolean,
  covered_fraction double precision
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select r.id,
         r.started_at,
         r.distance_m,
         r.duration_s,
         r.activity_type,
         c.run_id is not null,
         coalesce(c.is_attempt, false),
         c.covered_m / c.route_m
    from public.runs r
    left join public.run_route_coverage c
      on c.run_id = r.id and c.route_id = r.route_id
   where r.user_id = (select auth.uid())
     and r.route_id = p_route_id
   order by r.duration_s, r.id
   limit 2000;
$$;

revoke execute on function public.route_attempts(uuid) from public, anon;
grant execute on function public.route_attempts(uuid) to authenticated;

comment on function public.route_attempts(uuid) is
  'The caller''s own runs linked to a route with the route coverage measure''s '
  'verdict on each. decisions § 3011.';

-- The caller's own routes whose line passes within 40 m (the route follower's
-- on-route distance) of a track, nearest in length first, with their lines.
-- A pre-filter only: the client scores each with the route coverage measure.
-- SECURITY INVOKER over the caller's own rows, as routes_intersecting_track.
set search_path = public, extensions;

create or replace function public.route_link_candidates(
  p_track_geojson jsonb,
  p_max_results integer default 5
)
returns table (id uuid, name text, distance_m numeric, waypoints jsonb)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  with track as (
    select ST_SetSRID(ST_GeomFromGeoJSON(p_track_geojson::text), 4326)::geography as g
  )
  select r.id, r.name, r.distance_m, r.waypoints
    from routes r, track t
   where r.user_id = (select auth.uid())
     and r.geom is not null
     and ST_DWithin(t.g, r.geom, 40)
   order by abs(r.distance_m - ST_Length(t.g)), r.id
   limit least(greatest(coalesce(p_max_results, 5), 1), 10);
$$;

revoke execute on function public.route_link_candidates(jsonb, integer) from public, anon;
grant execute on function public.route_link_candidates(jsonb, integer) to authenticated;

-- ─────────────────── 5. head_to_head ───────────────────

-- The route branch ranks attempts: a linked run the measure says covered the
-- route, in place of any linked run over 100 m. Otherwise 20280110110000's
-- body unchanged; the signature is unchanged, so the grants stand, restated
-- as written in 20271104000003.
create or replace function public.head_to_head(
  p_kind text,
  p_target_id uuid,
  p_friend_id uuid default null,
  p_activity_type text default 'run'
)
returns table (
  friend_id uuid,
  friend_display_name text,
  friend_handle text,
  friend_avatar_url text,
  target_name text,
  my_run_id uuid,
  my_seconds integer,
  my_started_at timestamptz,
  friend_run_id uuid,
  friend_seconds integer,
  friend_started_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  v_caller uuid := auth.uid();
  v_name text;
  v_route uuid;
begin
  if v_caller is null then
    raise exception 'head_to_head requires an authenticated caller'
      using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('route', 'segment', 'global_segment') then
    raise exception 'head_to_head: invalid p_kind %', p_kind
      using errcode = '22023';
  end if;
  if p_target_id is null or p_friend_id = v_caller then
    return;
  end if;

  if p_kind = 'route' then
    select r.name, r.id into v_name, v_route from public.routes r where r.id = p_target_id;
  elsif p_kind = 'segment' then
    select s.name, s.route_id into v_name, v_route from public.segments s where s.id = p_target_id;
  else
    select gs.name into v_name
      from public.global_segments gs
     where gs.id = p_target_id and gs.is_active = true;
  end if;

  if v_name is null then
    return;
  end if;
  if p_kind <> 'global_segment'
     and (v_route is null or not private.is_route_visible_to(v_route, v_caller)) then
    return;
  end if;

  return query
  with attempts as (
    select r.user_id, r.id as run_id, r.duration_s::integer as seconds, r.started_at
      from public.runs r
     where p_kind = 'route' and r.route_id = p_target_id
       and r.is_public = true and r.followers_only = false and r.is_dnf = false
       and r.activity_type = p_activity_type
       and exists (
         select 1 from public.run_route_coverage c
          where c.run_id = r.id and c.route_id = r.route_id and c.is_attempt
       )
    union all
    select se.user_id, se.run_id, se.time_seconds::integer, se.started_at
      from public.segment_efforts se
      join public.runs r on r.id = se.run_id
     where p_kind = 'segment' and se.segment_id = p_target_id
       and r.is_public = true and r.followers_only = false and r.is_dnf = false
       and r.activity_type = p_activity_type
    union all
    select ge.user_id, ge.run_id, ge.time_seconds::integer, ge.started_at
      from public.global_segment_efforts ge
      join public.runs r on r.id = ge.run_id
     where p_kind = 'global_segment' and ge.global_segment_id = p_target_id
       and case
             when private.is_on_foot_activity(p_activity_type)
               then private.effort_counts_on_boards(ge.run_id, ge.state)
             else ge.state = 'ok'
           end
       and r.is_public = true and r.followers_only = false and r.is_dnf = false
       and r.activity_type = p_activity_type
  ),
  best as (
    select distinct on (a.user_id) a.user_id, a.run_id, a.seconds, a.started_at
      from attempts a
     where a.seconds > 0
     order by a.user_id, a.seconds asc, a.started_at asc
  ),
  mine as (
    select * from best where best.user_id = v_caller
  ),
  friends as (
    select up.id, up.display_name, up.handle, up.avatar_url
      from public.user_profiles up
     where (p_friend_id is null or up.id = p_friend_id)
       and up.id <> v_caller
       and up.profile_private = false
       and up.shadow_hidden = false
       and exists (select 1 from public.user_follows f
                    where f.follower_id = v_caller and f.followee_id = up.id)
       and exists (select 1 from public.user_follows f
                    where f.follower_id = up.id and f.followee_id = v_caller)
       and not exists (select 1 from public.user_blocks b
                        where (b.blocker_id = v_caller and b.blocked_id = up.id)
                           or (b.blocker_id = up.id and b.blocked_id = v_caller))
  )
  select fr.id, fr.display_name, fr.handle, fr.avatar_url, v_name,
         mine.run_id, mine.seconds, mine.started_at,
         fb.run_id, fb.seconds, fb.started_at
    from mine
    cross join friends fr
    join best fb on fb.user_id = fr.id
   order by lower(coalesce(fr.handle, fr.display_name, '')), fr.id
   limit 100;
end;
$$;

revoke execute on function public.head_to_head(text, uuid, uuid, text) from public, anon;
grant execute on function public.head_to_head(text, uuid, uuid, text) to authenticated;
