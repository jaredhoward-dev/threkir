-- Replaces the BEFORE INSERT trigger global_segment_efforts_rewritten_track
-- (20280108180003) with an AFTER INSERT trigger that holds every new `ok`
-- effort on a run whose scored track its owner rewrote, whatever the run's
-- current board standing, through private.set_segment_effort_state
-- (20280109210000, decisions § 2631). AFTER, so the owner's insert policy
-- checks the row as the client wrote it and the hold follows.
--
-- Row-level AFTER triggers fire before the statement-level award trigger
-- global_segment_efforts_award_park_achievements, so a held new effort is
-- never awarded (the awarders read private.effort_counts_on_boards).
--
-- Locks: DROP / CREATE TRIGGER take SHARE ROW EXCLUSIVE on
-- global_segment_efforts, held to this file's commit, which follows at once.
-- No scan. Drop-then-create, so a re-run ends in the same state.

drop trigger if exists global_segment_efforts_rewritten_track on public.global_segment_efforts;
drop function if exists private.global_segment_efforts_rewritten_track();

drop trigger if exists global_segment_efforts_hold_rewritten on public.global_segment_efforts;
create trigger global_segment_efforts_hold_rewritten
  after insert on public.global_segment_efforts
  for each row
  when (new.state = 'ok')
  execute function private.global_segment_efforts_hold_rewritten();
