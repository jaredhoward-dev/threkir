-- Attaches private.runs_choice_adds_course_times (20280629100000, decisions
-- § 3419), alone in its file: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on
-- runs, which writers wait for and readers do not, and it is held to this
-- file's commit (docs/backend/migration_locks.md). Nothing scans.

create trigger runs_choice_adds_course_times
  after update of route_id, event_id on public.runs
  for each row
  when (old.route_id is distinct from new.route_id or old.event_id is distinct from new.event_id)
  execute function private.runs_choice_adds_course_times();
