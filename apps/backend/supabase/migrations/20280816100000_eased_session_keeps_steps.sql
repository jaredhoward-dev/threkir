-- A tempo, interval or marathon-pace day eased after a pause keeps its steps
-- (issue #1753, decisions § 3687).
--
-- A pause_return scales a day's distance, and apply_plan_adjustment cleared the
-- steps of any day whose distance changed, so an eased interval day held
-- interval pace and no intervals. It now runs a shorter version of its own
-- session, cut by private.shorter_session from the stored row as a missed
-- session moved to a shorter day is. A day too short for its session becomes an
-- easy run of the eased distance, with no pace of its own.
--
-- The call sends the distance the day is eased to and the server works out the
-- rest, so released apps, which send the same and know nothing of the steps,
-- get the same week. A day sent as 'easy' is taken as sent: it asks for less.
--
-- The change records the steps it wrote (`steps`). revert_plan_adjustment and
-- private.without_pause_ease compare them with the day's to tell an untouched
-- day from one changed since, where both used to expect none; a change without
-- the key wrote none. without_pause_ease and put_back_pause_eases also bring
-- back the kind and the paces of a day that became easy.
--
-- Both put-backs, and a session moved to another day, leave heart-rate targets
-- out while heart-rate prescription is off or the runner's health-data consent
-- is withdrawn: plan_workouts_check_hr_target refused them, which failed the
-- whole Keep the original week, and would have failed Shift dates.
--
-- Keep the original week leaves a day alone when the runner has given it a
-- pace, a heart rate or an effort since the adjustment cleared them, as
-- without_pause_ease already did.
--
-- The four bodies are otherwise those of 20280807100000. No signature changes,
-- so the grants stand.
--
-- Lock: functions only. No table is touched.

create or replace function private.without_pause_ease(p_plan_id uuid, p_workout public.plan_workouts)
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
    exit when p_workout.kind::text is distinct from ch -> 'after' ->> 'kind'
      or p_workout.target_distance_m is distinct from
         round((ch -> 'after' ->> 'target_distance_m')::numeric, 2)
      or p_workout.target_duration_seconds is not null
      or p_workout.structure is distinct from nullif(ch -> 'steps', 'null'::jsonb);
    if ch -> 'before' ->> 'kind' is distinct from ch -> 'after' ->> 'kind' then
      exit when num_nonnulls(
        p_workout.pace_zone, p_workout.target_pace_sec_per_km, p_workout.target_pace_end_sec_per_km,
        p_workout.target_pace_tolerance_sec, p_workout.target_hr_min_bpm, p_workout.target_hr_max_bpm,
        p_workout.target_rpe_min, p_workout.target_rpe_max) > 0;
      p_workout.kind := (ch -> 'before' ->> 'kind')::public.workout_kind;
      p_workout.pace_zone := ch -> 'restore' ->> 'pace_zone';
      p_workout.target_pace_sec_per_km := (ch -> 'restore' ->> 'target_pace_sec_per_km')::integer;
      p_workout.target_pace_end_sec_per_km := (ch -> 'restore' ->> 'target_pace_end_sec_per_km')::integer;
      p_workout.target_pace_tolerance_sec := (ch -> 'restore' ->> 'target_pace_tolerance_sec')::integer;
      if private.hr_prescription_enabled() and exists (
        select 1
        from public.training_plans tp
        join public.user_profiles up on up.id = tp.user_id
        where tp.id = p_plan_id and up.health_data_consent_at is not null
      ) then
        p_workout.target_hr_min_bpm := (ch -> 'restore' ->> 'target_hr_min_bpm')::integer;
        p_workout.target_hr_max_bpm := (ch -> 'restore' ->> 'target_hr_max_bpm')::integer;
      end if;
      p_workout.target_rpe_min := (ch -> 'restore' ->> 'target_rpe_min')::integer;
      p_workout.target_rpe_max := (ch -> 'restore' ->> 'target_rpe_max')::integer;
    end if;
    p_workout.target_distance_m := round((ch -> 'before' ->> 'target_distance_m')::numeric, 2);
    p_workout.target_duration_seconds := (ch -> 'restore' ->> 'target_duration_seconds')::integer;
    p_workout.structure := private.savable_workout_structure(
      nullif(ch -> 'restore' -> 'structure', 'null'::jsonb));
  end loop;
  return p_workout;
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

  foreach v_with_dates in array array[true, false] loop
    begin
      if v_with_dates then
        set constraints public.plan_workouts_one_per_day deferred;
      end if;
      update public.plan_workouts wo set
        scheduled_date = case when v_with_dates then c.before_date else wo.scheduled_date end,
        kind = c.before_kind::public.workout_kind,
        target_distance_m = c.before_m,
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
