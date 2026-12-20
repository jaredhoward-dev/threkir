-- Attach private.runs_climb_track_rewritten (20280303100200, decisions § 3107)
-- to storage.objects: a run's track uploaded again at the same path clears
-- the climb of the old bytes and queues it again.
--
-- Its own file because it locks a different table from the runs triggers
-- (docs/backend/migration_locks.md § One table per migration). CREATE TRIGGER
-- takes SHARE ROW EXCLUSIVE on storage.objects for an instant, catalogue-only;
-- `postgres` holds TRIGGER on it (20270719000020).

create or replace trigger runs_climb_track_rewritten
  after insert or update on storage.objects
  for each row
  when (new.bucket_id = 'runs')
  execute function private.runs_climb_track_rewritten();
