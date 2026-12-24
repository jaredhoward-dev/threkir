-- Runs in Recently deleted (decisions § 3224): a restore announces nothing.
-- Alone in its file, so it holds a lock on no other table
-- (docs/backend/migration_locks.md § One table per migration).

create trigger notifications_a_quiet_restore
  before insert on public.notifications
  for each row when (current_setting('threkir.restoring_run', true) = 'on')
  execute function private.skip_while_restoring_run();
