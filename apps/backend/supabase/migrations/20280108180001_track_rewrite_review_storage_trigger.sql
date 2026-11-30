-- Attaches private.runs_track_object_review (20280108180000) to
-- storage.objects (decisions § 2631).
--
-- Locks: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on storage.objects, held to
-- this file's commit, which follows at once: nothing here scans. postgres
-- holds TRIGGER on storage.objects (precedent: runs_track_object_rewritten,
-- 20270719000020). Drop-then-create, so a re-run ends in the same state.

drop trigger if exists runs_track_object_review on storage.objects;
create trigger runs_track_object_review
  after insert or update on storage.objects
  for each row
  when (new.bucket_id = 'runs')
  execute function private.runs_track_object_review();
