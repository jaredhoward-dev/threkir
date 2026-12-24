-- Runs in Recently deleted (decisions § 3224): a run in the trash is not
-- inserted again beside itself.
-- Alone in its file, so it holds a lock on no other table
-- (docs/backend/migration_locks.md § One table per migration).

create trigger runs_a_skip_trashed
  before insert on public.runs
  for each row execute function private.runs_skip_trashed();
