-- Three corrections to the plan adjustment functions after review (issue
-- #1753). Both bodies are those of 20280731100100 with the changes named
-- here; the owner check still comes first, a repeat still answers before the
-- Pro gate, and PADJ1 / PADJ3 are unchanged. PADJ2 is gone: a plan a coach
-- assigned adjusts like any other and the coach is told (20280731100300,
-- decisions § 3596).
--
-- 1. Distances are rounded to the column's two decimal places on the way in.
--    plan_workouts.target_distance_m is numeric(10,2) and a client's
--    arithmetic is floating point, so a proposal could differ from the stored
--    row by noise: 3057.7200000000003 summed to more than its `before` and was
--    refused as added distance, and 4724.8099999999995 was stored as 4724.81
--    while the record kept the long form, so the revert no longer recognised
--    the workout. apply_plan_adjustment now rounds every `before` and `after`
--    distance first and uses the rounded value for the stale check, the sum,
--    the write and the record.
--
-- 2. revert_plan_adjustment leaves the past and the runner's later edits
--    alone, and returns integer, the number of workouts put back (it returned
--    void, so the function is dropped and created again with the same
--    grants). Its own comment below has the rules.
--
-- 3. apply_plan_adjustment enforces two rules it only described:
--      * A change of day is a swap. The day a workout lands on must be a day
--        another change in the same call moves a workout of the same week
--        away from. A move onto a day with no row is refused, although such
--        days exist (a week built by hand or imported can hold fewer than
--        seven rows): an empty day is a day the runner chose not to train,
--        and filling it changes which days they run, which is theirs to
--        accept through the re-plan suggestion, not something a plan does to
--        itself. 22023, 'moves onto a day no other change frees'.
--      * No session from nothing. A rest day, or a workout with no distance
--        or a zero one, may stay as it is or become rest or easy; it may not
--        become any other kind, since the distance sum cannot see the load
--        that adds. 22023, 'has no distance to give and cannot become a
--        harder session'. `after.kind` is cast to workout_kind, so a kind the
--        enum does not hold is refused as before, and 'race' on either side
--        still is.
--
-- 4. A missed key session keeps its targets when another day takes it. A
--    change may name that session in `structure_from`. The function reads
--    the targets from the named row itself and copies them onto the day; the
--    client never sends a pace or a step, so there is nothing for it to
--    send a harder one in. The day must become a tempo, interval or
--    marathon-pace session from another kind, and a session is named once
--    per call (22023 otherwise). The named row must be a session of that
--    kind in the same plan week, dated before today and before the day, not
--    completed and not skipped; when it is not, the plan has changed since
--    the client read it or the call is wrong, and either way the answer is
--    PADJ3 'stale' and nothing is written. A runner with no saved time zone
--    has `today` read a day early, so for them the named row may be dated
--    up to today in UTC, the latest day that can be yesterday anywhere.
--    Pace zone, pace, heart-rate and effort targets are always copied. Steps and duration describe the whole
--    session, so they are copied only when the day runs the session's full
--    distance; a shortened session is a plain one at the same paces, as the
--    distance sum cannot see what longer steps would add. Steps saved
--    before plan_workouts_check_structure existed, which it would refuse
--    now, are not copied. The stored change keeps `structure_from`, and
--    `restore` already holds everything the day had, so
--    revert_plan_adjustment needs no change to put it back. The missed
--    session is read and never written.
--
-- Both functions now pin search_path = '' with every relation schema-
-- qualified, as the newer definer functions here do.
--
-- Lock: catalogue-only (one DROP FUNCTION, two CREATE OR REPLACE FUNCTION,
-- one REVOKE, one GRANT; docs/backend/migration_locks.md). No table is
-- touched. revert_plan_adjustment does not exist between the drop and the
-- create, inside this migration's transaction only.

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
  v_sources uuid[] := '{}';
  v_ids uuid[] := '{}';
  v_left text[] := '{}';
  v_landed text[] := '{}';
  v_stored jsonb := '[]'::jsonb;
  v_new uuid;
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
          'whole', coalesce(src.target_distance_m > 0 and src.target_distance_m = v_after_m, false),
          'target_duration_seconds', src.target_duration_seconds,
          'structure', case when private.workout_structure_error(src.structure) is null
            then src.structure end,
          'pace_zone', src.pace_zone,
          'target_pace_sec_per_km', src.target_pace_sec_per_km,
          'target_pace_end_sec_per_km', src.target_pace_end_sec_per_km,
          'target_pace_tolerance_sec', src.target_pace_tolerance_sec,
          'target_hr_min_bpm', src.target_hr_min_bpm,
          'target_hr_max_bpm', src.target_hr_max_bpm,
          'target_rpe_min', src.target_rpe_min,
          'target_rpe_max', src.target_rpe_max)
        into v_carry
      from public.plan_workouts src
      where src.id = v_from
        and src.week_id = r.week_id
        and src.scheduled_date < v_after_date
        and src.scheduled_date < v_today + case when v_tz is null then 2 else 0 end
        and src.completed_run_id is null
        and not src.manually_completed
        and src.skipped_at is null
        and src.kind::text = v_after_kind
      for share of src;
      if v_carry is null then
        raise exception using errcode = 'PADJ3', message = 'stale';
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

    if v_carry is not null then
      update public.plan_workouts set
        target_duration_seconds = case when (v_carry->>'whole')::boolean
          then (v_carry->>'target_duration_seconds')::integer end,
        structure = case when (v_carry->>'whole')::boolean
          then nullif(v_carry->'structure', 'null'::jsonb) end,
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
    ) || case when v_from is null then '{}'::jsonb
         else jsonb_build_object('structure_from', v_from) end);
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

  insert into public.plan_adjustments (plan_id, user_id, trigger, week_index, occurrence_key, changes)
  values (p_plan_id, caller, p_trigger, p_week_index, p_occurrence_key, v_stored)
  returning id into v_new;
  perform private.notify_coach_of_plan_adjustment(p_plan_id);
  return v_new;
