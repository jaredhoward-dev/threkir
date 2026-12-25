-- A finished gym workout cannot be marked a draft again (decisions § 3273).
--
-- A guided session in flight is a gym_workouts row whose metadata carries
-- `gym_session_draft`. Finish and "Save as is" write the bag without the key,
-- and history, totals, the routine panel and the connector all read a row that
-- still has it as not yet a workout. Every draft save writes the whole bag by
-- id (web: UPDATE; phone: upsert on the primary key, then UPDATE), so one that
-- reached the server after the finish put the key back and the finished
-- workout dropped out of all of them. A browser tab that closed with the save
-- still out, or a phone that held an unsent copy of a session finished
-- elsewhere, has no client left to put it right.
--
-- The key is born with the row: every writer's first save of a session is the
-- INSERT that carries it, and no flow adds it to a row that exists. So a row
-- without the key is a logged workout, and an UPDATE may keep the key or drop
-- it but never add it. That needs no new column and no clock.
--
-- The write is refused rather than quietly kept. Both clients follow the row
-- with a delete and re-insert of its sets, and a save that appeared to succeed
-- would go on to replace the finished workout's sets with the draft's. GYFD1
-- is this refusal's own code, so a client can tell it from a failure and stop
-- sending the save.
--
-- An upsert that finds no row is an INSERT and is not touched; one that finds
-- a row runs this as its UPDATE.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER, SHARE ROW EXCLUSIVE
-- on gym_workouts for an instant. No rows are read or rewritten.

create or replace function public.gym_workouts_keep_finished()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  raise exception 'gym workout % is already logged; a session draft cannot be saved over it', old.id
    using errcode = 'GYFD1';
end;
$$;

revoke execute on function public.gym_workouts_keep_finished() from public, anon, authenticated;

drop trigger if exists gym_workouts_keep_finished on public.gym_workouts;
create trigger gym_workouts_keep_finished
  before update on public.gym_workouts
  for each row
  when (new.metadata ? 'gym_session_draft' and not (old.metadata ? 'gym_session_draft'))
  execute function public.gym_workouts_keep_finished();
