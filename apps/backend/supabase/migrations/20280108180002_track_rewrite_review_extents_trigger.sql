-- Attaches private.run_track_extents_keep_scored_hash (20280108180000) to
-- run_track_extents, so every scoring pass records the eTag of the bytes it
-- scored (decisions § 2631).
--
-- Locks: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on run_track_extents for an
-- instant; only record_segment_match writes that table. No scan.

drop trigger if exists run_track_extents_keep_scored_hash on public.run_track_extents;
create trigger run_track_extents_keep_scored_hash
  after insert or update of track_version on public.run_track_extents
  for each row
  execute function private.run_track_extents_keep_scored_hash();
