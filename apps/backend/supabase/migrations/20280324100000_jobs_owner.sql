-- Bulk jobs carry the runner they belong to (issue #1638, decisions § 3129).
--
-- Inside lane 2 the claim is oldest first, so one runner's 4,000-job import
-- is drained before a second runner's import starts. To take turns the claim
-- has to know whose each row is. `jobs.owner` is the user_id of the run a
-- bulk job names, set by the same BEFORE INSERT trigger that sets the lane.
-- Urgent and normal rows leave it null: nothing reads it there, and the index
-- of 20280324100100 holds lane 2 only, so their insert path gains no index
-- write.
--
-- No foreign key: the column only orders claims, a stale value is harmless
-- (a deleted runner's rows keep their turn until the worker has dropped
-- them), and a key to auth.users would add a lookup and a lock to every bulk
-- insert and a scan of jobs to every account deletion.
--
-- private.job_owner reads the run from the payload without a kind list, so it
-- cannot drift from private.job_lane's: the trigger asks only for a row that
-- function already put in lane 2. A bulk kind added later whose payload names
-- its run some other way gets a null owner, which the claim serves oldest
-- first as before.
--
-- Locks (docs/backend/migration_locks.md): ADD COLUMN of a nullable column
-- without a default is catalogue-only, and CREATE OR REPLACE FUNCTION takes no
-- table lock; the trigger stays bound. The index has 20280324100100 to itself;
-- the backfill of rows already queued and the claim follow in 20280324100200.

alter table public.jobs add column owner uuid;

comment on column public.jobs.owner is
  'For a bulk (lane 2) job, the user_id of the run it names; null otherwise. Set by jobs_set_lane from private.job_owner. No foreign key: claim_next_job reads it only to take turns between importers (decisions § 3129).';

create or replace function private.job_owner(p_payload jsonb)
returns uuid
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_run uuid;
begin
  v_run := coalesce(p_payload ->> 'run_id', p_payload ->> 'coverage_run_id')::uuid;
  if v_run is null and p_payload ? 'photo_id' then
    select p.run_id into v_run from run_photos p where p.id = (p_payload ->> 'photo_id')::uuid;
  end if;
  return (select r.user_id from runs r where r.id = v_run);
exception when invalid_text_representation then
  return null;
end;
$$;

revoke execute on function private.job_owner(jsonb) from public, anon, authenticated;

create or replace function public.jobs_set_lane()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
begin
  new.lane := private.job_lane(new.kind, new.payload);
  new.owner := case when new.lane = 2 then private.job_owner(new.payload) end;
  return new;
end;
$$;

revoke execute on function public.jobs_set_lane() from public, anon, authenticated;
