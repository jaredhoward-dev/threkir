-- Remember a Strava athlete as another takes its place on the account
-- (20280726100100, decisions § 3532).
--
-- Not on delete: only an account's own deletion removes the row, and there is
-- nothing to follow after that.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on integrations for an instant, catalogue-only. Its own file so no
-- other table's lock is held with it.
create trigger integrations_remember_former_strava_link
  after update of external_id on public.integrations
  for each row
  when (old.provider = 'strava' and new.provider = 'strava' and old.external_id is distinct from new.external_id)
  execute function private.remember_former_strava_link();
