-- An easy, long or recovery run keeps steps of its own when a plan adjustment
-- changes its distance (issue #1753, decisions § 3758).
--
-- apply_plan_adjustment cleared the steps of every such day, so strides or a
-- faster finish were lost whenever a week was eased, a long run was held or
-- made longer, or an easy run paid for it. The server now resizes the stored
-- steps with private.resized_easy_run: the extra stays and the easy running
-- takes the change, until the extra would fill more than a fifth of the run
-- and more than its own share, when it is cut to that. Steps it can't resize
-- are cleared, as before. What it wrote is recorded in the change's `steps`,
-- which revert_plan_adjustment and private.without_pause_ease already compare.
--
-- The call is unchanged, so released apps get the same week. The body is
-- otherwise that of 20280816100000. No signature changes, so the grants stand.
--
-- Lock: functions only. No table is touched.

-- The steps of an easy, long or recovery run of p_full_m once it is p_new_m,
-- or null when it is run with none. p_pace is the run's own pace: a steady
-- part no faster than it is easy running. The clients hold the same rule
-- (resizedEasyRun) and the same cases (fixtures/workout_structure_cases.json).
create function private.resized_easy_run(
  p_structure jsonb,
  p_full_m numeric,
  p_new_m numeric,
  p_pace integer
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  s jsonb := private.savable_workout_structure(p_structure);
  v_target bigint := round(coalesce(p_full_m, 0) * 100);
  v_size bigint := round(p_new_m * 100);
  v_warmup jsonb := nullif(s->'warmup', 'null'::jsonb);
  v_repeats jsonb := nullif(s->'repeats', 'null'::jsonb);
  v_steady jsonb := nullif(s->'steady', 'null'::jsonb);
  v_cooldown jsonb := nullif(s->'cooldown', 'null'::jsonb);
  v_timed boolean := false;
  v_timed_rest boolean;
  v_count bigint := 0;
  v_unit bigint := 0;
  v_pace numeric := (v_steady->>'pace_sec_per_km')::numeric;
  v_fast boolean;
  v_finish bigint := 0;
  v_seconds bigint := coalesce((v_steady->>'duration_s')::numeric, 0);
  v_parts jsonb[];
  v_easy bigint[];
  v_said bigint;
  v_extra bigint;
  v_full bigint;
  v_total bigint;
  v_room bigint;
  v_fits bigint;
  v_kept bigint;
  v_now bigint;
  v_rest bigint;
  v_longest integer := 1;
  v_next jsonb := '{}'::jsonb;
  v_keys text[] := array['warmup', 'steady', 'cooldown'];
begin
  if s is null or v_size is null or v_size <= 0 then
    return null;
  end if;

  if v_repeats is not null then
    v_count := (v_repeats->>'count')::numeric;
    v_timed_rest := coalesce((v_repeats->>'recovery_distance_m')::numeric, 0) <= 0
      and coalesce((v_repeats->>'recovery_duration_s')::numeric, 0) > 0;
    v_timed := v_repeats->>'distance_m' is null or v_timed_rest;
    v_unit := case when v_repeats->>'distance_m' is null
        then round((v_repeats->>'duration_s')::numeric * 100000
                   / coalesce((v_repeats->>'pace_sec_per_km')::numeric, 240))
        else round((v_repeats->>'distance_m')::numeric * 100) end
      + case when v_timed_rest
        then round((v_repeats->>'recovery_duration_s')::numeric * 100000 / 360)
        else round(coalesce((v_repeats->>'recovery_distance_m')::numeric, 0) * 100) end;
  end if;

  v_fast := v_pace is not null
    and not coalesce(v_pace >= p_pace, false)
    and not coalesce(
      num_nonnulls(v_warmup, v_repeats, v_cooldown) = 0
      and round((v_steady->>'distance_m')::numeric * 100) >= v_target, false);
  if v_fast then
    if v_steady->>'distance_m' is null then
      v_timed := true;
      v_finish := round(v_seconds * 100000 / v_pace);
    else
      v_finish := round((v_steady->>'distance_m')::numeric * 100);
    end if;
  end if;

  v_parts := array[v_warmup, case when not v_fast then v_steady end, v_cooldown];
  for i in 1 .. 3 loop
    if v_parts[i] is not null and v_parts[i]->>'distance_m' is null then
      return null;
    end if;
    v_easy[i] := round(coalesce((v_parts[i]->>'distance_m')::numeric, 0) * 100);
  end loop;
  v_extra := v_count * v_unit + v_finish;
  v_said := v_easy[1] + v_easy[2] + v_easy[3];
  if p_full_m is null and v_timed then
    return null;
  end if;
  v_full := case when v_timed then v_target else greatest(v_target, v_said + v_extra) end;
  if v_full <= 0 or greatest(v_full, v_size, v_said, v_extra) > 50000000 then
    return null;
  end if;
  v_easy[4] := greatest(v_full - v_said - v_extra, 0);
  v_total := v_said + v_easy[4];
  if v_total = 0 then
    return null;
  end if;

  v_fits := v_count;
  v_kept := v_finish;
  v_room := greatest(v_extra * v_size / v_full, v_size / 5);
  if v_extra > v_room then
    v_fits := v_count * v_room / v_extra;
    if v_fits < 2 then
      v_fits := 0;
    end if;
    if v_fast and v_steady->>'distance_m' is not null then
      v_kept := v_finish * v_room / v_extra / 10000 * 10000;
    elsif v_fast then
      v_seconds := v_seconds * v_room / v_extra / 60 * 60;
      v_kept := round(v_seconds * 100000 / v_pace);
    end if;
    if v_fits = 0 and v_kept = 0 then
      return null;
    end if;
  end if;

  v_now := v_total + v_size - v_full + v_extra - v_fits * v_unit - v_kept;
  if v_now <= 0 then
    return null;
  end if;
  for i in 2 .. 4 loop
    if v_easy[i] > v_easy[v_longest] then
      v_longest := i;
    end if;
  end loop;
  v_easy[v_longest] := 0;
  v_rest := v_now - (v_easy[1] + v_easy[2] + v_easy[3] + v_easy[4]);
  if v_rest < greatest(v_easy[1], v_easy[2], v_easy[3], v_easy[4]) then
    for i in 1 .. 4 loop
      v_easy[i] := v_easy[i] * v_now / v_total;
    end loop;
    v_rest := v_now - (v_easy[1] + v_easy[2] + v_easy[3] + v_easy[4]);
  end if;
  v_easy[v_longest] := v_rest;

  for i in 1 .. 3 loop
    continue when v_parts[i] is null;
    if v_easy[i] < 100 then
      return null;
    end if;
    if v_easy[i] <> round((v_parts[i]->>'distance_m')::numeric * 100) then
      v_parts[i] := (v_parts[i] - 'duration_s')
        || jsonb_build_object('distance_m', trim_scale(v_easy[i] / 100.0));
    end if;
    v_next := v_next || jsonb_build_object(v_keys[i], v_parts[i]);
  end loop;
  if v_fits > 0 then
    v_next := v_next || jsonb_build_object('repeats', v_repeats || jsonb_build_object('count', v_fits));
  end if;
  if v_fast and v_kept > 0 then
    if v_steady->>'distance_m' is null then
      v_steady := v_steady || jsonb_build_object('duration_s', v_seconds);
    elsif v_kept <> v_finish then
      v_steady := (v_steady - 'duration_s')
        || jsonb_build_object('distance_m', trim_scale(v_kept / 100.0));
    end if;
    v_next := v_next || jsonb_build_object('steady', v_steady);
  end if;
  return v_next;
end;
$$;

revoke execute on function private.resized_easy_run(jsonb, numeric, numeric, integer)
  from public, anon, authenticated;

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
