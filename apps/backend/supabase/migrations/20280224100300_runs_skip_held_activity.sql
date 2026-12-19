-- A phone cannot write back an activity the Strava repair holds (issue #1638,
-- decisions § 3018).
--
-- private.hold_misfiled_strava_activities moves a ride an archive import saved
-- as a run out of `runs`. A phone that imported it still has its own copy,
-- marked synced, and nothing tells it the row has gone. Once the runner edits
-- that copy, the phone pushes it again under the same id: an insert, since the
-- row is no longer there, which undid the hold and left the held copy behind
-- it for a restore to trip over.
--
-- The insert of a held id is skipped, not refused: the phone reads a skipped
-- row as a landed one and stops retrying, where an error would be retried for
-- ever. private.restore_held_strava_activities is let through: it sets
-- threkir.restoring_held_activities for its own transaction, which no API
-- caller can do.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER, SHARE ROW EXCLUSIVE
-- on runs for an instant.

create or replace function public.runs_skip_held_activity()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  if current_setting('threkir.restoring_held_activities', true) = 'on' then
    return new;
  end if;
  if exists (select 1 from private.held_strava_activities h where h.run_id = new.id) then
    return null;
  end if;
  return new;
end;
$$;

revoke execute on function public.runs_skip_held_activity() from public, anon, authenticated;

drop trigger if exists runs_a_skip_held_activity on public.runs;
create trigger runs_a_skip_held_activity
  before insert on public.runs
  for each row execute function public.runs_skip_held_activity();
