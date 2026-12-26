-- Records what Strava said when its link imports a run (decisions § 3412). In
-- its own file because `runs` is a busy table: CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE for the catalog write, and nothing is scanned
-- (docs/backend/migration_locks.md).
--
-- metadata.import_provenance_by is written only by a trigger, for a run the
-- server inserted, so a run from the runner's own Strava archive never matches.
create trigger runs_follow_strava_activity
  after insert on public.runs
  for each row
  when (
    new.source = 'strava'
    and new.external_id ~ '^strava:[0-9]{1,18}$'
    and new.metadata ->> 'import_provenance_by' = 'server'
  )
  execute function private.follow_strava_activity();
