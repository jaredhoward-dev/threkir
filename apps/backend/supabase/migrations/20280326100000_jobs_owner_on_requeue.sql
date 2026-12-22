-- A bulk job that returns to the queue carries its runner again (issue
-- #1638, decisions § 3149).
--
-- claim_next_job clears jobs.owner on every claim (§ 3129), and nothing set it
-- back: a bulk row deferred for a retry, or put back by finish_job, waited in
-- the one ownerless turn with every other runner's retries, and neither
-- delete-account's drain nor the data export's jobs summary, which find a
-- queued bulk row by owner, could see it. The owner is now derived again
-- whenever a lane 2 row's status becomes queued, by a trigger rather than in
-- defer_job and finish_job, so a path added later is covered too. A row whose
-- run is gone, or whose payload a terminal scrub emptied, gets null as before.
--
-- Lock: create trigger takes SHARE ROW EXCLUSIVE on jobs for the catalog
-- write only; no row is read or rewritten.

create or replace function private.jobs_requeue_owner()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
begin
  new.owner := private.job_owner(new.payload);
  return new;
end;
$$;

revoke execute on function private.jobs_requeue_owner() from public, anon, authenticated;

create trigger jobs_requeue_owner
  before update of status on public.jobs
  for each row
  when (new.status = 'queued' and old.status is distinct from 'queued' and new.lane = 2)
  execute function private.jobs_requeue_owner();
