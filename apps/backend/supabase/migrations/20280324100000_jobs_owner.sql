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
-- No foreign key: the column only orders claims, and a key to auth.users
-- would add a lookup and a lock to every bulk insert. It is not left to go
-- stale either: the claim of 20280324100200 clears it, so only a queued row
-- carries a runner's id, and delete-account removes the queued rows of the
-- account it erases.
--
-- private.job_owner reads the run from the payload without a kind list, so it
-- cannot drift from private.job_lane's: the trigger asks only for a row that
-- function already put in lane 2. A bulk kind added later whose payload names
-- its run some other way gets a null owner, which the claim serves in the
-- turn the rows without an owner share.
--
-- Locks (docs/backend/migration_locks.md): ADD COLUMN of a nullable column
-- without a default is catalogue-only, and CREATE OR REPLACE FUNCTION takes no
-- table lock; the trigger stays bound. The index has 20280324100100 to itself;
-- the backfill of rows already queued and the claim follow in 20280324100200.

alter table public.jobs add column owner uuid;

comment on column public.jobs.owner is
  'For a queued bulk (lane 2) job, the user_id of the run it names; null otherwise. Set by jobs_set_lane from private.job_owner and cleared by claim_next_job, which reads it only to take turns between importers; delete-account removes an erased account''s queued rows. No foreign key (decisions § 3129).';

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
