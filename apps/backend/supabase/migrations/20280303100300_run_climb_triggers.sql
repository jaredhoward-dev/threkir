-- Attach the climb triggers to runs (20280303100200, decisions § 3107).
--
-- A run in progress is left alone: its track is still growing, and a stored
-- climb is never overwritten. Its finishing write fires the update trigger.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on runs for an instant, catalogue-only. `create or replace` rather
-- than drop and create, because DROP TRIGGER takes ACCESS EXCLUSIVE.

create or replace trigger runs_keep_elevation_gain
  before update on public.runs
  for each row
  when (old.elevation_gain_m is not null and new.elevation_gain_m is null)
  execute function private.runs_keep_elevation_gain();

create or replace trigger runs_enqueue_climb_insert
  after insert on public.runs
  for each row
  when (
    new.elevation_gain_m is null
    and new.track_url <> ''
    and (new.metadata -> 'in_progress') is distinct from 'true'::jsonb
  )
  execute function private.runs_enqueue_climb();

create or replace trigger runs_enqueue_climb_update
  after update on public.runs
  for each row
  when (
    new.elevation_gain_m is null
    and new.track_url <> ''
    and (new.metadata -> 'in_progress') is distinct from 'true'::jsonb
    and (
      new.track_url is distinct from old.track_url
      or (old.metadata -> 'in_progress') = 'true'::jsonb
    )
  )
  execute function private.runs_enqueue_climb();
