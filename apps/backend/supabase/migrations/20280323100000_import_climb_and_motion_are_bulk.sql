-- An import's climb and moving-time jobs wait in the bulk lane too (issue
-- #1638, decisions § 3126).
--
-- 20280217100000 put an imported run's map_match, segment_match and
-- photo_process jobs in lane 2 so a history import stops holding up everyone
-- else. run_climb (20280303100200) and run_motion (20280320100300) came later:
-- a trigger queues one of each for every finished run with a track, imports
-- included, and private.job_lane did not know the kinds, so they queued as
-- normal work. A 2,000-run import again put up to 4,000 rows ahead of every
-- other runner's matching, export and email.
--
-- The body is 20280217100000's written out whole with the two kinds added
-- (bare-body rule, apps/backend/CLAUDE.md). A backfill page of either kind
-- names no run_id and stays normal.
--
-- Locks (docs/backend/migration_locks.md): CREATE OR REPLACE FUNCTION takes no
-- table lock and the jobs_set_lane trigger stays bound. The UPDATE takes row
-- locks on queued run_climb and run_motion rows only. No column, constraint or
-- signature changes, so no type regeneration.

create or replace function private.job_lane(p_kind text, p_payload jsonb)
returns smallint
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_run uuid;
begin
  if p_kind in ('safety_email', 'safety_sms', 'security_email', 'web_push', 'native_push') then
    return 0;
  end if;
  if p_kind in ('map_match', 'segment_match', 'run_climb', 'run_motion') then
    v_run := coalesce(p_payload ->> 'run_id', p_payload ->> 'coverage_run_id')::uuid;
  elsif p_kind = 'photo_process' then
    select p.run_id into v_run from run_photos p where p.id = (p_payload ->> 'photo_id')::uuid;
  end if;
  if v_run is not null and exists (
    select 1 from runs r
     where r.id = v_run
       and private.run_is_import(r.source, r.metadata)
       and r.started_at < now() - interval '24 hours'
  ) then
    return 2;
  end if;
  return 1;
exception when invalid_text_representation then
  -- A payload the worker will refuse. Queue it as it would have been.
  return 1;
end;
$$;

revoke execute on function private.job_lane(text, jsonb) from public, anon, authenticated;

update public.jobs j
   set lane = 2
 where j.status = 'queued'
   and j.kind in ('run_climb', 'run_motion')
   and j.lane = 1
   and private.job_lane(j.kind, j.payload) = 2;

comment on column public.jobs.lane is
  '0 urgent, 1 normal, 2 bulk import work. Set by jobs_set_lane from private.job_lane; claim_next_job claims in this order (decisions § 3018, § 3126).';
