-- One long run is made longer once, whoever does it (issue #1753, decisions
-- § 3769). The column and why: 20280907110000.
--
--   apply_workout_adjustments   the free make-up and re-plan, also through
--                               answer_missed_workouts: writes the column when
--                               it makes a long run longer, refuses to do so
--                               twice (55000), keeps it otherwise.
--   apply_plan_adjustment       the same, 22023 as before. It reads the column
--                               instead of the plan's earlier adjustments.
--   revert_plan_adjustment      clears it with the stretch it puts back, keeps
--                               it through an ease it puts back.
--   put_back_pause_eases        keeps it.
--   duplicate_plan_week, repeat_plan_weeks, change_plan_race_date,
--   restart_training_plan       the owner's own copy has the longer distance,
--                               so it carries the column too.
--   plan_workout_image, put_plan_workout
--                               a change made through the connector clears it
--                               with the distance; undoing that brings it back.
--                               The key is absent when null, so the changes and
--                               undo records already stored still match.
--
-- Every other copy (a template, a club or library plan, a coach's assignment)
-- lists its columns and leaves this one null on purpose: the plan starts fresh
-- for whoever gets it.
--
-- The bodies are otherwise those of 20270830000007, 20280907100000,
-- 20280816100000, 20280422180000, 20280807100000 and 20280309100000. No
-- signature changes, so the grants stand.
--
-- Lock: functions, then row locks on the few workouts the backfill writes.

create or replace function public.apply_workout_adjustments(p_plan_id uuid, p_changes jsonb)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  caller uuid := auth.uid();
  ch jsonb;
  v_id uuid;
  v_week uuid;
  v_raises boolean;
  v_lengthened boolean;
  touched_weeks uuid[] := '{}';
  allowed text[] := array[
    'id', 'kind', 'target_distance_m', 'target_duration_seconds',
    'target_pace_sec_per_km', 'target_pace_tolerance_sec', 'pace_zone',
    'structure', 'notes', 'race_name', 'race_priority', 'race_taper_applied_at'
  ];
begin
  if caller is null then
    raise exception 'apply_workout_adjustments: not authenticated';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_workout_adjustments: changes must be a list';
  end if;

  perform 1
  from training_plans
  where id = p_plan_id and user_id = caller
  for update;
  if not found then
    raise exception 'apply_workout_adjustments: plan % not found', p_plan_id;
  end if;

  for ch in select value from jsonb_array_elements(p_changes) loop
    if jsonb_typeof(ch) <> 'object' or ch->>'id' is null then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'apply_workout_adjustments: every change needs an id';
    end if;
    if exists (select 1 from jsonb_object_keys(ch) k where k <> all (allowed)) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'apply_workout_adjustments: a change names a column it cannot write';
    end if;
    v_id := (ch->>'id')::uuid;

    select wo.week_id,
           wo.lengthened_from_m is not null,
           wo.kind = 'long' and coalesce(ch->>'kind', 'long') = 'long'
             and coalesce(round((ch->>'target_distance_m')::numeric, 2) > wo.target_distance_m, false)
      into v_week, v_lengthened, v_raises
    from plan_workouts wo
    join plan_weeks w on w.id = wo.week_id
    where wo.id = v_id and w.plan_id = p_plan_id;
    if not found then
      raise exception 'apply_workout_adjustments: workout % is not in plan %', v_id, p_plan_id;
    end if;

    if v_raises and v_lengthened then
      raise exception using
        errcode = 'object_not_in_prerequisite_state',
        message = format('apply_workout_adjustments: long run %s was already made longer once', v_id);
    end if;

    perform set_config('threkir.plan_adjusting', 'on', true);
    update plan_workouts set
      lengthened_from_m = case when v_raises then target_distance_m else lengthened_from_m end,
      kind = case when ch ? 'kind' then (ch->>'kind')::workout_kind else kind end,
      target_distance_m = case when ch ? 'target_distance_m'
        then (ch->>'target_distance_m')::numeric else target_distance_m end,
      target_duration_seconds = case when ch ? 'target_duration_seconds'
        then (ch->>'target_duration_seconds')::numeric::int else target_duration_seconds end,
      target_pace_sec_per_km = case when ch ? 'target_pace_sec_per_km'
        then (ch->>'target_pace_sec_per_km')::numeric::int else target_pace_sec_per_km end,
      target_pace_tolerance_sec = case when ch ? 'target_pace_tolerance_sec'
        then (ch->>'target_pace_tolerance_sec')::numeric::int else target_pace_tolerance_sec end,
      pace_zone = case when ch ? 'pace_zone' then ch->>'pace_zone' else pace_zone end,
      structure = case when ch ? 'structure'
        then nullif(ch->'structure', 'null'::jsonb) else structure end,
      notes = case when ch ? 'notes' then ch->>'notes' else notes end,
      race_name = case when ch ? 'race_name' then ch->>'race_name' else race_name end,
      race_priority = case when ch ? 'race_priority' then ch->>'race_priority' else race_priority end,
      race_taper_applied_at = case when ch ? 'race_taper_applied_at'
        then (ch->>'race_taper_applied_at')::timestamptz else race_taper_applied_at end
    where id = v_id;
    perform set_config('threkir.plan_adjusting', '', true);

    touched_weeks := array_append(touched_weeks, v_week);
  end loop;

  update plan_weeks w
  set target_volume_m = coalesce((
    select sum(wo.target_distance_m) from plan_workouts wo where wo.week_id = w.id
  ), 0)
  where w.id = any (touched_weeks);
end;
$$;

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
  v_raises boolean;
  v_twice text[] := '{}';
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
    v_raises := v_after_kind = 'long' and coalesce(v_after_m, 0) > coalesce(v_before_m, 0);
    if v_raises and r.lengthened_from_m is not null then
      v_twice := v_twice || v_id::text;
    end if;

    perform set_config('threkir.plan_adjusting', 'on', true);
    update public.plan_workouts set
      lengthened_from_m = case when v_raises then v_before_m else lengthened_from_m end,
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
    perform set_config('threkir.plan_adjusting', '', true);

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
    if ch->>'workout_id' = any (v_twice) then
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

create or replace function public.revert_plan_adjustment(p_adjustment_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  v_adj public.plan_adjustments%rowtype;
  v_with_dates boolean;
  v_tz text;
  v_today date;
  v_count integer := 0;
  v_hr_allowed boolean;
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'revert_plan_adjustment: not authenticated';
  end if;

  perform 1
  from public.training_plans tp
  where tp.id = (select pa.plan_id from public.plan_adjustments pa
                 where pa.id = p_adjustment_id and pa.user_id = caller)
  for update;

  select * into v_adj
  from public.plan_adjustments pa
  where pa.id = p_adjustment_id
  for update;
  if not found or v_adj.user_id is distinct from caller then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'revert_plan_adjustment: not the adjustment''s owner';
  end if;
  if v_adj.reverted_at is not null then
    return 0;
  end if;

  select us.prefs ->> 'time_zone' into v_tz
  from public.user_settings us
  where us.user_id = caller;
  v_today := private.athlete_local_date(v_tz, now());
  if v_tz is null then
    v_today := v_today - 1;
  end if;

  v_hr_allowed := private.caller_may_carry_hr_targets();

  perform set_config('threkir.plan_adjusting', 'on', true);
  foreach v_with_dates in array array[true, false] loop
    begin
      if v_with_dates then
        set constraints public.plan_workouts_one_per_day deferred;
      end if;
      update public.plan_workouts wo set
        scheduled_date = case when v_with_dates then c.before_date else wo.scheduled_date end,
        kind = c.before_kind::public.workout_kind,
        target_distance_m = c.before_m,
        lengthened_from_m = case when c.after_kind = 'long' and c.after_m > coalesce(c.before_m, 0)
          then null else wo.lengthened_from_m end,
        target_duration_seconds = case when c.retargeted
          then (c.restore->>'target_duration_seconds')::integer else wo.target_duration_seconds end,
        structure = case when c.retargeted
          then private.savable_workout_structure(nullif(c.restore->'structure', 'null'::jsonb))
          else wo.structure end,
        pace_zone = case when c.rekinded
          then c.restore->>'pace_zone' else wo.pace_zone end,
        target_pace_sec_per_km = case when c.rekinded
          then (c.restore->>'target_pace_sec_per_km')::integer else wo.target_pace_sec_per_km end,
        target_pace_end_sec_per_km = case when c.rekinded
          then (c.restore->>'target_pace_end_sec_per_km')::integer else wo.target_pace_end_sec_per_km end,
        target_pace_tolerance_sec = case when c.rekinded
          then (c.restore->>'target_pace_tolerance_sec')::integer else wo.target_pace_tolerance_sec end,
        target_hr_min_bpm = case when c.rekinded
          then case when v_hr_allowed then (c.restore->>'target_hr_min_bpm')::integer end else wo.target_hr_min_bpm end,
        target_hr_max_bpm = case when c.rekinded
          then case when v_hr_allowed then (c.restore->>'target_hr_max_bpm')::integer end else wo.target_hr_max_bpm end,
        target_rpe_min = case when c.rekinded
          then (c.restore->>'target_rpe_min')::integer else wo.target_rpe_min end,
        target_rpe_max = case when c.rekinded
          then (c.restore->>'target_rpe_max')::integer else wo.target_rpe_max end
      from (
        select
          (e.value->>'workout_id')::uuid as workout_id,
          (e.value->'before'->>'scheduled_date')::date as before_date,
          e.value->'before'->>'kind' as before_kind,
          round((e.value->'before'->>'target_distance_m')::numeric, 2) as before_m,
          (e.value->'after'->>'scheduled_date')::date as after_date,
          e.value->'after'->>'kind' as after_kind,
          round((e.value->'after'->>'target_distance_m')::numeric, 2) as after_m,
          e.value->'restore' as restore,
          e.value ? 'structure_from' as carried,
          nullif(e.value->'steps', 'null'::jsonb) as steps,
          (e.value->'before'->>'kind') <> (e.value->'after'->>'kind') as rekinded,
          (e.value->'before'->>'kind') <> (e.value->'after'->>'kind')
            or round((e.value->'before'->>'target_distance_m')::numeric, 2)
               is distinct from round((e.value->'after'->>'target_distance_m')::numeric, 2) as retargeted
        from jsonb_array_elements(v_adj.changes) e
      ) c, public.plan_weeks w
      where wo.id = c.workout_id
        and w.id = wo.week_id
        and w.plan_id = v_adj.plan_id
        and wo.scheduled_date = c.after_date
        and wo.kind::text = c.after_kind
        and wo.target_distance_m is not distinct from c.after_m
        and (c.carried or not c.retargeted
             or (wo.target_duration_seconds is null
                 and wo.structure is not distinct from c.steps))
        and (c.carried or not c.rekinded
             or num_nonnulls(
                  wo.pace_zone, wo.target_pace_sec_per_km, wo.target_pace_end_sec_per_km,
                  wo.target_pace_tolerance_sec, wo.target_hr_min_bpm, wo.target_hr_max_bpm,
                  wo.target_rpe_min, wo.target_rpe_max) = 0)
        and wo.completed_run_id is null
        and not wo.manually_completed
        and wo.skipped_at is null
        and wo.scheduled_date >= v_today
        and c.before_date >= v_today;
      get diagnostics v_count = row_count;
      if v_with_dates then
        set constraints public.plan_workouts_one_per_day immediate;
      end if;
      exit;
    exception when unique_violation then
      if not v_with_dates then
        raise;
      end if;
    end;
  end loop;
  perform set_config('threkir.plan_adjusting', '', true);

  if v_count > 0 then
    update public.plan_workouts wo
       set advice = 'back_to_back'
      from public.plan_weeks w
     where w.id = wo.week_id
       and w.plan_id = v_adj.plan_id
       and wo.advice is null
       and wo.kind = 'long'
       and wo.scheduled_date >= v_today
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
           from public.plan_workouts n
           join public.plan_weeks nw on nw.id = n.week_id
          where nw.plan_id = v_adj.plan_id
            and n.scheduled_date = wo.scheduled_date + 1
            and n.kind = 'long');
  end if;

  update public.plan_adjustments
     set reverted_at = now(), restored_count = v_count
   where id = p_adjustment_id;
  perform private.settle_plan_adjustment_notice(p_adjustment_id);
  return v_count;
end;
$$;

create or replace function private.put_back_pause_eases(p_plan_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_restored uuid[];
  v_adj record;
begin
  perform set_config('threkir.plan_adjusting', 'on', true);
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
    set kind = t.kind,
        target_distance_m = t.target_distance_m,
        target_duration_seconds = t.target_duration_seconds,
        structure = t.structure,
        pace_zone = t.pace_zone,
        target_pace_sec_per_km = t.target_pace_sec_per_km,
        target_pace_end_sec_per_km = t.target_pace_end_sec_per_km,
        target_pace_tolerance_sec = t.target_pace_tolerance_sec,
        target_hr_min_bpm = t.target_hr_min_bpm,
        target_hr_max_bpm = t.target_hr_max_bpm,
        target_rpe_min = t.target_rpe_min,
        target_rpe_max = t.target_rpe_max
    from target t
    where wo.id = t.id
    returning wo.id
  )
  select coalesce(array_agg(p.id), '{}') into v_restored from put_back p;
  perform set_config('threkir.plan_adjusting', '', true);

  insert into private.pause_eased_workouts (workout_id, eased_at)
  select wo.id, max(pa.created_at)
  from public.plan_adjustments pa
  cross join lateral jsonb_array_elements(pa.changes) e
  join public.plan_workouts wo on wo.id = (e.value ->> 'workout_id')::uuid
  where pa.plan_id = p_plan_id
    and pa.trigger = 'pause_return'
    and pa.reverted_at is null
    and wo.id <> all (v_restored)
  group by wo.id
  on conflict (workout_id) do update set eased_at = excluded.eased_at;

  update public.plan_adjustments pa
  set occurrence_key = 'pause_return:started_over:' || pa.id::text
  where pa.plan_id = p_plan_id
    and pa.trigger = 'pause_return'
    and pa.changes #> '{0,before}' = pa.changes #> '{0,after}'
    and pa.occurrence_key not like 'pause\_return:started\_over:%';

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

CREATE OR REPLACE FUNCTION public.duplicate_plan_week(p_plan_id uuid, p_week_index integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  caller        uuid := auth.uid();
  v_plan        training_plans%rowtype;
  v_src         plan_weeks%rowtype;
  v_new_week_id uuid;
  workout_record record;
begin
  if caller is null then
    raise exception 'duplicate_plan_week: not authenticated';
  end if;

  select * into v_plan from training_plans where id = p_plan_id;
  if not found then
    raise exception 'duplicate_plan_week: plan % not found', p_plan_id;
  end if;

  -- Owner-only. Club members can read a template's weeks but only the
  -- owner restructures it.
  if v_plan.user_id <> caller then
    raise exception 'duplicate_plan_week: not authorised to edit plan %', p_plan_id;
  end if;

  select * into v_src from plan_weeks
    where plan_id = p_plan_id and week_index = p_week_index;
  if not found then
    raise exception 'duplicate_plan_week: week % not found in plan %',
      p_week_index, p_plan_id;
  end if;

  -- Push the workouts of every later week back by 7 days. Done BEFORE
  -- the re-index (while the tail is still the only thing past
  -- p_week_index) and BEFORE the copy exists, so the new week's
  -- workouts aren't caught by this shift.
  update plan_workouts
    set scheduled_date = scheduled_date + 7
    where week_id in (
      select id from plan_weeks
      where plan_id = p_plan_id and week_index > p_week_index
    );

  -- Make room at p_week_index + 1 by bumping every later week up one. The
  -- unique constraint is checked per row, so a single statement transiently
  -- collides; it is DEFERRABLE INITIALLY IMMEDIATE as of this migration and is
  -- deferred for the span of the renumber, then set back to immediate so a
  -- duplicate raises HERE rather than at COMMIT. This replaces a hop through
  -- negative index space, which worked but made `week_index >= 0` unstatable.
  set constraints plan_weeks_plan_id_week_index_key deferred;
  update plan_weeks set week_index = week_index + 1
    where plan_id = p_plan_id and week_index > p_week_index;
  set constraints plan_weeks_plan_id_week_index_key immediate;

  insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (
      p_plan_id, p_week_index + 1, v_src.phase,
      -- The race workouts stay behind, so their distance leaves the copy's
      -- volume with them.
      case when v_src.target_volume_m is null then null
           else greatest(0, v_src.target_volume_m - coalesce((
             select sum(wo.target_distance_m) from plan_workouts wo
             where wo.week_id = v_src.id and wo.kind = 'race'
           ), 0))
      end,
      v_src.notes,
      v_src.advice
    )
    returning id into v_new_week_id;

  for workout_record in
    select * from plan_workouts where week_id = v_src.id and kind <> 'race'
  loop
    insert into plan_workouts (
      week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
      target_pace_sec_per_km, target_pace_end_sec_per_km, target_pace_tolerance_sec,
      pace_zone, structure, notes, race_taper_applied_at,
      target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm, advice,
      lengthened_from_m
    )
    values (
      v_new_week_id,
      workout_record.scheduled_date + 7,
      workout_record.kind,
      workout_record.target_distance_m,
      workout_record.target_duration_seconds,
      workout_record.target_pace_sec_per_km,
      workout_record.target_pace_end_sec_per_km,
      workout_record.target_pace_tolerance_sec,
      workout_record.pace_zone,
      workout_record.structure,
      workout_record.notes,
      workout_record.race_taper_applied_at,
      workout_record.target_rpe_min, workout_record.target_rpe_max,
      workout_record.target_hr_min_bpm, workout_record.target_hr_max_bpm,
      workout_record.advice,
      workout_record.lengthened_from_m
    );
  end loop;

  update training_plans
    set end_date = end_date + 7, updated_at = now()
    where id = p_plan_id;

  return v_new_week_id;
end;
$function$;

create or replace function private.repeat_plan_weeks(
  p_fn text,
  p_plan_id uuid,
  p_today date,
  p_repeat_week_ids uuid[],
  p_drop_week_ids uuid[]
)
returns uuid
language plpgsql
security invoker
set search_path = public
as $$
declare
  plan_row training_plans%rowtype;
  v_repeat uuid[] := coalesce(p_repeat_week_ids, '{}');
  v_drops uuid[] := coalesce(p_drop_week_ids, '{}');
  v_k integer := coalesce(array_length(coalesce(p_repeat_week_ids, '{}'), 1), 0);
  v_drop_count integer := coalesce(array_length(coalesce(p_drop_week_ids, '{}'), 1), 0);
  v_current integer;
  v_last_index integer;
  v_last_phase text;
  v_carry_hr boolean;
  v_src plan_weeks%rowtype;
  v_new_week_id uuid;
  v_slot integer := 0;
begin
  select * into plan_row
  from training_plans
  where id = p_plan_id and user_id = auth.uid()
  for update;
  if not found then
    raise exception using
      errcode = 'no_data_found',
      message = format('%s: plan %s not found', p_fn, p_plan_id);
  end if;
  if plan_row.is_template or plan_row.status <> 'active' or plan_row.trimmed_at is not null
     or p_today < plan_row.start_date or p_today > plan_row.end_date then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = p_fn || ': only an active plan that is under way';
  end if;

  v_current := floor((p_today - plan_row.start_date) / 7.0)::integer;

  select w.week_index, w.phase::text into v_last_index, v_last_phase
  from plan_weeks w
  where w.plan_id = p_plan_id
  order by w.week_index desc
  limit 1;
  if v_last_index is null or v_last_index <= v_current then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = p_fn || ': the plan has no week after this one';
  end if;

  if (select count(distinct w.id) from plan_weeks w
      where w.plan_id = p_plan_id and w.id = any (v_repeat)
        and w.week_index <= v_current and w.phase not in ('taper', 'race')) <> v_k then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = p_fn || ': only pre-taper weeks up to this one can run again';
  end if;

  if v_last_phase = 'race' and v_drop_count <> v_k then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = p_fn || ': a race plan drops as many weeks as it repeats';
  end if;
  if v_last_phase <> 'race' and v_drop_count > 0 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = p_fn || ': a plan without a race drops no weeks';
  end if;
  if v_drop_count > 0 then
    if (select count(distinct w.id) from plan_weeks w
        where w.plan_id = p_plan_id and w.id = any (v_drops)
          and w.week_index > v_current and w.phase not in ('taper', 'race')) <> v_drop_count then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = p_fn || ': only pre-taper weeks that have not started can be dropped';
    end if;
    if exists (
      select 1 from plan_workouts wo
      where wo.week_id = any (v_drops)
        and (wo.kind = 'race' or wo.completed_run_id is not null or wo.manually_completed)
    ) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = p_fn || ': a dropped week holds a race or a completed workout';
    end if;
  end if;

  if exists (
    select 1 from plan_workouts wo
    join plan_weeks w on w.id = wo.week_id
    where w.plan_id = p_plan_id and w.week_index > v_current and not (w.id = any (v_drops))
      and v_k <> (select count(*)::integer from plan_weeks d
                  where d.id = any (v_drops) and d.week_index < w.week_index)
      and (wo.kind = 'race' or wo.completed_run_id is not null or wo.manually_completed)
  ) then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = p_fn || ': a week that would move holds a race or a completed workout';
  end if;

  set constraints plan_workouts_one_per_day deferred;
  set constraints plan_weeks_plan_id_week_index_key deferred;

  update plan_workouts wo
  set scheduled_date = wo.scheduled_date + 7 * (v_k - (
    select count(*)::integer from plan_weeks d
    where d.id = any (v_drops) and d.week_index < w.week_index
  ))
  from plan_weeks w
  where wo.week_id = w.id and w.plan_id = p_plan_id
    and w.week_index > v_current and not (w.id = any (v_drops))
    and v_k <> (select count(*)::integer from plan_weeks d
                where d.id = any (v_drops) and d.week_index < w.week_index);

  update plan_weeks w
  set week_index = w.week_index + v_k - (
    select count(*)::integer from plan_weeks d
    where d.id = any (v_drops) and d.week_index < w.week_index
  )
  where w.plan_id = p_plan_id and w.week_index > v_current and not (w.id = any (v_drops))
    and v_k <> (select count(*)::integer from plan_weeks d
                where d.id = any (v_drops) and d.week_index < w.week_index);

  delete from plan_weeks where id = any (v_drops);

  v_carry_hr := private.caller_may_carry_hr_targets();

  for v_src in
    select * from plan_weeks w
    where w.plan_id = p_plan_id and w.id = any (v_repeat)
    order by w.week_index
  loop
    v_slot := v_slot + 1;
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (
      p_plan_id, v_current + v_slot, v_src.phase,
      coalesce((select sum(wo.target_distance_m) from plan_workouts wo
                where wo.week_id = v_src.id and wo.kind <> 'race'), 0),
      v_src.notes,
      v_src.advice
    )
    returning id into v_new_week_id;

    insert into plan_workouts (
      week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
      target_pace_sec_per_km, target_pace_end_sec_per_km, target_pace_tolerance_sec,
      pace_zone, structure, notes,
      target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm, advice,
      lengthened_from_m
    )
    select v_new_week_id,
           wo.scheduled_date + 7 * (v_current + v_slot - v_src.week_index),
           wo.kind, wo.target_distance_m, wo.target_duration_seconds,
           wo.target_pace_sec_per_km, wo.target_pace_end_sec_per_km, wo.target_pace_tolerance_sec,
           wo.pace_zone, wo.structure, wo.notes,
           wo.target_rpe_min, wo.target_rpe_max,
           case when v_carry_hr then wo.target_hr_min_bpm end,
           case when v_carry_hr then wo.target_hr_max_bpm end,
           wo.advice,
           wo.lengthened_from_m
    from plan_workouts wo
    where wo.week_id = v_src.id and wo.kind <> 'race';
  end loop;

  set constraints plan_workouts_one_per_day immediate;
  set constraints plan_weeks_plan_id_week_index_key immediate;

  update training_plans
  set end_date = end_date + 7 * (v_k - v_drop_count), updated_at = now()
  where id = p_plan_id;

  return v_new_week_id;
end;
$$;

create or replace function public.change_plan_race_date(
  p_plan_id uuid,
  p_race_date date,
  p_today date,
  p_drop_week_ids uuid[] default '{}',
  p_insert_at integer default null,
  p_insert_count integer default 0,
  p_repeat_week_id uuid default null,
  p_race_workout_id uuid default null
)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  caller uuid := auth.uid();
  plan_row training_plans%rowtype;
  v_drops uuid[] := coalesce(p_drop_week_ids, '{}');
  v_drop_count integer := coalesce(array_length(coalesce(p_drop_week_ids, '{}'), 1), 0);
  v_insert integer := coalesce(p_insert_count, 0);
  v_current_week integer;
  v_first_drop integer;
  v_last_index integer;
  v_last_week_id uuid;
  v_race_old date;
  v_occupant uuid;
  v_new_week_id uuid;
  v_src plan_weeks%rowtype;
  v_carry_hr boolean;
  i integer;
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'change_plan_race_date: not authenticated';
  end if;
  if p_race_date is null or p_today is null or abs(p_today - current_date) > 1 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: today must be within a day of the server date';
  end if;
  if p_race_date <= p_today then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: the race date must be after today';
  end if;
  if v_insert < 0 or v_insert > 52 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: insert 0 to 52 weeks';
  end if;
  if v_insert > 0 and v_drop_count > 0 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: weeks are either dropped or inserted, not both';
  end if;

  select * into plan_row
  from training_plans
  where id = p_plan_id and user_id = caller
  for update;
  if not found then
    raise exception using
      errcode = 'no_data_found',
      message = format('change_plan_race_date: plan %s not found', p_plan_id);
  end if;
  if plan_row.is_template or plan_row.status not in ('active', 'paused')
     or plan_row.trimmed_at is not null then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: only an active or paused plan that still ends on its race';
  end if;

  v_current_week := floor((p_today - plan_row.start_date) / 7.0)::integer;

  select w.id, w.week_index into v_last_week_id, v_last_index
  from plan_weeks w
  where w.plan_id = p_plan_id
  order by w.week_index desc
  limit 1;
  if v_last_week_id is null then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: the plan has no weeks';
  end if;

  if p_race_workout_id is not null and not exists (
    select 1 from plan_workouts wo
    where wo.id = p_race_workout_id and wo.week_id = v_last_week_id and wo.kind = 'race'
      and wo.completed_run_id is null and not wo.manually_completed
  ) then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: the race to move is not an open race in the last week';
  end if;

  -- Validate the dropped weeks.
  if v_drop_count > 0 then
    if (select count(*) from plan_weeks w
        where w.plan_id = p_plan_id and w.id = any (v_drops)
          and w.week_index > v_current_week
          and w.phase not in ('taper', 'race')) <> v_drop_count then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'change_plan_race_date: only pre-taper weeks that have not started can be dropped';
    end if;
    if exists (
      select 1 from plan_workouts wo
      where wo.week_id = any (v_drops)
        and (wo.kind = 'race' or wo.completed_run_id is not null or wo.manually_completed)
    ) then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'change_plan_race_date: a dropped week holds a race or a completed workout';
    end if;
    select min(w.week_index) into v_first_drop
    from plan_weeks w where w.id = any (v_drops);
  end if;

  if v_insert > 0 then
    if p_insert_at is null or p_insert_at <= v_current_week or p_insert_at > v_last_index then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'change_plan_race_date: weeks are inserted before a week that has not started';
    end if;
    select * into v_src from plan_weeks
    where id = p_repeat_week_id and plan_id = p_plan_id and phase not in ('taper', 'race')
      and week_index < p_insert_at;
    if not found then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'change_plan_race_date: the week to repeat must be a pre-taper week of this plan';
    end if;
  end if;

  -- Nothing that moves may be history or another race.
  if exists (
    select 1 from plan_workouts wo
    join plan_weeks w on w.id = wo.week_id
    where w.plan_id = p_plan_id
      and not (w.id = any (v_drops))
      and ((v_drop_count > 0 and w.week_index > v_first_drop)
           or (v_insert > 0 and w.week_index >= p_insert_at))
      and ((wo.kind = 'race' and wo.id is distinct from p_race_workout_id)
           or wo.completed_run_id is not null or wo.manually_completed)
  ) then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: a week that would move holds another race or a completed workout';
  end if;

  set constraints plan_workouts_one_per_day deferred;
  set constraints plan_weeks_plan_id_week_index_key deferred;

  if v_drop_count > 0 then
    update plan_workouts wo
    set scheduled_date = wo.scheduled_date - 7 * (
      select count(*)::integer from plan_weeks d
      where d.id = any (v_drops) and d.week_index < w.week_index
    )
    from plan_weeks w
    where wo.week_id = w.id and w.plan_id = p_plan_id
      and not (w.id = any (v_drops)) and w.week_index > v_first_drop;

    update plan_weeks w
    set week_index = w.week_index - (
      select count(*)::integer from plan_weeks d
      where d.id = any (v_drops) and d.week_index < w.week_index
    )
    where w.plan_id = p_plan_id and not (w.id = any (v_drops)) and w.week_index > v_first_drop;

    delete from plan_weeks where id = any (v_drops);
  end if;

  if v_insert > 0 then
    v_carry_hr := private.caller_may_carry_hr_targets();

    update plan_workouts
    set scheduled_date = scheduled_date + 7 * v_insert
    where week_id in (
      select id from plan_weeks where plan_id = p_plan_id and week_index >= p_insert_at
    );
    update plan_weeks
    set week_index = week_index + v_insert
    where plan_id = p_plan_id and week_index >= p_insert_at;

    for i in 0 .. v_insert - 1 loop
      insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
      values (
        p_plan_id, p_insert_at + i, 'build',
        coalesce((select sum(wo.target_distance_m) from plan_workouts wo
                  where wo.week_id = v_src.id and wo.kind <> 'race'), 0),
        v_src.notes,
        v_src.advice
      )
      returning id into v_new_week_id;

      insert into plan_workouts (
        week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
        target_pace_sec_per_km, target_pace_end_sec_per_km, target_pace_tolerance_sec,
        pace_zone, structure, notes,
        target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm, advice,
        lengthened_from_m
      )
      select v_new_week_id,
             wo.scheduled_date + 7 * (p_insert_at + i - v_src.week_index),
             wo.kind, wo.target_distance_m, wo.target_duration_seconds,
             wo.target_pace_sec_per_km, wo.target_pace_end_sec_per_km, wo.target_pace_tolerance_sec,
             wo.pace_zone, wo.structure, wo.notes,
             wo.target_rpe_min, wo.target_rpe_max,
             case when v_carry_hr then wo.target_hr_min_bpm end,
             case when v_carry_hr then wo.target_hr_max_bpm end,
             wo.advice,
             wo.lengthened_from_m
      from plan_workouts wo
      where wo.week_id = v_src.id and wo.kind <> 'race';
    end loop;
  end if;

  select w.week_index into v_last_index from plan_weeks w where w.id = v_last_week_id;
  if p_race_date < plan_row.start_date + 7 * v_last_index
     or p_race_date > plan_row.start_date + 7 * v_last_index + 6 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = format('change_plan_race_date: %s does not fall in the plan''s race week', p_race_date);
  end if;

  if p_race_workout_id is not null then
    select scheduled_date into v_race_old from plan_workouts where id = p_race_workout_id;
    if v_race_old <> p_race_date then
      select wo.id into v_occupant from plan_workouts wo
      where wo.week_id = v_last_week_id and wo.scheduled_date = p_race_date;
      if v_occupant is not null then
        if exists (
          select 1 from plan_workouts wo
          where wo.id = v_occupant
            and (wo.kind = 'race' or wo.completed_run_id is not null or wo.manually_completed)
        ) then
          raise exception using
            errcode = 'invalid_parameter_value',
            message = 'change_plan_race_date: the new race day holds another race or a completed workout';
        end if;
        if v_race_old > p_today and v_race_old < p_race_date then
          update plan_workouts set scheduled_date = v_race_old where id = v_occupant;
        else
          delete from plan_workouts where id = v_occupant;
        end if;
      end if;
      update plan_workouts set scheduled_date = p_race_date where id = p_race_workout_id;
    end if;
  end if;

  if exists (
    select 1 from plan_workouts wo
    where wo.week_id = v_last_week_id
      and (wo.scheduled_date > p_race_date
           or (wo.scheduled_date = p_race_date and p_race_workout_id is not null
               and wo.id <> p_race_workout_id))
      and (wo.kind = 'race' or wo.completed_run_id is not null or wo.manually_completed)
  ) then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'change_plan_race_date: a race or a completed workout falls after the new race date';
  end if;
  delete from plan_workouts
  where week_id = v_last_week_id and scheduled_date > p_race_date;

  set constraints plan_workouts_one_per_day immediate;
  set constraints plan_weeks_plan_id_week_index_key immediate;

  update plan_weeks
  set target_volume_m = coalesce((
    select sum(wo.target_distance_m) from plan_workouts wo where wo.week_id = v_last_week_id
  ), 0)
  where id = v_last_week_id;

  update training_plans
  set end_date = p_race_date, updated_at = now()
  where id = p_plan_id;
end;
$$;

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
  v_eased uuid[];
  new_plan_id uuid;
  new_week_id uuid;
  new_workout_id uuid;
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
  select l.started_at, l.ended_at into v_layoff
  from private.plan_layoff(src) l
  where not private.layoff_spent(src, l.ended_at);
  v_eased := private.already_eased(src);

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
      select o.*,
        wo.id = any (v_eased) and o.target_distance_m is not distinct from wo.target_distance_m as stays_eased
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
        target_hr_min_bpm, target_hr_max_bpm, advice,
        lengthened_from_m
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
        workout_record.advice,
        workout_record.lengthened_from_m
      )
      returning id into new_workout_id;
      if workout_record.stays_eased then
        insert into private.pause_eased_workouts (workout_id) values (new_workout_id);
      end if;
    end loop;
  end loop;

  return new_plan_id;
end;
$$;

create or replace function private.plan_workout_image(w public.plan_workouts)
returns jsonb
language sql
stable
set search_path = ''
set timezone = 'UTC'
as $$
  select jsonb_build_object(
    'id', w.id,
    'week_id', w.week_id,
    'scheduled_date', w.scheduled_date,
    'kind', w.kind,
    'target_distance_m', w.target_distance_m,
    'target_duration_seconds', w.target_duration_seconds,
    'target_pace_sec_per_km', w.target_pace_sec_per_km,
    'target_pace_end_sec_per_km', w.target_pace_end_sec_per_km,
    'target_pace_tolerance_sec', w.target_pace_tolerance_sec,
    'pace_zone', w.pace_zone,
    'target_rpe_min', w.target_rpe_min,
    'target_rpe_max', w.target_rpe_max,
    'structure', w.structure,
    'notes', w.notes,
    'race_name', w.race_name,
    'race_priority', w.race_priority,
    'race_taper_applied_at', w.race_taper_applied_at,
    'skipped_at', w.skipped_at,
    'missed_ack_at', w.missed_ack_at,
    'done', w.completed_run_id is not null or w.manually_completed
  ) || case when w.lengthened_from_m is null then '{}'::jsonb
       else jsonb_build_object('lengthened_from_m', w.lengthened_from_m) end;
$$;

create or replace function private.put_plan_workout(p_image jsonb)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid := (p_image ->> 'id')::uuid;
begin
  update public.plan_workouts set
    scheduled_date = (p_image ->> 'scheduled_date')::date,
    kind = (p_image ->> 'kind')::public.workout_kind,
    target_distance_m = (p_image ->> 'target_distance_m')::numeric,
    lengthened_from_m = (p_image ->> 'lengthened_from_m')::numeric,
    target_duration_seconds = (p_image ->> 'target_duration_seconds')::numeric::integer,
    target_pace_sec_per_km = (p_image ->> 'target_pace_sec_per_km')::numeric::integer,
    target_pace_end_sec_per_km = (p_image ->> 'target_pace_end_sec_per_km')::numeric::integer,
    target_pace_tolerance_sec = (p_image ->> 'target_pace_tolerance_sec')::numeric::integer,
    pace_zone = p_image ->> 'pace_zone',
    target_rpe_min = (p_image ->> 'target_rpe_min')::smallint,
    target_rpe_max = (p_image ->> 'target_rpe_max')::smallint,
    structure = nullif(p_image -> 'structure', 'null'::jsonb),
    notes = p_image ->> 'notes',
    race_name = p_image ->> 'race_name',
    race_priority = p_image ->> 'race_priority',
    race_taper_applied_at = (p_image ->> 'race_taper_applied_at')::timestamptz,
    skipped_at = case when p_image ->> 'skipped_at' = 'now' then now()
                      else (p_image ->> 'skipped_at')::timestamptz end
   where id = v_id;
  if not found then
    raise exception 'A workout in this change is no longer in the plan.' using errcode = 'MCPV1';
  end if;
  -- On its own: plan_workouts_clear_missed_ack empties it when the day moves.
  update public.plan_workouts
     set missed_ack_at = (p_image ->> 'missed_ack_at')::timestamptz
   where id = v_id and missed_ack_at is distinct from (p_image ->> 'missed_ack_at')::timestamptz;
end;
$$;

-- Stretches the plan made itself and still holds. One the runner has since
-- changed by hand is left alone: the workout no longer reads as an adjustment
-- left it. A stretch made through the free re-plan before this migration was
-- recorded nowhere and cannot be found. Each row keeps its last editor, and
-- nobody is notified. Running it again changes nothing.
create function private.backfill_lengthened_from()
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_count integer := 0;
  w record;
begin
  perform set_config('threkir.plan_race_request', 'on', true);
  for w in
    with lines as (
      select pa.plan_id, pa.created_at, c.ordinality,
             (c.value ->> 'workout_id')::uuid as workout_id,
             c.value -> 'after' ->> 'kind' as kind,
             round((c.value -> 'before' ->> 'target_distance_m')::numeric, 2) as before_m,
             round((c.value -> 'after' ->> 'target_distance_m')::numeric, 2) as after_m
        from public.plan_adjustments pa
       cross join lateral jsonb_array_elements(pa.changes) with ordinality c
       where pa.reverted_at is null
    )
    select distinct on (wo.id) wo.id, wo.updated_by, s.before_m
      from lines s
      join public.plan_workouts wo on wo.id = s.workout_id
      join public.plan_weeks pw on pw.id = wo.week_id and pw.plan_id = s.plan_id
     where s.kind = 'long' and s.after_m > s.before_m
       and wo.lengthened_from_m is null
       and exists (
         select 1 from lines l
          where l.workout_id = wo.id and l.plan_id = s.plan_id and l.created_at >= s.created_at
            and l.kind = wo.kind::text and l.after_m is not distinct from wo.target_distance_m)
     order by wo.id, s.created_at
  loop
    perform set_config('request.jwt.claim.sub', coalesce(w.updated_by::text, ''), true);
    update public.plan_workouts set lengthened_from_m = w.before_m where id = w.id;
    v_count := v_count + 1;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('threkir.plan_race_request', '', true);
  return v_count;
end;
$$;

revoke execute on function private.backfill_lengthened_from() from public, anon, authenticated;

select private.backfill_lengthened_from();
