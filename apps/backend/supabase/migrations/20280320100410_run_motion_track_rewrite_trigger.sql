-- Attach private.runs_motion_track_rewritten (20280320100300, decisions
-- § 3123) to storage.objects: a run's track uploaded again queues its moving
-- time and splits again.
--
-- Its own file because it locks a different table from the runs triggers
-- (docs/backend/migration_locks.md § One table per migration). CREATE TRIGGER
-- takes SHARE ROW EXCLUSIVE on storage.objects for an instant, catalogue-only;
-- `postgres` holds TRIGGER on it (20270719000020).

create or replace trigger runs_motion_track_rewritten
  after insert or update on storage.objects
  for each row
  when (new.bucket_id = 'runs')
  execute function private.runs_motion_track_rewritten();
