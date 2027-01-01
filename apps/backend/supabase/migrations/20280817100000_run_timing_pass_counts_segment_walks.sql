-- run_timing_pass_pending counts a catalogue segment's walk too
-- (decisions § NUM-SRV1, extending § 3541).
--
-- A new or changed catalogue segment queues `{segment_id, after_run_id?}`
-- batches over the existing runs, and each run a batch reaches gets the whole
-- pass, its linked route's times included. The function did not count those
-- jobs, so a run page said the run had not been timed while a batch that
-- would time it was queued.
--
-- A walk counts for a run it will still reach: its cursor is before the run,
-- and the run is one segment_backfill_runs (20280201100000) would return: it
-- holds an effort on the segment, or is long enough and its track's extent
-- meets the segment's (or is not known yet). The two conditions are kept the
-- same by run_timing_pass_pending_test.sql.
--
-- Privacy: § 3541's rule stands. Another runner's route walk is still not
-- counted. A catalogue segment has no such owner: an admin launches it and
-- any signed-in account can read it, so nothing here tells of a runner.
--
-- Locks (docs/backend/migration_locks.md): function DDL only. The index the
-- queued lookup uses is 20280817100100.
set search_path = public, extensions;

create or replace function public.run_timing_pass_pending(p_run_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select case
    when exists (
      select 1 from public.jobs j
       where j.kind = 'segment_match'
         and j.status = 'queued'
         and j.payload ? 'run_id'
         and j.attempts < j.max_attempts
         and (j.payload ->> 'run_id')::uuid = r.id
    ) then true
    when exists (
      select 1 from public.jobs j
       where j.kind = 'segment_match'
         and j.status = 'queued'
         and j.attempts < j.max_attempts
         and j.payload ->> 'coverage_run_id' = r.id::text
    ) then true
    when exists (
      select 1 from public.jobs j
       where j.kind = 'segment_match'
         and j.status = 'running'
         and j.locked_at > now() - private.job_lost_after('segment_match') - interval '10 minutes'
         and coalesce(j.payload ->> 'run_id', j.payload ->> 'coverage_run_id') = r.id::text
    ) then true
    when r.track_url is null
      or public.runs_track_object_version(r.track_url) is null then null
    when exists (
      select 1
        from public.routes ro
        join public.jobs j on j.payload ->> 'coverage_route_id' = ro.id::text
       where ro.id = r.route_id
         and ro.user_id = r.user_id
         and j.kind = 'segment_match'
         and j.status = 'queued'
         and j.attempts < j.max_attempts
         and (j.payload ->> 'after_run_id' is null
              or (j.payload ->> 'after_run_id')::uuid < r.id)
    ) then true
    when exists (
      select 1
        from public.routes ro
        join public.jobs j on j.payload ->> 'coverage_route_id' = ro.id::text
       where ro.id = r.route_id
         and ro.user_id = r.user_id
         and j.kind = 'segment_match'
         and j.status = 'running'
         and j.locked_at > now() - private.job_lost_after('segment_match') - interval '10 minutes'
         and (j.payload ->> 'after_run_id' is null
              or (j.payload ->> 'after_run_id')::uuid < r.id)
    ) then true
    when exists (
      select 1
        from public.jobs j
        join public.global_segments gs
          on gs.id::text = j.payload ->> 'segment_id' and gs.is_active
       where j.kind = 'segment_match'
         and j.payload ->> 'segment_id' is not null
         and ((j.status = 'queued' and j.attempts < j.max_attempts)
              or (j.status = 'running'
                  and j.locked_at > now() - private.job_lost_after('segment_match') - interval '10 minutes'))
         and (j.payload ->> 'after_run_id' is null
              or (j.payload ->> 'after_run_id')::uuid < r.id)
         and case
               when exists (
                 select 1 from public.global_segment_efforts e
                  where e.global_segment_id = gs.id and e.run_id = r.id
               ) then true
               when r.distance_m is null or r.distance_m < gs.distance_m * 0.5 then false
               else coalesce(
                 (select box(point(x.min_lng, x.min_lat), point(x.max_lng, x.max_lat))
                         && private.pad_box(private.waypoints_box(gs.waypoints), 50)
                    from public.run_track_extents x where x.run_id = r.id),
                 true)
             end
    ) then true
    else false
  end
    from public.runs r
   where r.id = p_run_id
     and r.user_id = (select auth.uid());
$$;

comment on function public.run_timing_pass_pending(uuid) is
  'Whether a segment_match pass over the caller''s own run is queued or running. False when the server holds its '
  'track and nothing is coming; null for anyone else''s run and for one with no stored track. 20280817100000.';

revoke execute on function public.run_timing_pass_pending(uuid) from public, anon;
grant execute on function public.run_timing_pass_pending(uuid) to authenticated, service_role;
