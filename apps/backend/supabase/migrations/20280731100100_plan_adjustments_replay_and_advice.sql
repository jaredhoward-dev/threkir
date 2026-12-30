-- Two corrections to the plan adjustment functions of 20280731100000
-- (issue #1753, decisions § 3581). Each body is that migration's, with only
-- the change named here.
--
-- 1. apply_plan_adjustment answers a repeat before it asks about Pro. The
--    same plan and occurrence key returns the recorded id and writes nothing,
--    so the answer must not turn on anything that can change between the first
--    call and its retry: a runner whose Pro lapsed, or whose coach link began,
--    after the adjustment was applied still gets the id, which is what the
--    client needs to show the change and offer "Keep the original week". The
--    owner check stays first; a new occurrence key still meets the Pro gate.
--
-- 2. A revert puts 'back_to_back' advice back. plan_workouts.advice is
--    cleared at commit once it stops being true (20280422180000) and is never
--    added back, so an adjustment that moved or re-kinded either long day of
--    a pair lost the first day's advice for good, and the original week came
--    back without it. Each stored change's `restore` now also holds the
--    workout's own `advice` and, for a long run, `advised_day_before`: the id
--    of the plan's workout on the day before that carried the advice. A
--    revert sets the key again on those workouts where it is true once more
--    (a long run whose next day is a long run). An adjustment
--    recorded before this has neither key and reverts as it did.
--
-- Lock: two CREATE OR REPLACE FUNCTION statements, catalogue-only
-- (docs/backend/migration_locks.md). Signatures and grants are unchanged.

create or replace function public.apply_plan_adjustment(
  p_plan_id uuid,
  p_trigger text,
  p_week_index integer,
  p_occurrence_key text,
  p_changes jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid := auth.uid();
  v_owner uuid;
  v_start date;
  v_end date;
  v_status text;
  v_is_template boolean;
  v_coach uuid;
  v_existing uuid;
  v_tz text;
  v_today date;
  ch jsonb;
  side jsonb;
  r record;
  v_id uuid;
  v_before_date date;
  v_after_date date;
  v_before_kind text;
  v_after_kind text;
  v_before_m numeric;
  v_after_m numeric;
  v_week_start date;
  v_sum_before numeric := 0;
  v_sum_after numeric := 0;
  v_retargeted boolean;
  v_day_before uuid;
  v_stored jsonb := '[]'::jsonb;
  v_new uuid;
  seen uuid[] := '{}';
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'apply_plan_adjustment: not authenticated';
  end if;

  select tp.user_id, tp.start_date, tp.end_date, tp.status, tp.is_template, tp.assigned_by_coach_id
    into v_owner, v_start, v_end, v_status, v_is_template, v_coach
  from training_plans tp
  where tp.id = p_plan_id
  for update;
  if not found or v_owner is distinct from caller then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'apply_plan_adjustment: not the plan owner';
  end if;

  select pa.id into v_existing
  from plan_adjustments pa
  where pa.plan_id = p_plan_id and pa.occurrence_key = p_occurrence_key;
  if found then
    return v_existing;
  end if;

  if not public.is_pro() then
    raise exception using errcode = 'PADJ1', message = 'pro_required';
  end if;

  if v_coach is not null and v_coach <> caller
     and private.is_active_coach_of(v_coach, caller) then
    raise exception using errcode = 'PADJ2', message = 'coach_assigned_plan';
  end if;

  if v_status <> 'active' or v_is_template then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_adjustment: the plan is not active';
  end if;
  if p_trigger is null
     or p_trigger not in ('missed_session', 'missed_long_run', 'missed_days', 'pause_return') then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_adjustment: unknown trigger';
  end if;
  if p_occurrence_key is null or char_length(p_occurrence_key) not between 1 and 120 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_adjustment: the occurrence key must be 1 to 120 characters';
  end if;
  if p_week_index is null or not exists (
    select 1 from plan_weeks w where w.plan_id = p_plan_id and w.week_index = p_week_index
  ) then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_adjustment: the plan has no such week';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'array'
     or jsonb_array_length(p_changes) not between 1 and 20 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_adjustment: changes must be a list of 1 to 20';
  end if;

  select us.prefs ->> 'time_zone' into v_tz
  from user_settings us
  where us.user_id = caller;
  v_today := private.athlete_local_date(v_tz, now());
  if v_tz is null then
    v_today := v_today - 1;
  end if;

  set constraints plan_workouts_one_per_day deferred;

  for ch in select value from jsonb_array_elements(p_changes) loop
    if jsonb_typeof(ch) <> 'object'
       or jsonb_typeof(ch->'workout_id') is distinct from 'string'
       or jsonb_typeof(ch->'reason') is distinct from 'string'
       or char_length(ch->>'reason') not between 1 and 40
       or jsonb_typeof(ch->'before') is distinct from 'object'
       or jsonb_typeof(ch->'after') is distinct from 'object' then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'apply_plan_adjustment: every change needs a workout_id, a reason, a before and an after';
    end if;
    foreach side in array array[ch->'before', ch->'after'] loop
      if jsonb_typeof(side->'scheduled_date') is distinct from 'string'
         or jsonb_typeof(side->'kind') is distinct from 'string'
         or not (side ? 'target_distance_m')
         or jsonb_typeof(side->'target_distance_m') not in ('number', 'null') then
        raise exception using
          errcode = 'invalid_parameter_value',
          message = 'apply_plan_adjustment: before and after each need scheduled_date, kind and target_distance_m';
      end if;
    end loop;

    begin
      v_id := (ch->>'workout_id')::uuid;
      v_before_date := (ch->'before'->>'scheduled_date')::date;
      v_after_date := (ch->'after'->>'scheduled_date')::date;
      v_before_kind := ch->'before'->>'kind';
      v_after_kind := (ch->'after'->>'kind')::workout_kind::text;
      v_before_m := (ch->'before'->>'target_distance_m')::numeric;
      v_after_m := (ch->'after'->>'target_distance_m')::numeric;
    exception when invalid_text_representation or datetime_field_overflow or invalid_datetime_format then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'apply_plan_adjustment: a change holds a value that is not an id, a date, a kind or a distance';
    end;

    if v_id = any (seen) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s is changed twice', v_id);
    end if;
    seen := seen || v_id;

    select wo.*, w.week_index, w.phase
      into r
    from plan_workouts wo
    join plan_weeks w on w.id = wo.week_id
    where wo.id = v_id and w.plan_id = p_plan_id
    for update of wo;
    if not found then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s is not in the plan', v_id);
    end if;

    if r.scheduled_date <> v_before_date
       or r.kind::text <> v_before_kind
       or r.target_distance_m is distinct from v_before_m
       or r.completed_run_id is not null or r.manually_completed
       or r.skipped_at is not null then
      raise exception using errcode = 'PADJ3', message = 'stale';
    end if;

    if v_before_date < v_today or v_after_date < v_today then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s is in the past', v_id);
    end if;
    if r.phase in ('taper', 'race') then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s is in a taper or race week', v_id);
    end if;
    if v_before_kind = 'race' or v_after_kind = 'race' then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s is a race', v_id);
    end if;
    if v_before_date = v_end or v_after_date = v_end then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s is on the plan''s last day', v_id);
    end if;
    v_week_start := v_start + r.week_index * 7;
    if v_after_date < v_week_start or v_after_date > least(v_week_start + 6, v_end) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s leaves its plan week', v_id);
    end if;
    if v_after_m is not null and (v_after_m < 0 or v_after_m = 'NaN'::numeric) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s has a distance below zero', v_id);
    end if;

    v_sum_before := v_sum_before + coalesce(v_before_m, 0);
    v_sum_after := v_sum_after + coalesce(v_after_m, 0);

    v_day_before := null;
    if r.kind = 'long' then
      select p.id into v_day_before
      from plan_workouts p
      join plan_weeks pw on pw.id = p.week_id
      where pw.plan_id = p_plan_id
        and p.scheduled_date = r.scheduled_date - 1
        and p.advice = 'back_to_back'
        and p.id <> v_id
      limit 1;
    end if;

    v_retargeted := v_after_kind <> v_before_kind or v_after_m is distinct from v_before_m;

    update plan_workouts set
      scheduled_date = v_after_date,
      kind = v_after_kind::workout_kind,
      target_distance_m = v_after_m,
      target_duration_seconds = case when v_retargeted then null else target_duration_seconds end,
      structure = case when v_retargeted then null else structure end,
      pace_zone = case when v_after_kind <> v_before_kind then null else pace_zone end,
      target_pace_sec_per_km = case when v_after_kind <> v_before_kind then null else target_pace_sec_per_km end,
      target_pace_end_sec_per_km = case when v_after_kind <> v_before_kind then null else target_pace_end_sec_per_km end,
      target_pace_tolerance_sec = case when v_after_kind <> v_before_kind then null else target_pace_tolerance_sec end,
      target_hr_min_bpm = case when v_after_kind <> v_before_kind then null else target_hr_min_bpm end,
      target_hr_max_bpm = case when v_after_kind <> v_before_kind then null else target_hr_max_bpm end,
      target_rpe_min = case when v_after_kind <> v_before_kind then null else target_rpe_min end,
      target_rpe_max = case when v_after_kind <> v_before_kind then null else target_rpe_max end
    where id = v_id;

    v_stored := v_stored || jsonb_build_array(jsonb_build_object(
      'workout_id', v_id,
      'reason', ch->>'reason',
      'before', jsonb_build_object(
        'scheduled_date', v_before_date, 'kind', v_before_kind, 'target_distance_m', v_before_m),
      'after', jsonb_build_object(
        'scheduled_date', v_after_date, 'kind', v_after_kind, 'target_distance_m', v_after_m),
      'restore', jsonb_build_object(
        'target_duration_seconds', r.target_duration_seconds,
        'structure', r.structure,
        'pace_zone', r.pace_zone,
        'target_pace_sec_per_km', r.target_pace_sec_per_km,
        'target_pace_end_sec_per_km', r.target_pace_end_sec_per_km,
        'target_pace_tolerance_sec', r.target_pace_tolerance_sec,
        'target_hr_min_bpm', r.target_hr_min_bpm,
        'target_hr_max_bpm', r.target_hr_max_bpm,
        'target_rpe_min', r.target_rpe_min,
        'target_rpe_max', r.target_rpe_max,
        'advice', r.advice,
        'advised_day_before', v_day_before)
    ));
  end loop;

  if v_sum_after > v_sum_before then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_adjustment: the changes add distance';
  end if;

  set constraints plan_workouts_one_per_day immediate;

  insert into plan_adjustments (plan_id, user_id, trigger, week_index, occurrence_key, changes)
  values (p_plan_id, caller, p_trigger, p_week_index, p_occurrence_key, v_stored)
  returning id into v_new;
  return v_new;
end;
$$;

create or replace function public.revert_plan_adjustment(p_adjustment_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid := auth.uid();
  v_adj plan_adjustments%rowtype;
  v_with_dates boolean;
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'revert_plan_adjustment: not authenticated';
  end if;

  select * into v_adj
  from plan_adjustments pa
  where pa.id = p_adjustment_id
  for update;
  if not found or v_adj.user_id is distinct from caller then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'revert_plan_adjustment: not the adjustment''s owner';
  end if;
  if v_adj.reverted_at is not null then
    return;
  end if;

  perform 1 from training_plans tp where tp.id = v_adj.plan_id for update;

  foreach v_with_dates in array array[true, false] loop
    begin
      if v_with_dates then
        set constraints plan_workouts_one_per_day deferred;
      end if;
      update plan_workouts wo set
        scheduled_date = case when v_with_dates
          then (c.value->'before'->>'scheduled_date')::date else wo.scheduled_date end,
        kind = (c.value->'before'->>'kind')::workout_kind,
        target_distance_m = (c.value->'before'->>'target_distance_m')::numeric,
        target_duration_seconds = (c.value->'restore'->>'target_duration_seconds')::integer,
        structure = nullif(c.value->'restore'->'structure', 'null'::jsonb),
        pace_zone = c.value->'restore'->>'pace_zone',
        target_pace_sec_per_km = (c.value->'restore'->>'target_pace_sec_per_km')::integer,
        target_pace_end_sec_per_km = (c.value->'restore'->>'target_pace_end_sec_per_km')::integer,
        target_pace_tolerance_sec = (c.value->'restore'->>'target_pace_tolerance_sec')::integer,
        target_hr_min_bpm = (c.value->'restore'->>'target_hr_min_bpm')::integer,
        target_hr_max_bpm = (c.value->'restore'->>'target_hr_max_bpm')::integer,
        target_rpe_min = (c.value->'restore'->>'target_rpe_min')::integer,
        target_rpe_max = (c.value->'restore'->>'target_rpe_max')::integer
      from jsonb_array_elements(v_adj.changes) c, plan_weeks w
      where wo.id = (c.value->>'workout_id')::uuid
        and w.id = wo.week_id
        and w.plan_id = v_adj.plan_id
        and wo.scheduled_date = (c.value->'after'->>'scheduled_date')::date
        and wo.kind::text = c.value->'after'->>'kind'
        and wo.target_distance_m is not distinct from (c.value->'after'->>'target_distance_m')::numeric
        and wo.completed_run_id is null
        and not wo.manually_completed;
      if v_with_dates then
        set constraints plan_workouts_one_per_day immediate;
      end if;
      exit;
    exception when unique_violation then
      if not v_with_dates then
        raise;
      end if;
    end;
  end loop;

  update plan_workouts wo
     set advice = 'back_to_back'
    from plan_weeks w
   where w.id = wo.week_id
     and w.plan_id = v_adj.plan_id
     and wo.advice is null
     and wo.kind = 'long'
     and wo.id in (
       select (c.value->>'workout_id')::uuid
         from jsonb_array_elements(v_adj.changes) c
        where c.value->'restore'->>'advice' = 'back_to_back'
       union all
       select (c.value->'restore'->>'advised_day_before')::uuid
         from jsonb_array_elements(v_adj.changes) c
        where c.value->'restore'->>'advised_day_before' is not null)
     and exists (
       select 1
         from plan_workouts n
         join plan_weeks nw on nw.id = n.week_id
        where nw.plan_id = v_adj.plan_id
          and n.scheduled_date = wo.scheduled_date + 1
          and n.kind = 'long');

  update plan_adjustments set reverted_at = now() where id = p_adjustment_id;
end;
$$;