end;
$$;

drop function public.revert_plan_adjustment(uuid);

-- Puts back what an adjustment changed, as far as that is still the runner's
-- to take back, and returns how many workouts went back.
--
-- A workout goes back only when it still reads as the adjustment left it
-- (date, kind, distance), is not completed and not skipped, and neither the
-- day it is on nor the day it would return to is before today in the
-- runner's time zone (today as apply_plan_adjustment reads it): the past is
-- frozen for a revert as it is for an apply.
--
-- Only what the adjustment took is put back. A change of kind or distance
-- cleared the duration and structure, and a change of kind cleared the pace,
-- heart-rate and effort targets, or replaced them with a missed session's
-- (`structure_from`); those come back from `restore`. A change
-- that only moved the day cleared nothing, so the targets the workout has
-- now, which may be newer than the adjustment, stay.
--
-- When putting the dates back would leave two workouts on one day, the dates
-- stay and only kind, distance and targets go back. 'back_to_back' advice is
-- set again where the adjustment cost it and it is true once more.
--
-- The adjustment is stamped reverted_at whatever the count, so the question
-- is asked once: 0 means nothing could go back (every workout was run,
-- skipped, changed since, or is in the past) and the client says so. An
-- adjustment already reverted returns 0 and writes nothing.
--
-- A revert sends the coach of an assigned plan nothing; it takes back their
-- unread 'plan_adjusted' notice when the whole adjustment went back and no
-- other is in place (private.withdraw_plan_adjustment_notice, 20280731100300).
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
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'revert_plan_adjustment: not authenticated';
  end if;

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

  perform 1 from public.training_plans tp where tp.id = v_adj.plan_id for update;

  select us.prefs ->> 'time_zone' into v_tz
  from public.user_settings us
  where us.user_id = caller;
  v_today := private.athlete_local_date(v_tz, now());
  if v_tz is null then
    v_today := v_today - 1;
  end if;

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
          then nullif(c.restore->'structure', 'null'::jsonb) else wo.structure end,
        pace_zone = case when c.rekinded
          then c.restore->>'pace_zone' else wo.pace_zone end,
        target_pace_sec_per_km = case when c.rekinded
          then (c.restore->>'target_pace_sec_per_km')::integer else wo.target_pace_sec_per_km end,
        target_pace_end_sec_per_km = case when c.rekinded
          then (c.restore->>'target_pace_end_sec_per_km')::integer else wo.target_pace_end_sec_per_km end,
        target_pace_tolerance_sec = case when c.rekinded
          then (c.restore->>'target_pace_tolerance_sec')::integer else wo.target_pace_tolerance_sec end,
        target_hr_min_bpm = case when c.rekinded
          then (c.restore->>'target_hr_min_bpm')::integer else wo.target_hr_min_bpm end,
        target_hr_max_bpm = case when c.rekinded
          then (c.restore->>'target_hr_max_bpm')::integer else wo.target_hr_max_bpm end,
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

  update public.plan_adjustments set reverted_at = now() where id = p_adjustment_id;
  perform private.withdraw_plan_adjustment_notice(p_adjustment_id, v_count);
  return v_count;
end;
$$;

revoke execute on function public.revert_plan_adjustment(uuid) from public, anon;
grant execute on function public.revert_plan_adjustment(uuid) to authenticated;
