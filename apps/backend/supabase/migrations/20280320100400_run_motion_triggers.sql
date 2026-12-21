-- Attach the moving time and splits trigger to runs (20280320100300,
-- decisions § 3123): a finished run whose track lands, a run in progress
-- that finishes, or a recorder's run whose distance_m changes (the server
-- recompute, a hand edit; its split axis is scaled to it) queues a run_motion
-- job.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on runs for an instant, catalogue-only. `create or replace`
-- rather than drop and create, because DROP TRIGGER takes ACCESS EXCLUSIVE.

create or replace trigger runs_enqueue_motion_insert
  after insert on public.runs
  for each row
  when (
    new.track_url <> ''
    and (new.metadata -> 'in_progress') is distinct from 'true'::jsonb
  )
  execute function private.runs_enqueue_motion();

create or replace trigger runs_enqueue_motion_update
  after update on public.runs
  for each row
  when (
    new.track_url <> ''
    and (new.metadata -> 'in_progress') is distinct from 'true'::jsonb
    and (
      new.track_url is distinct from old.track_url
      or (old.metadata -> 'in_progress') = 'true'::jsonb
      or (new.source in ('app', 'watch') and new.distance_m is distinct from old.distance_m)
    )
  )
  execute function private.runs_enqueue_motion();
