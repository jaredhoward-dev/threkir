-- A Pro runner's plan adjusts itself around missed sessions, and every
-- adjustment can be taken back (issue #1753).
--
-- The client runs a pure engine (plan_auto_adjust, a TS/Dart parity pair) when
-- the runner opens the app. When it proposes an adjustment and the runner is
-- Pro, the client calls apply_plan_adjustment, which checks the proposal
-- against the stored plan, applies it and records it in one transaction. The
-- runner then sees what changed and why, with "Keep the original week", which
-- calls revert_plan_adjustment. A free runner's client writes nothing.
--
--   * public.plan_adjustments: one row per applied adjustment. Readable by its
--     owner, written only by the two functions below. `changes` is the list the
--     client sent ({workout_id, reason, before, after}, the last two holding
--     scheduled_date, kind and target_distance_m), each entry with a `restore`
--     object the server adds: the workout's duration, pace, heart-rate, effort
--     and structure targets as they were, which a change of kind or distance
--     clears and a revert puts back.
--   * public.apply_plan_adjustment: SECURITY DEFINER, authenticated only. The
--     caller owns the plan and is Pro (public.is_pro()), or nothing is written.
--   * public.revert_plan_adjustment: the owner, Pro or not, so a runner whose
--     Pro lapsed can still take the original week back.
--
-- SQLSTATEs a client reads:
--   42501  not signed in, or not the plan's owner (the same answer for a plan
--          that does not exist)
--   PADJ1  message 'pro_required': the caller is not Pro
--   PADJ2  message 'coach_assigned_plan': an active coach assigned the plan
--   PADJ3  message 'stale': a workout no longer matches `before`
--   22023  the proposal breaks a rule (the message says which)
--
-- Lock: a new empty table and two functions; nothing existing is altered
-- (docs/backend/migration_locks.md).

create table public.plan_adjustments (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.training_plans(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  trigger text not null
    check (trigger in ('missed_session', 'missed_long_run', 'missed_days', 'pause_return')),
  week_index integer not null check (week_index >= 0),
  occurrence_key text not null check (char_length(occurrence_key) between 1 and 120),
  changes jsonb not null
    check (jsonb_typeof(changes) = 'array' and jsonb_array_length(changes) between 1 and 20),
  created_at timestamptz not null default now(),
  reverted_at timestamptz,
  constraint plan_adjustments_one_per_occurrence unique (plan_id, occurrence_key)
);

create index plan_adjustments_plan_created on public.plan_adjustments (plan_id, created_at desc);
create index plan_adjustments_user_id on public.plan_adjustments (user_id);

alter table public.plan_adjustments enable row level security;

create policy "owner reads their plan adjustments"
  on public.plan_adjustments for select
  to authenticated
  using ((select auth.uid()) = user_id);

revoke all on public.plan_adjustments from anon, authenticated;
grant select on public.plan_adjustments to authenticated;
grant select, insert, update, delete on public.plan_adjustments to service_role;

-- The checks, in the order they answer:
--
--   1. The caller owns the plan; then is Pro; then the plan is a live one
--      (active, not a template) that no active coach assigned. A coach's plan
--      is left alone: the only word the coach would get is 'plan_ai_edit',
--      which says an AI suggestion was applied, and changes to such a plan
--      have their own path (propose_plan_change).
--   2. The same plan and occurrence key already recorded: its id comes back and
--      nothing is written.
--   3. Every change names a workout of this plan that is not completed or
--      skipped and still reads as `before` (else PADJ3). Both dates are today
--      or later in the runner's time zone (one day of slack when they have
--      none saved, as create_training_plan allows). The workout's week is not
--      a taper or race week, neither side is a race, and neither date is the
--      plan's last day, which is never written.
--   4. Dates: a workout stays inside its own plan week, the rule
--      reschedule_plan_workouts set, so no week's volume moves and the date
--      stays inside the plan. One workout per day still holds once all the
--      changes are in: a move onto a day that has a row (a rest day included)
--      must come with the change that moves that row away, so a move is a
--      swap or lands on a day with no row. Anything else fails with 23505 and
--      writes nothing.
--   5. Load: the `after` distances sum to no more than the `before` ones. The
--      server never adds distance.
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

  if not public.is_pro() then
    raise exception using errcode = 'PADJ1', message = 'pro_required';
  end if;

  if v_coach is not null and v_coach <> caller
     and private.is_active_coach_of(v_coach, caller) then
    raise exception using errcode = 'PADJ2', message = 'coach_assigned_plan';
  end if;

  select pa.id into v_existing
  from plan_adjustments pa
  where pa.plan_id = p_plan_id and pa.occurrence_key = p_occurrence_key;
  if found then
    return v_existing;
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
        'target_rpe_max', r.target_rpe_max)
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

revoke execute on function public.apply_plan_adjustment(uuid, text, integer, text, jsonb) from public, anon;
grant execute on function public.apply_plan_adjustment(uuid, text, integer, text, jsonb) to authenticated;

-- Puts back each workout that still reads as the adjustment left it and has
-- not been completed; a workout the runner has changed or run since keeps what
-- it has. When putting the dates back would leave two workouts on one day
-- (something else moved onto a freed day since), the dates stay as they are
-- and only kind, distance and targets go back. Reverting twice changes nothing
-- the second time.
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

  update plan_adjustments set reverted_at = now() where id = p_adjustment_id;
end;
$$;

revoke execute on function public.revert_plan_adjustment(uuid) from public, anon;
grant execute on function public.revert_plan_adjustment(uuid) to authenticated;
