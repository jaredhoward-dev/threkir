-- A run never completes a workout that moved to another day after it started
-- (issue #1672, M1).
--
-- `metadata.plan_workout_id` links a run to the workout it was started from at
-- any distance and on any day, because running Tuesday's session on Wednesday
-- is a choice. A phone or watch holding a stale plan made no such choice: it
-- started "today's workout" after the workout had been moved to Friday, and
-- the link ticked Friday's session off.
--
-- `metadata.plan_workout_date` is the date the workout carried on the device
-- when the run started. When the workout's date is now a different one, the
-- explicit link is not made and the run goes through the same-day match like
-- any other run. A run without the key (an older build, a watch) links as
-- before.
--
-- Only the date check is new; the rest of the body is 20270901000001's.
set search_path = public, extensions;

create or replace function private.link_explicit_plan_workout(p_run_id uuid, p_user uuid, p_workout_id uuid)
returns date
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_day date;
  v_started_as text;
begin
  perform pg_advisory_xact_lock(hashtext('plan_match:' || p_user::text));

  select pw.scheduled_date into v_day
  from plan_workouts pw
  join plan_weeks wk on wk.id = pw.week_id
  join training_plans tp on tp.id = wk.plan_id
  where pw.id = p_workout_id
    and tp.user_id = p_user
    and not tp.is_template
    and (pw.completed_run_id is null
         or pw.completed_run_id = p_run_id
         or exists (select 1 from private.plan_workout_auto_links a where a.workout_id = pw.id))
    and not exists (
      select 1 from private.plan_workout_link_refusals f
      where f.workout_id = pw.id and f.run_id = p_run_id
    )
  for update of pw;

  if v_day is null then
    return null;
  end if;

  select r.metadata ->> 'plan_workout_date' into v_started_as
  from runs r where r.id = p_run_id;
  if v_started_as ~ '^\d{4}-\d{2}-\d{2}$' and v_started_as <> to_char(v_day, 'YYYY-MM-DD') then
    return null;
  end if;

  -- Neither change below is the runner taking a run off a workout, so the
  -- guard records no refusal for either.
  perform set_config('threkir.plan_matcher', 'on', true);

  -- The run may already hold another workout through the matcher; the
  -- explicit link replaces it, so the run is never linked twice.
  with released as (
    update plan_workouts pw
    set completed_run_id = null, completed_at = null
    where pw.completed_run_id = p_run_id
      and pw.id <> p_workout_id
      and exists (select 1 from private.plan_workout_auto_links a where a.workout_id = pw.id)
    returning pw.id
  )
  delete from private.plan_workout_auto_links a
  using released
  where a.workout_id = released.id;

  update plan_workouts
  set completed_run_id = p_run_id,
      manually_completed = false,
      completed_at = coalesce(case when completed_run_id = p_run_id then completed_at end, now()),
      skipped_at = null
  where id = p_workout_id;
  -- The link is explicit now, even when the matcher had made the same one.
  delete from private.plan_workout_auto_links where workout_id = p_workout_id;
  perform set_config('threkir.plan_matcher', 'off', true);

  return v_day;
end;
$$;

revoke execute on function private.link_explicit_plan_workout(uuid, uuid, uuid) from public, anon, authenticated;
