-- Job lanes: urgent work never waits behind an import (issue #1638, decisions
-- § 3018).
--
-- One worker drains `jobs` one row at a time, oldest scheduled_at first,
-- whatever the kind. An imported history queues two jobs per run with a
-- track, so 2,000 runs put 4,000 rows ahead of the next safety message or
-- push. Each job now carries a lane:
--
--   0  urgent  safety_email, safety_sms, security_email, web_push, native_push
--   1  normal  everything else
--   2  bulk    matching, scoring and photo work for an imported run that
--              started over 24 hours ago: history, nobody is waiting on it
--
-- A BEFORE INSERT trigger sets the lane, so every enqueuer (and any added
-- later) gets it without naming it, and a requeue (finish_job, defer_job)
-- keeps it.
--
-- claim_next_job keeps its signature, so a worker that predates this claims in
-- lane order too. Strict order alone would let a steady stream of urgent or
-- normal work hold an import back for ever, so one claim in ten tries bulk
-- first and one in ten tries normal first. The turn comes from a sequence: no
-- row lock between workers, and the same order every time in a test.
-- `kind_filter => 'lane:urgent'` claims urgent work only, for the worker's
-- second loop. It is a filter value rather than a new function so that a
-- worker released before this migration matches no kind and gets no job,
-- instead of an error.
--
-- Locks: ADD COLUMN with a constant default is catalogue-only, CREATE TRIGGER
-- is too. The UPDATE touches queued rows only. The index and the constraint's
-- validation each have a file of their own.

alter table public.jobs add column lane smallint not null default 1;
alter table public.jobs
  add constraint jobs_lane_check check (lane between 0 and 2) not valid;

comment on column public.jobs.lane is
  '0 urgent, 1 normal, 2 bulk import work. Set by jobs_set_lane from private.job_lane; claim_next_job claims in this order (decisions § 3018).';

-- Whether a run came from another service or a file rather than from this
-- app or its watches.
create or replace function private.run_is_import(p_source text, p_metadata jsonb)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select coalesce(p_source in ('strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race'), false)
      or coalesce(p_metadata ? 'imported_from', false);
$$;

revoke execute on function private.run_is_import(text, jsonb) from public, anon, authenticated;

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
  if p_kind in ('map_match', 'segment_match') then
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

create or replace function public.jobs_set_lane()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
begin
  new.lane := private.job_lane(new.kind, new.payload);
  return new;
end;
$$;

revoke execute on function public.jobs_set_lane() from public, anon, authenticated;

create trigger jobs_set_lane
  before insert on public.jobs
  for each row execute function public.jobs_set_lane();

update public.jobs j
   set lane = private.job_lane(j.kind, j.payload)
 where j.status = 'queued'
   and private.job_lane(j.kind, j.payload) <> 1;

create sequence private.job_claim_turn;
revoke all on sequence private.job_claim_turn from public, anon, authenticated;

create or replace function claim_next_job(
  worker_id text,
  kind_filter text default null
)
returns table (
  id bigint,
  kind text,
  payload jsonb,
  attempts smallint
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_urgent_only boolean := coalesce(kind_filter = 'lane:urgent', false);
  v_lanes smallint[];
  v_lane smallint;
begin
  if v_urgent_only then
    v_lanes := array[0];
  else
    v_lanes := case nextval('private.job_claim_turn') % 10
      when 0 then array[2, 0, 1]
      when 5 then array[1, 0, 2]
      else array[0, 1, 2]
    end;
  end if;

  foreach v_lane in array v_lanes loop
    return query
    update jobs j
    set status = 'running',
        attempts = j.attempts + 1,
        locked_at = now(),
        locked_by = worker_id
    where j.id = (
      select j2.id
      from jobs j2
      where j2.status = 'queued'
        and j2.lane = v_lane
        and j2.scheduled_at <= now()
        and (v_urgent_only or kind_filter is null or j2.kind = kind_filter)
        and j2.attempts < j2.max_attempts
      order by j2.scheduled_at, j2.id
      limit 1
      for update skip locked
    )
    returning j.id, j.kind, j.payload, j.attempts;
    if found then
      return;
    end if;
  end loop;
end;
$$;

revoke execute on function claim_next_job(text, text) from public, anon, authenticated;
grant execute on function claim_next_job(text, text) to service_role;
