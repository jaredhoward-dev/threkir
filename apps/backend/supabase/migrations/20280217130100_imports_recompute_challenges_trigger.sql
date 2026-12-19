-- Attach private.recompute_challenges_for_imports (20280217130000). An update
-- runs it too: the connected import writes distance first and fills the rest
-- later, and a corrected import can reach a goal it missed.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on runs for an instant, catalogue-only. Its own file so no other
-- table's lock is held with it.

drop trigger if exists runs_import_recompute_challenges_insert on public.runs;
create trigger runs_import_recompute_challenges_insert
  after insert on public.runs
  referencing new table as new_runs
  for each statement execute function private.recompute_challenges_for_imports();

drop trigger if exists runs_import_recompute_challenges_update on public.runs;
create trigger runs_import_recompute_challenges_update
  after update on public.runs
  referencing new table as new_runs
  for each statement execute function private.recompute_challenges_for_imports();
