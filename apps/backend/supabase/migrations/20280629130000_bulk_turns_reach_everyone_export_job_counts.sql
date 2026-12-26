-- The bulk lane reaches every importer, and the data export counts every job
-- about the runner (decisions § 3423).
--
-- 1. claim_next_job. The newest body (20280324100200) with one change, inside
-- the lane 2 block. That block lists at most 64 runners with queued bulk work
-- and gives one of them the turn. It always started at the lowest id, so with
-- more than 64 importers the same 64 were served until one of them ran dry.
-- The walk now starts at an id made from the turn number and wraps round, so
-- each turn past the cap looks at another stretch of runners. Account ids are
-- random, so the starts spread over them evenly. With 64 runners or fewer the
-- walk still lists all of them, the list is sorted as before, and the turn
-- picks from it as before: a strict rotation.
--
-- Plan: every step stays `status = 'queued' and lane = 2` with a range on
-- owner, ordered by owner, limit 1, which is one descent of the partial index
-- jobs_queued_bulk_owner (owner, scheduled_at, id). The wrap costs at most two
-- descents more than the old walk, one to enter each half. LIMIT stops the
-- second half once the first has filled the list.
--
-- What does not change: the row is taken by the same UPDATE over the same
-- `for update skip locked` pick, so two workers cannot hold one job; an empty
-- pick still falls through to the lane's oldest row; and every claim still
-- sets owner to null, so no claimed or finished row carries it. The turn is
-- drawn once per visit to lane 2, now also when the lane is empty. The
-- signature, return shape and grants are the same, so a worker of any version
-- runs on either body.
--
-- 2. export_job_counts. The data export counted a runner's jobs by
-- payload->>user_id or owner. A segment_match job names only a run and a
-- photo job names its owner as owner_id, so once claimed they were in neither.
-- They are found here through the runs and routes the subject owns, when the
-- export asks, and nothing new is written on the row: after an account is
-- deleted its runs are gone and the job points at nobody. One pass over jobs,
-- where each page of the old read walked the table again.
--
-- Locks (docs/backend/migration_locks.md): functions only, no table lock and
-- no row written. A claim already running finishes on the body it started.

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
  v_owners uuid[];
  v_slots integer;
  v_owner uuid;
  v_turn bigint;
  v_from uuid;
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
    if v_lane = 2 then
      v_turn := nextval('private.job_bulk_turn');
      v_from := md5(v_turn::text)::uuid;
      with recursive ahead as (
        (select jo.owner
           from jobs jo
          where jo.status = 'queued' and jo.lane = 2 and jo.owner > v_from
          order by jo.owner
          limit 1)
        union all
        select (select jo.owner
                  from jobs jo
                 where jo.status = 'queued' and jo.lane = 2 and jo.owner > a.owner
                 order by jo.owner
                 limit 1)
          from ahead a
         where a.owner is not null
      ), behind as (
        (select jo.owner
           from jobs jo
          where jo.status = 'queued' and jo.lane = 2 and jo.owner <= v_from
          order by jo.owner
          limit 1)
        union all
        select (select jo.owner
                  from jobs jo
                 where jo.status = 'queued' and jo.lane = 2
                   and jo.owner > b.owner and jo.owner <= v_from
                 order by jo.owner
                 limit 1)
          from behind b
         where b.owner is not null
      )
      select array(
        select s.owner
          from (
            select a.owner from ahead a where a.owner is not null
            union all
            select b.owner from behind b where b.owner is not null
            limit 64
          ) s
         where exists (
           select 1 from jobs jo
            where jo.status = 'queued' and jo.lane = 2 and jo.owner = s.owner
              and jo.scheduled_at <= now()
         )
         order by s.owner
      ) into v_owners;
      v_slots := cardinality(v_owners);
      if v_slots > 0 then
        if exists (
          select 1 from jobs jo
           where jo.status = 'queued' and jo.lane = 2 and jo.owner is null
             and jo.scheduled_at <= now()
        ) then
          v_slots := v_slots + 1;
        end if;
        v_owner := v_owners[1 + (v_turn % v_slots)::integer];
        if v_owner is not null then
          return query
          update jobs j
          set status = 'running',
              attempts = j.attempts + 1,
              locked_at = now(),
              locked_by = worker_id,
              owner = null
          where j.id = (
            select j2.id
            from jobs j2
            where j2.status = 'queued'
              and j2.lane = 2
              and j2.owner = v_owner
              and j2.scheduled_at <= now()
              and (kind_filter is null or j2.kind = kind_filter)
              and j2.attempts < j2.max_attempts
            order by j2.scheduled_at, j2.id
            limit 1
            for update skip locked
          )
          returning j.id, j.kind, j.payload, j.attempts;
        else
          return query
          update jobs j
          set status = 'running',
              attempts = j.attempts + 1,
              locked_at = now(),
              locked_by = worker_id,
              owner = null
          where j.id = (
            select j2.id
            from jobs j2
            where j2.status = 'queued'
              and j2.lane = 2
              and j2.owner is null
              and j2.scheduled_at <= now()
              and (kind_filter is null or j2.kind = kind_filter)
              and j2.attempts < j2.max_attempts
            order by j2.scheduled_at, j2.id
            limit 1
            for update skip locked
          )
          returning j.id, j.kind, j.payload, j.attempts;
        end if;
        if found then
          return;
        end if;
      end if;
    end if;

    return query
    update jobs j
    set status = 'running',
        attempts = j.attempts + 1,
        locked_at = now(),
        locked_by = worker_id,
        owner = null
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

create function public.export_job_counts(p_user_id uuid)
returns table (kind text, count bigint)
language sql
stable
security invoker
set search_path = ''
as $$
  select j.kind, pg_catalog.count(*)
    from public.jobs j
   where j.owner = p_user_id
      or j.payload ->> 'user_id' = p_user_id::text
      or j.payload ->> 'owner_id' = p_user_id::text
      or coalesce(j.payload ->> 'run_id', j.payload ->> 'coverage_run_id')
         in (select r.id::text from public.runs r where r.user_id = p_user_id)
      or j.payload ->> 'coverage_route_id'
         in (select rt.id::text from public.routes rt where rt.user_id = p_user_id)
   group by j.kind;
$$;

revoke execute on function public.export_job_counts(uuid) from public, anon, authenticated;
grant execute on function public.export_job_counts(uuid) to service_role;

comment on function public.export_job_counts(uuid) is
  'The data export''s jobs summary: how many jobs of each kind are about the subject, in any status, found by the user, owner, run or route the job names. Service role only (decisions § 3423).';
