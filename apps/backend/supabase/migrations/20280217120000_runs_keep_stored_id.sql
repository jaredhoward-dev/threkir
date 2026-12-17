-- A write that would change a run's id keeps the stored run (issue #1638,
-- decisions § 3018).
--
-- Importing one archive on the web and then on the phone gives one activity
-- two ids: the web's row has a random one, the phone derives its own. The
-- phone's upsert is keyed on (user_id, external_id), so it reached the web's
-- row and set its id. A run that anything referenced (a matched track, a
-- photo, kudos) was refused with a foreign key error and retried for ever; one
-- that nothing referenced had its id rewritten under every link to it.
--
-- The stored row wins whole, not only its id. The sender has never seen this
-- row, and its copy can hold less (an older phone import has no heart rate and
-- no elevation), so letting the other columns through would undo what the first
-- import stored. The statement succeeds, so the sender stops retrying. A
-- re-import under the same id still updates as before.
--
-- The name sorts first among the BEFORE ROW triggers on runs, so every later
-- one sees the row unchanged.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER, SHARE ROW EXCLUSIVE
-- on runs for an instant.

create or replace function public.runs_keep_stored_id()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if new.id is distinct from old.id then
    return old;
  end if;
  return new;
end;
$$;

revoke execute on function public.runs_keep_stored_id() from public, anon, authenticated;

drop trigger if exists runs_a_keep_stored_id on public.runs;
create trigger runs_a_keep_stored_id
  before update on public.runs
  for each row execute function public.runs_keep_stored_id();
