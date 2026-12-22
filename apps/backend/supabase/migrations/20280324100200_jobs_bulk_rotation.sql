-- The bulk lane takes turns between importers (issue #1638, decisions § 3129).
--
-- claim_next_job is 20280217100000's body written out whole (bare-body rule,
-- apps/backend/CLAUDE.md) with one block added ahead of the lane's own query,
-- entered for lane 2 only. Lanes 0 and 1, the kind filter, the one-in-ten
-- turns, the return shape and the grants are unchanged.
--
-- The block lists up to 64 runners who have queued bulk rows (a loose scan of
-- jobs_queued_bulk_owner: one index descent per runner, no row lock), picks
-- one by private.job_bulk_turn and claims that runner's oldest claimable row.
-- Rows without an owner share one more turn of their own, which claims the
-- oldest claimable row among them, not the lane's oldest row: that one is
-- usually the biggest importer's, who would then be served twice in three
-- turns against one other runner. Whenever the pick claims nothing (the
-- rows of the runner, or the rows without an owner, are all locked by other
-- workers, scheduled later, out of attempts or of another kind than the
-- filter) the claim falls through to the lane's oldest-first query, so it
-- returns a row whenever the previous body would have.
--
-- A runner takes a slot only with a row due now, and so do the rows without
-- an owner: a retry storm can leave thousands of a runner's rows scheduled
-- later, and each of that runner's turns would fall through to the oldest
-- importer. The check is one more descent of the same index per listed
-- runner (owner = x and scheduled_at <= now() stops at x's first entry), not
-- a filter on the walk that lists them, which would read every deferred
-- entry of a runner to step over them. It is applied to the 64 listed, so
-- the work stays bounded. It does not look at the kind filter or at
-- attempts; a turn lost to either still falls through.
--
-- Every claim clears the row's owner. The column is read for queued rows
-- only, and a finished row is kept 30 days (private.purge_stale_jobs), so a
-- row that kept it would hold a deleted runner's id for a month after the
-- account was erased. In lanes 0 and 1 the column is already null. A bulk row
-- put back in the queue for a retry is therefore one without an owner.
--
-- The turn is a sequence of its own rather than private.job_claim_turn: that
-- one advances on every claim and bulk goes first only when it is a multiple
-- of ten, which would hand every such turn to the same runner of two.
--
-- Locks (docs/backend/migration_locks.md): the UPDATE takes row locks on
-- queued bulk rows only, which a concurrent claim skips. CREATE SEQUENCE and
-- CREATE OR REPLACE FUNCTION take no table lock.

update public.jobs j
   set owner = private.job_owner(j.payload)
 where j.status = 'queued'
   and j.lane = 2
   and j.owner is null;

create sequence private.job_bulk_turn;
revoke all on sequence private.job_bulk_turn from public, anon, authenticated;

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
      with recursive o as (
        (select jo.owner
           from jobs jo
          where jo.status = 'queued' and jo.lane = 2 and jo.owner is not null
          order by jo.owner
          limit 1)
        union all
        select (select jo.owner
                  from jobs jo
                 where jo.status = 'queued' and jo.lane = 2 and jo.owner > o.owner
                 order by jo.owner
                 limit 1)
          from o
         where o.owner is not null
      )
      select array(
        select s.owner
          from (select o.owner from o where o.owner is not null limit 64) s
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
        v_owner := v_owners[1 + (nextval('private.job_bulk_turn') % v_slots)::integer];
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
