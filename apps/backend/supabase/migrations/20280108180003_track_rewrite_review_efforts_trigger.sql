-- Attaches private.global_segment_efforts_rewritten_track (20280108180000) to
-- global_segment_efforts: a new effort on a run whose scored track its owner
-- rewrote is inserted under review (decisions § 2631).
--
-- Locks: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on global_segment_efforts
-- for an instant. No scan.

drop trigger if exists global_segment_efforts_rewritten_track on public.global_segment_efforts;
create trigger global_segment_efforts_rewritten_track
  before insert on public.global_segment_efforts
  for each row
  execute function private.global_segment_efforts_rewritten_track();
