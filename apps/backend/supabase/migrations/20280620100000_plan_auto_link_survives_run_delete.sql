-- A planned workout handed to another run by a delete stays the matcher's
-- (decisions § 3376).
--
-- Deleting a run clears completed_run_id through the foreign key. Postgres
-- queues the AFTER triggers of that update until the outer DELETE's own have
-- run, so plan_workout_auto_link_guard fired after the re-match had given the
-- workout to another run of that day and marked it, outside the matcher's GUC,
-- and removed the mark. The tick then read as the runner's own and no closer
-- run could take it.
--
-- The guard now knows the foreign key's update by its old run being gone, and
-- drops the mark only when the workout is still open. Every other change drops
-- it as before.
--
-- Marks already lost are not put back: nothing tells such a tick from one the
-- runner made.
--
-- Lock (docs/backend/migration_locks.md): one function is replaced; no table
-- or trigger is touched.

create or replace function private.plan_workout_auto_link_guard()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_old_run_exists boolean;
begin
  if coalesce(current_setting('threkir.plan_matcher', true), '') = 'on' then
    return null;
  end if;
  v_old_run_exists := exists (select 1 from runs where id = old.completed_run_id);

  if old.completed_run_id is not null and new.completed_run_id is null and not v_old_run_exists then
    -- The run was deleted. NEW is the row as the foreign key left it; the
    -- re-match may have linked another run since, so the stored row decides.
    delete from private.plan_workout_auto_links a
    where a.workout_id = new.id
      and exists (select 1 from plan_workouts pw where pw.id = new.id and pw.completed_run_id is null);
    return null;
  end if;

  delete from private.plan_workout_auto_links where workout_id = new.id;
  if old.completed_run_id is distinct from new.completed_run_id and v_old_run_exists then
    insert into private.plan_workout_link_refusals (workout_id, run_id)
    values (new.id, old.completed_run_id)
    on conflict do nothing;
  end if;
  return null;
end;
$$;

revoke execute on function private.plan_workout_auto_link_guard() from public, anon, authenticated;
