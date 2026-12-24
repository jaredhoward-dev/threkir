-- The plan_weeks half of 20280422180000 (decisions § 3210), alone in its file:
-- a plan being saved writes plan_weeks and then plan_workouts, so one
-- transaction locking plan_workouts and then plan_weeks deadlocks with it
-- (docs/backend/migration_locks.md § One table per migration).

-- A deleted week takes its workouts with it, and by commit their week row is
-- gone, so the plan is read off the week itself.
create constraint trigger plan_weeks_recheck_workout_advice
  after delete on plan_weeks
  deferrable initially deferred
  for each row
  execute function private.recheck_workout_advice();
