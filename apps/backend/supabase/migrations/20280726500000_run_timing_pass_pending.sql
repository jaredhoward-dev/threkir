-- Whether a timing pass over one of the caller's own runs is on its way
-- (decisions § 3541).
--
-- Run detail says "Checking segments…" while the server has still to time a
-- linked run, and had to guess from the clock whether anything was coming: a
-- run linked elsewhere seconds before it was opened read as never timed, and
-- one whose job was lost read as being checked for a day. jobs is closed to
-- clients, so this answers for one run:
--
--   true   a segment_match job for the run is queued or running, or its owner
--          has a re-score of their own route still to reach it.
--   false  the server holds the run's track and nothing is coming.
--   null   nothing is known: no such run of the caller's, or no stored track
--          yet, whose own upload will queue the pass.
--
-- Privacy: SECURITY DEFINER, and every row starts from a run the caller owns,
-- so someone else's run and no run at all are the same null. A route's walk is
-- counted only on the caller's own route: on another runner's it would say
-- that they had just changed its line or their privacy zones.
--
-- A job stops counting when nothing will run it: a queued one with no attempt
-- left, and a running one whose worker is gone. private.requeue_lost_jobs
-- puts the latter back within five minutes of private.job_lost_after, so one
-- still `running` ten minutes past that is lost.
--
-- Each lookup names one status, so it reads a partial index of the queue and
-- never the finished jobs that pile up in the table.
--
-- Locks (docs/backend/migration_locks.md): function DDL only. The indexes its
-- coverage lookups use are 20280726500100.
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
    else false
  end
    from public.runs r
   where r.id = p_run_id
     and r.user_id = (select auth.uid());
$$;

comment on function public.run_timing_pass_pending(uuid) is
  'Whether a segment_match pass over the caller''s own run is queued or running. False when the server holds its '
  'track and nothing is coming; null for anyone else''s run and for one with no stored track. 20280726500000.';

revoke execute on function public.run_timing_pass_pending(uuid) from public, anon;
grant execute on function public.run_timing_pass_pending(uuid) to authenticated, service_role;
