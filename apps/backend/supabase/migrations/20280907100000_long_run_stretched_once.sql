-- A plan adjustment makes one long run longer at most once, and by no more
-- than 15% (issue #1753, decisions § 3769).
--
-- The clients hold that cap (MAKE_UP_MAX_INCREASE), and each missed long run
-- has its own occurrence key. In a week with two long runs, when the runner
-- moves one ahead of the other, two misses of different weeks can come before
-- the same next long run, and the second key stretched it again on top of the
-- first. apply_plan_adjustment now
-- refuses a long run that an adjustment of the plan already made longer,
-- reverted or not, and one that grows by more than 15%, rounded to the metre
-- as the clients round it. Both are 22023, which released apps drop quietly.
--
-- The body is otherwise that of 20280902100000. No signature changes, so the
-- grants stand.
--
-- Lock: a function only. No table is touched.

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
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  v_owner uuid;
  v_start date;
  v_end date;
  v_status text;
  v_is_template boolean;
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
  v_from uuid;
  v_carry jsonb;
  v_eased_m numeric;
  v_steps jsonb;
  v_sources uuid[] := '{}';
  v_ids uuid[] := '{}';
  v_left text[] := '{}';
  v_landed text[] := '{}';
  v_stored jsonb := '[]'::jsonb;
  v_new uuid;
  v_eased uuid[] := '{}';
  v_settled jsonb := '[]'::jsonb;
  seen uuid[] := '{}';
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'apply_plan_adjustment: not authenticated';
  end if;

  select tp.user_id, tp.start_date, tp.end_date, tp.status, tp.is_template
    into v_owner, v_start, v_end, v_status, v_is_template
  from public.training_plans tp
  where tp.id = p_plan_id
  for update;
  if not found or v_owner is distinct from caller then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'apply_plan_adjustment: not the plan owner';
  end if;

  select pa.id into v_existing
  from public.plan_adjustments pa
  where pa.plan_id = p_plan_id and pa.occurrence_key = p_occurrence_key;
  if found then
    return v_existing;
  end if;

  if not public.is_pro() then
    raise exception using errcode = 'PADJ1', message = 'pro_required';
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
    select 1 from public.plan_weeks w where w.plan_id = p_plan_id and w.week_index = p_week_index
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
  from public.user_settings us
  where us.user_id = caller;
  v_today := private.athlete_local_date(v_tz, now());
  if v_tz is null then
    v_today := v_today - 1;
  end if;

  if p_trigger = 'pause_return' then
    select private.already_eased(tp) into v_eased
    from public.training_plans tp where tp.id = p_plan_id;
  end if;

  set constraints public.plan_workouts_one_per_day deferred;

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
      v_after_kind := (ch->'after'->>'kind')::public.workout_kind::text;
      v_before_m := round((ch->'before'->>'target_distance_m')::numeric, 2);
      v_after_m := round((ch->'after'->>'target_distance_m')::numeric, 2);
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
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    where wo.id = v_id and w.plan_id = p_plan_id
    for update of wo;
    if not found then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s is not in the plan', v_id);
    end if;

    if v_id = any (v_eased) then
      v_settled := v_settled || jsonb_build_array(jsonb_build_object(
        'workout_id', v_id,
        'reason', ch->>'reason',
        'before', jsonb_build_object(
          'scheduled_date', r.scheduled_date, 'kind', r.kind, 'target_distance_m', r.target_distance_m),
        'after', jsonb_build_object(
          'scheduled_date', r.scheduled_date, 'kind', r.kind, 'target_distance_m', r.target_distance_m),
        'restore', '{}'::jsonb));
      continue;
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

    if (v_before_kind = 'rest' or coalesce(v_before_m, 0) = 0)
       and v_after_kind <> v_before_kind
       and v_after_kind not in ('rest', 'easy') then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s has no distance to give and cannot become a harder session', v_id);
    end if;
    v_from := null;
    v_carry := null;
    if ch ? 'structure_from' and jsonb_typeof(ch->'structure_from') <> 'null' then
      begin
        v_from := (ch->>'structure_from')::uuid;
      exception when invalid_text_representation then
        v_from := null;
      end;
      if v_from is null or jsonb_typeof(ch->'structure_from') <> 'string' then
        raise exception using
          errcode = 'invalid_parameter_value',
          message = format('apply_plan_adjustment: workout %s names a session that is not an id', v_id);
      end if;
      if v_from = any (v_sources) then
        raise exception using
          errcode = 'invalid_parameter_value',
          message = format('apply_plan_adjustment: session %s is taken twice', v_from);
      end if;
      v_sources := v_sources || v_from;
      if v_from = v_id or v_after_kind = v_before_kind
         or v_after_kind not in ('tempo', 'interval', 'marathon_pace') then
        raise exception using
          errcode = 'invalid_parameter_value',
          message = format('apply_plan_adjustment: workout %s takes a session without becoming a key session', v_id);
      end if;
      select jsonb_build_object(
          'distance_m', fit.distance_m,
          'target_duration_seconds', case when fit.distance_m = src.target_distance_m
            then src.target_duration_seconds end,
          'structure', fit.structure,
          'pace_zone', src.pace_zone,
          'target_pace_sec_per_km', src.target_pace_sec_per_km,
          'target_pace_end_sec_per_km', src.target_pace_end_sec_per_km,
          'target_pace_tolerance_sec', src.target_pace_tolerance_sec,
          'target_hr_min_bpm', case when private.caller_may_carry_hr_targets() then src.target_hr_min_bpm end,
          'target_hr_max_bpm', case when private.caller_may_carry_hr_targets() then src.target_hr_max_bpm end,
          'target_rpe_min', src.target_rpe_min,
          'target_rpe_max', src.target_rpe_max)
        into v_carry
      from public.plan_workouts src
      cross join lateral private.shorter_session(
        src.structure, src.target_distance_m, r.target_distance_m) fit
      where src.id = v_from
        and src.week_id = r.week_id
        and src.scheduled_date < v_after_date
        and src.scheduled_date < v_today + case when v_tz is null then 2 else 0 end
        and src.completed_run_id is null
        and not src.manually_completed
        and src.skipped_at is null
        and src.kind::text = v_after_kind
        and fit.distance_m is not null
      for share of src;
      if v_carry is null then
        raise exception using errcode = 'PADJ3', message = 'stale';
      end if;
      v_after_m := (v_carry->>'distance_m')::numeric;
    end if;
    v_steps := null;
    if p_trigger = 'pause_return'
       and v_from is null
       and v_after_kind = v_before_kind
       and v_before_kind in ('tempo', 'interval', 'marathon_pace')
       and v_after_m < v_before_m then
      select fit.distance_m, fit.structure into v_eased_m, v_steps
      from private.shorter_session(r.structure, r.target_distance_m, v_after_m) fit;
      if v_eased_m is null then
        v_after_kind := 'easy';
      else
        v_after_m := v_eased_m;
      end if;
    elsif v_from is null
       and v_after_kind = v_before_kind
       and v_before_kind in ('easy', 'long', 'recovery')
       and v_after_m is distinct from v_before_m then
      v_steps := private.resized_easy_run(
        r.structure, r.target_distance_m, v_after_m, r.target_pace_sec_per_km);
    end if;
    if v_after_date <> v_before_date then
      v_ids := v_ids || v_id;
      v_left := v_left || (r.week_id::text || ' ' || v_before_date::text);
      v_landed := v_landed || (r.week_id::text || ' ' || v_after_date::text);
    end if;

    v_sum_before := v_sum_before + coalesce(v_before_m, 0);
    v_sum_after := v_sum_after + coalesce(v_after_m, 0);

    v_day_before := null;
    if r.kind = 'long' then
      select p.id into v_day_before
      from public.plan_workouts p
      join public.plan_weeks pw on pw.id = p.week_id
      where pw.plan_id = p_plan_id
        and p.scheduled_date = r.scheduled_date - 1
        and p.advice = 'back_to_back'
        and p.id <> v_id
      limit 1;
    end if;

    v_retargeted := v_after_kind <> v_before_kind or v_after_m is distinct from v_before_m;

    update public.plan_workouts set
      scheduled_date = v_after_date,
      kind = v_after_kind::public.workout_kind,
      target_distance_m = v_after_m,
      target_duration_seconds = case when v_retargeted then null else target_duration_seconds end,
      structure = case when v_retargeted then v_steps else structure end,
      pace_zone = case when v_after_kind <> v_before_kind then null else pace_zone end,
      target_pace_sec_per_km = case when v_after_kind <> v_before_kind then null else target_pace_sec_per_km end,
      target_pace_end_sec_per_km = case when v_after_kind <> v_before_kind then null else target_pace_end_sec_per_km end,
      target_pace_tolerance_sec = case when v_after_kind <> v_before_kind then null else target_pace_tolerance_sec end,
      target_hr_min_bpm = case when v_after_kind <> v_before_kind then null else target_hr_min_bpm end,
      target_hr_max_bpm = case when v_after_kind <> v_before_kind then null else target_hr_max_bpm end,
      target_rpe_min = case when v_after_kind <> v_before_kind then null else target_rpe_min end,
      target_rpe_max = case when v_after_kind <> v_before_kind then null else target_rpe_max end
    where id = v_id;

    if v_carry is not null then
      update public.plan_workouts set
        target_duration_seconds = (v_carry->>'target_duration_seconds')::integer,
        structure = nullif(v_carry->'structure', 'null'::jsonb),
        pace_zone = v_carry->>'pace_zone',
        target_pace_sec_per_km = (v_carry->>'target_pace_sec_per_km')::integer,
        target_pace_end_sec_per_km = (v_carry->>'target_pace_end_sec_per_km')::integer,
        target_pace_tolerance_sec = (v_carry->>'target_pace_tolerance_sec')::integer,
        target_hr_min_bpm = (v_carry->>'target_hr_min_bpm')::integer,
        target_hr_max_bpm = (v_carry->>'target_hr_max_bpm')::integer,
        target_rpe_min = (v_carry->>'target_rpe_min')::integer,
        target_rpe_max = (v_carry->>'target_rpe_max')::integer
      where id = v_id;
    end if;

    v_stored := v_stored || jsonb_build_array(jsonb_build_object(
      'workout_id', v_id,
      'reason', ch->>'reason',
      'before', jsonb_build_object(
        'scheduled_date', v_before_date, 'kind', v_before_kind, 'target_distance_m', v_before_m),
      'after', jsonb_build_object(
        'scheduled_date', v_after_date, 'kind', v_after_kind, 'target_distance_m', v_after_m),
      'restore', jsonb_build_object(
        'target_duration_seconds', r.target_duration_seconds,
        'structure', private.savable_workout_structure(r.structure),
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
    ) || case when v_from is null then '{}'::jsonb
         else jsonb_build_object('structure_from', v_from) end
      || case when v_steps is null then '{}'::jsonb
         else jsonb_build_object('steps', v_steps) end);
  end loop;

  if v_sum_after > v_sum_before then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_adjustment: the changes add distance';
  end if;

  for ch in
    select c.value from jsonb_array_elements(v_stored) c
    where c.value->'after'->>'kind' = 'long'
      and (c.value->'after'->>'target_distance_m')::numeric
        > coalesce((c.value->'before'->>'target_distance_m')::numeric, 0)
  loop
    if (ch->'after'->>'target_distance_m')::numeric
        > round(coalesce((ch->'before'->>'target_distance_m')::numeric, 0) * 1.15) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: long run %s grows by more than 15%%', ch->>'workout_id');
    end if;
    if exists (
      select 1
      from public.plan_adjustments pa
      cross join lateral jsonb_array_elements(pa.changes) c
      where pa.plan_id = p_plan_id
        and c.value->>'workout_id' = ch->>'workout_id'
        and c.value->'after'->>'kind' = 'long'
        and (c.value->'after'->>'target_distance_m')::numeric
          > coalesce((c.value->'before'->>'target_distance_m')::numeric, 0)
    ) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: long run %s was already made longer once', ch->>'workout_id');
    end if;
  end loop;

  for i in 1 .. coalesce(array_length(v_ids, 1), 0) loop
    if not (v_landed[i] = any (v_left)) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = format('apply_plan_adjustment: workout %s moves onto a day no other change frees', v_ids[i]);
    end if;
  end loop;

  set constraints public.plan_workouts_one_per_day immediate;

  if jsonb_array_length(v_stored) = 0 then
    insert into public.plan_adjustments
      (plan_id, user_id, trigger, week_index, occurrence_key, changes, created_at, reverted_at, restored_count)
    select tp.id, caller, p_trigger, p_week_index, p_occurrence_key, v_settled, tp.created_at, tp.created_at, 0
    from public.training_plans tp
    where tp.id = p_plan_id
    returning id into v_new;
    return v_new;
  end if;

  insert into public.plan_adjustments (plan_id, user_id, trigger, week_index, occurrence_key, changes)
  values (p_plan_id, caller, p_trigger, p_week_index, p_occurrence_key, v_stored)
  returning id into v_new;
  perform private.notify_coach_of_plan_adjustment(p_plan_id);
  return v_new;
end;
$$;
