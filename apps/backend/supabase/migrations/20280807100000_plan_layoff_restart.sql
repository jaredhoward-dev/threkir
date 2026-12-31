-- A layoff of 28 days or more eases the first week however the plan was
-- started again (issue #1753, decisions § 3636). Before, a plan started over
-- forgot any pause (20280806100000, decisions § 3629).
--
-- A plan is started over when its start moves to the day the pause ended or
-- later (Shift dates), when an ended plan is made active again, and when
-- restart_training_plan copies it. A pause here is the one the plan was last
-- resumed from, or a break the runner answered with "Keep the plan as it is"
-- (user_settings.prefs.plan_break_dismissed, answer 'kept'). Under 28 of the
-- runner's local days it is still forgotten.
--
-- 1. Shift dates keeps the stored pause of a layoff. The clients read the kept
--    break themselves and move the return to the new start's first session.
-- 2. Made active again, the plan has no new start to land on, so the pause is
--    stored as ending now and the days from today are eased, unless the
--    runner is running again (private.running_again, the clients' rule).
-- 3. A restart writes the layoff onto the new plan.
-- 4. Once only: an ease already applied to the plan is put back when it is
--    started over, and its occurrence key is freed, so the new start is eased
--    once from the original week. A week the runner put back themselves keeps
--    its key and is not eased again. A restart copies the original week.
--
-- Released apps need no change for 2 to 4. After a shift they still ease from
-- the day the old pause ended, so until they update a start later than that
-- eases less, or nothing, never twice.
--
-- Locks: functions and column comments only. The trigger is unchanged, and no
-- row is rewritten.

create function private.plan_layoff(p_plan public.training_plans)
returns table (started_at timestamptz, ended_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tz text;
  v_kept jsonb;
  v_from timestamptz;
  v_until timestamptz;
begin
  select us.prefs ->> 'time_zone', us.prefs -> 'plan_break_dismissed'
    into v_tz, v_kept
  from public.user_settings us
  where us.user_id = p_plan.user_id;

  if v_kept ->> 'answer' = 'kept' and v_kept ->> 'plan_id' = p_plan.id::text
     and v_kept ->> 'from' ~ '^\d{4}-\d{2}-\d{2}$'
     and v_kept ->> 'until' ~ '^\d{4}-\d{2}-\d{2}$' then
    begin
      v_from := ((v_kept ->> 'from')::date + time '12:00') at time zone coalesce(v_tz, 'UTC');
      v_until := ((v_kept ->> 'until')::date + time '12:00') at time zone coalesce(v_tz, 'UTC');
    exception when datetime_field_overflow or invalid_parameter_value then
      v_from := null;
      v_until := null;
    end;
  end if;

  return query
  select w.a, w.b
  from (values
    (p_plan.last_pause_started_at, p_plan.last_pause_ended_at),
    (v_from, v_until)
  ) as w(a, b)
  where private.athlete_local_date(v_tz, w.b) - private.athlete_local_date(v_tz, w.a) >= 28
  order by w.b desc
  limit 1;
end;
$$;

comment on function private.plan_layoff(public.training_plans) is
  'The later of a plan''s last pause and its kept break that lasted 28 local days or more; no row without one.';

revoke execute on function private.plan_layoff(public.training_plans) from public, anon, authenticated;

create function private.running_again(p_user_id uuid, p_since timestamptz)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tz text;
  v_today date;
  v_from date;
begin
  select us.prefs ->> 'time_zone' into v_tz
  from public.user_settings us
  where us.user_id = p_user_id;
  v_today := private.athlete_local_date(v_tz, now());
  v_from := greatest(private.athlete_local_date(v_tz, p_since), v_today - 28);

  return (
    select count(distinct d.day) >= 4 and min(d.day) <= v_today - 7
    from (
      select private.athlete_local_date(v_tz, r.started_at) as day
      from public.runs r
      where r.user_id = p_user_id
        and coalesce(r.activity_type, 'run') in ('run', 'stroller')
        and r.started_at >= now() - interval '30 days'
    ) d
    where d.day >= v_from and d.day < v_today
  );
end;
$$;

comment on function private.running_again(uuid, timestamptz) is
  'Four or more run days since p_since and in the last 28, the first a week ago or more. '
  'The clients'' copy is runningAgain in the plan_adjust_view parity pair.';

revoke execute on function private.running_again(uuid, timestamptz) from public, anon, authenticated;

-- A workout as it was before any pause_return ease still standing on it. The
-- day is not compared: a shift moves the workout and leaves the ease on it.
create function private.without_pause_ease(p_plan_id uuid, p_workout public.plan_workouts)
returns public.plan_workouts
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  ch jsonb;
begin
  for ch in
    select e.value
    from public.plan_adjustments pa, jsonb_array_elements(pa.changes) e
    where pa.plan_id = p_plan_id
      and pa.trigger = 'pause_return'
      and pa.reverted_at is null
      and e.value ->> 'workout_id' = p_workout.id::text
    order by pa.created_at desc
  loop
    if p_workout.kind::text = ch -> 'after' ->> 'kind'
       and p_workout.target_distance_m is not distinct from
           round((ch -> 'after' ->> 'target_distance_m')::numeric, 2) then
      p_workout.target_distance_m := round((ch -> 'before' ->> 'target_distance_m')::numeric, 2);
      p_workout.target_duration_seconds := (ch -> 'restore' ->> 'target_duration_seconds')::integer;
      p_workout.structure := private.savable_workout_structure(
        nullif(ch -> 'restore' -> 'structure', 'null'::jsonb));
    end if;
  end loop;
  return p_workout;
end;
$$;

revoke execute on function private.without_pause_ease(uuid, public.plan_workouts) from public, anon, authenticated;

create function private.put_back_pause_eases(p_plan_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_restored uuid[];
  v_adj record;
begin
  with target as (
    select o.*
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    cross join lateral private.without_pause_ease(p_plan_id, wo) o
    where w.plan_id = p_plan_id
      and wo.completed_run_id is null
      and not wo.manually_completed
      and wo.skipped_at is null
      and o.target_distance_m is distinct from wo.target_distance_m
  ), put_back as (
    update public.plan_workouts wo
    set target_distance_m = t.target_distance_m,
        target_duration_seconds = t.target_duration_seconds,
        structure = t.structure
    from target t
    where wo.id = t.id
    returning wo.id
  )
  select coalesce(array_agg(p.id), '{}') into v_restored from put_back p;

  for v_adj in
    update public.plan_adjustments pa
    set reverted_at = now(),
        restored_count = (
          select count(*) from jsonb_array_elements(pa.changes) e
          where (e.value ->> 'workout_id')::uuid = any (v_restored)),
        occurrence_key = 'pause_return:started_over:' || pa.id::text
    where pa.plan_id = p_plan_id
      and pa.trigger = 'pause_return'
      and pa.reverted_at is null
    returning pa.id
  loop
    perform private.settle_plan_adjustment_notice(v_adj.id);
  end loop;
end;
$$;

revoke execute on function private.put_back_pause_eases(uuid) from public, anon, authenticated;

create or replace function private.stamp_plan_paused_at()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tz text;
  v_reopened boolean := new.status = 'active' and old.status not in ('active', 'paused');
  v_past_pause boolean := false;
  v_past_kept boolean := false;
  v_layoff record;
  v_kept jsonb;
begin
  if new.status = 'paused' and old.status is distinct from 'paused' then
    new.paused_at := now();
  elsif new.status is distinct from 'paused' then
    if old.status = 'paused' and new.status = 'active' then
      new.last_pause_started_at := old.paused_at;
      new.last_pause_ended_at := case when old.paused_at is null then null else now() end;
    end if;
    new.paused_at := null;
  end if;

  if new.start_date is distinct from old.start_date then
    select us.prefs ->> 'time_zone', us.prefs -> 'plan_break_dismissed'
      into v_tz, v_kept
    from public.user_settings us
    where us.user_id = new.user_id;
    -- Without a stored time zone the runner's day may be one before UTC's.
    v_past_pause := coalesce(
      new.start_date >= private.athlete_local_date(v_tz, new.last_pause_ended_at)
        - case when v_tz is null then 1 else 0 end, false);
    v_past_kept := coalesce(
      v_kept ->> 'answer' = 'kept'
        and v_kept ->> 'plan_id' = new.id::text
        and to_char(new.start_date, 'YYYY-MM-DD') >= v_kept ->> 'until', false);
  end if;
  if not (v_reopened or v_past_pause or v_past_kept) then
    return new;
  end if;

  perform private.put_back_pause_eases(new.id);

  if v_reopened then
    select l.started_at, l.ended_at into v_layoff from private.plan_layoff(new) l;
    if v_layoff.started_at is null or private.running_again(new.user_id, v_layoff.ended_at) then
      new.last_pause_started_at := null;
      new.last_pause_ended_at := null;
    else
      new.last_pause_started_at := v_layoff.started_at;
      new.last_pause_ended_at := now();
    end if;
  elsif v_past_pause
        and private.athlete_local_date(v_tz, new.last_pause_ended_at)
            - private.athlete_local_date(v_tz, new.last_pause_started_at) < 28 then
    new.last_pause_started_at := null;
    new.last_pause_ended_at := null;
  end if;
  return new;
end;
$$;

revoke execute on function private.stamp_plan_paused_at() from public, anon, authenticated;

comment on column public.training_plans.last_pause_started_at is
  'When the pause the plan was last resumed from began; null until a plan has been '
  'resumed, and again once it is started over after a pause of under 28 days. '
  'Maintained by training_plans_stamp_paused_at and restart_training_plan.';
comment on column public.training_plans.last_pause_ended_at is
  'When that pause ended: the resume, or the day a plan ended after 28 days or more '
  'away was made active again. Set together with last_pause_started_at.';

-- From 20280422180000: the new plan carries a layoff, and copies the week a
-- pause_return ease changed as it was before.
create or replace function public.restart_training_plan(
  p_plan_id uuid,
  p_start_date date
)
returns uuid
language plpgsql
security definer
set search_path = public, private
as $$
declare
  caller uuid := auth.uid();
  src training_plans%rowtype;
  v_tz text;
  v_today date;
  v_offset int;
  v_end date;
  v_carry_hr boolean;
  v_layoff record;
  new_plan_id uuid;
  new_week_id uuid;
  week_record record;
  workout_record record;
begin
  if caller is null then
    raise exception 'restart_training_plan: not authenticated';
  end if;
  if p_start_date is null then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'restart_training_plan: a start date is required';
  end if;

  select * into src
  from training_plans
  where id = p_plan_id and user_id = caller
  for update;
  if not found then
    raise exception 'restart_training_plan: plan % not found', p_plan_id;
  end if;
  if src.is_template then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'restart_training_plan: a template cannot be restarted';
  end if;

  perform enforce_create_rate_limit('restart_training_plan', caller, 20, 3600);

  select us.prefs ->> 'time_zone' into v_tz
  from user_settings us
  where us.user_id = caller;
  v_today := private.athlete_local_date(v_tz, now());
  if v_tz is null then
    v_today := v_today - 1;
  end if;

  if p_start_date < v_today then
    raise exception using
      errcode = 'RR002',
      message = 'restart_training_plan: the new start date is before today';
  end if;

  if exists (
    select 1
    from plan_workouts pwo
    join plan_weeks pw on pw.id = pwo.week_id
    where pw.plan_id = src.id
      and pwo.kind = 'race'
      and pwo.scheduled_date >= v_today
  ) then
    raise exception using
      errcode = 'RR001',
      message = 'restart_training_plan: this plan has a race still ahead';
  end if;

  if src.status = 'paused' then
    src.last_pause_started_at := src.paused_at;
    src.last_pause_ended_at := case when src.paused_at is null then null else now() end;
  end if;
  select l.started_at, l.ended_at into v_layoff from private.plan_layoff(src) l;

  v_offset := p_start_date - src.start_date;
  v_end := src.end_date + v_offset;

  update training_plans
  set status = 'abandoned', updated_at = now()
  where user_id = caller
    and (
      (status = 'active'
        and daterange(start_date, end_date, '[]') && daterange(p_start_date, v_end, '[]'))
      or (id = src.id and status in ('active', 'paused'))
    );

  v_carry_hr := private.hr_prescription_enabled()
    and exists (
      select 1 from user_profiles up
      where up.id = caller and up.health_data_consent_at is not null
    );

  insert into training_plans (
    user_id, name, goal_event, goal_distance_m, goal_time_seconds,
    start_date, end_date, days_per_week, vdot, current_5k_seconds,
    status, notes, parent_template_id, is_template, is_public_template,
    source, rules, last_pause_started_at, last_pause_ended_at
  )
  values (
    caller, src.name, src.goal_event, src.goal_distance_m, src.goal_time_seconds,
    p_start_date, v_end, src.days_per_week, src.vdot, src.current_5k_seconds,
    'active', src.notes, src.parent_template_id, false, false,
    src.source, src.rules, v_layoff.started_at, v_layoff.ended_at
  )
  returning id into new_plan_id;

  insert into private.app_drafted_plans (plan_id)
  select new_plan_id
  where exists (select 1 from private.app_drafted_plans d where d.plan_id = src.id);

  for week_record in
    select * from plan_weeks where plan_id = src.id order by week_index
  loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (new_plan_id, week_record.week_index, week_record.phase,
            week_record.target_volume_m, week_record.notes, week_record.advice)
    returning id into new_week_id;

    for workout_record in
      select o.*
      from plan_workouts wo
      cross join lateral private.without_pause_ease(src.id, wo) o
      where wo.week_id = week_record.id
    loop
      insert into plan_workouts (
        week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
        target_pace_sec_per_km, target_pace_end_sec_per_km, target_pace_tolerance_sec,
        pace_zone, structure, notes,
        race_name, race_priority, race_taper_applied_at,
        target_rpe_min, target_rpe_max,
        target_hr_min_bpm, target_hr_max_bpm, advice
      )
      values (
        new_week_id,
        workout_record.scheduled_date + v_offset,
        workout_record.kind, workout_record.target_distance_m,
        workout_record.target_duration_seconds,
        workout_record.target_pace_sec_per_km,
        workout_record.target_pace_end_sec_per_km,
        workout_record.target_pace_tolerance_sec,
        workout_record.pace_zone,
        workout_record.structure, workout_record.notes,
        workout_record.race_name, workout_record.race_priority,
        workout_record.race_taper_applied_at,
        workout_record.target_rpe_min, workout_record.target_rpe_max,
        case when v_carry_hr then workout_record.target_hr_min_bpm end,
        case when v_carry_hr then workout_record.target_hr_max_bpm end,
        workout_record.advice
      );
    end loop;
  end loop;

  return new_plan_id;
end;
$$;
