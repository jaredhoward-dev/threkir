-- The first of two long days says so again (decisions § 3210, follow-up of
-- § 2348 and § 2980).
--
-- 1. plan_workouts.advice text, null = no stored advice. A set-shaped CHECK
--    (registered in apps/web/scripts/check_constraint_unions.mjs) holds the
--    vocabulary, today 'back_to_back' only: a long run whose next day is a
--    long run too. Nullable with no default, so the add is catalogue-only; the
--    CHECK lands NOT VALID and 20280410180100 validates it.
--
-- 2. The key is cleared once it stops being true. The runner, a coach, an AI
--    edit, a connected app and nine RPCs all change workouts, so the rule sits
--    on the table: deferred constraint triggers on plan_workouts and
--    plan_weeks recheck the plan at commit. Deferred, because the pair
--    straddles two plan weeks: a copy inserts the first day a week before the
--    second, and a swap or a shifted week passes through states where the pair
--    is briefly broken. The key is never added back: only the generator, or a
--    copy of its plan, sets it.
--
-- 3. Every function that writes a plan_workouts row from a payload or another
--    row carries the key. Each body below is its latest definition, named
--    above it, with only that changed. The official catalogue's two design
--    functions compare it, and private.check_connector_plan accepts it, so a
--    generated plan a connected app drafts keeps it.
--
-- 4. The clear in 2 is not an edit: it does not restamp updated_by or send the
--    runner a second plan_update.
--
-- Lock: ADD COLUMN and ADD CONSTRAINT ... NOT VALID take ACCESS EXCLUSIVE and
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE, each for the catalogue change only
-- (docs/backend/migration_locks.md).
--
-- Plans saved before this have no key and stay silent, as § 2980 left theirs.

alter table plan_workouts add column advice text;

alter table plan_workouts
  add constraint plan_workouts_advice_check
  check (advice is null or advice in ('back_to_back')) not valid;

comment on column plan_workouts.advice is
  'Structured advice key the plan generator writes for a workout that cannot be read from the row alone; cleared when it stops being true (decisions § 3210). Clients localize it.';

create function private.clear_untrue_workout_advice(p_plan_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.plan_workouts wo
     set advice = null
    from public.plan_weeks w
   where w.id = wo.week_id
     and w.plan_id = p_plan_id
     and wo.advice = 'back_to_back'
     and (wo.kind <> 'long' or not exists (
       select 1
         from public.plan_workouts n
         join public.plan_weeks nw on nw.id = n.week_id
        where nw.plan_id = p_plan_id
          and n.scheduled_date = wo.scheduled_date + 1
          and n.kind = 'long'));
$$;

revoke execute on function private.clear_untrue_workout_advice(uuid) from public, anon, authenticated;

create function private.recheck_workout_advice()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan uuid;
begin
  if tg_table_name = 'plan_weeks' then
    perform private.clear_untrue_workout_advice(old.plan_id);
    return null;
  end if;
  for v_plan in
    select distinct w.plan_id
      from public.plan_weeks w
     where (tg_op <> 'INSERT' and w.id = old.week_id)
        or (tg_op <> 'DELETE' and w.id = new.week_id)
  loop
    perform private.clear_untrue_workout_advice(v_plan);
  end loop;
  return null;
end;
$$;

revoke execute on function private.recheck_workout_advice() from public, anon, authenticated;

create constraint trigger plan_workouts_recheck_advice_insert
  after insert on plan_workouts
  deferrable initially deferred
  for each row
  when (new.advice is not null)
  execute function private.recheck_workout_advice();

create constraint trigger plan_workouts_recheck_advice_update
  after update on plan_workouts
  deferrable initially deferred
  for each row
  when ((new.advice is not null and new.advice is distinct from old.advice)
        or ((old.kind = 'long' or new.advice is not null)
            and (old.kind is distinct from new.kind
                 or old.scheduled_date is distinct from new.scheduled_date
                 or old.week_id is distinct from new.week_id)))
  execute function private.recheck_workout_advice();

create constraint trigger plan_workouts_recheck_advice_delete
  after delete on plan_workouts
  deferrable initially deferred
  for each row
  when (old.kind = 'long')
  execute function private.recheck_workout_advice();

-- A deleted week takes its workouts with it, and by commit their week row is
-- gone, so the plan is read off the week itself.
create constraint trigger plan_weeks_recheck_workout_advice
  after delete on plan_weeks
  deferrable initially deferred
  for each row
  execute function private.recheck_workout_advice();

-- From 20280312100000_whole_plan_drafts.sql.
create or replace function private.insert_training_plan(p_user uuid, p_plan jsonb, p_weeks jsonb, p_overlap text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_start date := (p_plan->>'start_date')::date;
  v_end date := (p_plan->>'end_date')::date;
  v_race_listing uuid;
  new_plan_id uuid;
  new_week_id uuid;
  wk jsonb;
  wo jsonb;
  overlapped record;
begin
  if coalesce(p_plan->>'race_listing_id', '')
       ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select l.id into v_race_listing
    from public_race_listings l
    where l.id = (p_plan->>'race_listing_id')::uuid;
  end if;

  if exists (
    select 1 from training_plans
    where user_id = p_user and status = 'active'
      and daterange(start_date, end_date, '[]') && daterange(v_start, v_end, '[]')
  ) then
    if p_overlap = 'refuse' then
      raise exception using
        errcode = 'exclusion_violation',
        message = 'create_training_plan: these dates overlap an active training plan';
    elsif p_overlap = 'replace' then
      update training_plans
      set status = 'abandoned', updated_at = now()
      where user_id = p_user
        and status = 'active'
        and daterange(start_date, end_date, '[]') && daterange(v_start, v_end, '[]');
    else
      if exists (
        select 1 from training_plans
        where user_id = p_user and status = 'active'
          and daterange(start_date, end_date, '[]') && daterange(v_start, v_end, '[]')
          and start_date >= v_start
      ) then
        raise exception using
          errcode = 'exclusion_violation',
          message = 'create_training_plan: an overlapping plan starts on or after the new start date, so it cannot be ended early';
      end if;
      for overlapped in
        select id from training_plans
        where user_id = p_user and status = 'active'
          and daterange(start_date, end_date, '[]') && daterange(v_start, v_end, '[]')
      loop
        perform trim_training_plan(overlapped.id, v_start - 1);
      end loop;
    end if;
  end if;

  insert into training_plans (
    user_id, name, goal_event, goal_distance_m, goal_time_seconds,
    start_date, end_date, days_per_week, vdot, current_5k_seconds,
    status, source, notes, race_listing_id
  )
  values (
    p_user, btrim(p_plan->>'name'), (p_plan->>'goal_event')::goal_event, (p_plan->>'goal_distance_m')::numeric,
    (p_plan->>'goal_time_seconds')::numeric::int,
    v_start, v_end, (p_plan->>'days_per_week')::int, (p_plan->>'vdot')::numeric,
    (p_plan->>'current_5k_seconds')::numeric::int,
    'active', 'generated', nullif(btrim(coalesce(p_plan->>'notes', '')), ''), v_race_listing
  )
  returning id into new_plan_id;

  for wk in select value from jsonb_array_elements(p_weeks) loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (
      new_plan_id,
      (wk->>'week_index')::int,
      coalesce((wk->>'phase')::plan_phase, 'base'),
      (wk->>'target_volume_m')::numeric,
      wk->>'notes',
      wk->>'advice'
    )
    returning id into new_week_id;

    for wo in select value from jsonb_array_elements(coalesce(wk->'workouts', '[]'::jsonb)) loop
      insert into plan_workouts (
        week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
        target_pace_sec_per_km, target_pace_tolerance_sec, structure, notes,
        race_name, race_priority, race_taper_applied_at,
        target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm, advice
      )
      values (
        new_week_id,
        (wo->>'scheduled_date')::date,
        (wo->>'kind')::workout_kind,
        (wo->>'target_distance_m')::numeric,
        (wo->>'target_duration_seconds')::numeric::int,
        (wo->>'target_pace_sec_per_km')::numeric::int,
        (wo->>'target_pace_tolerance_sec')::numeric::int,
        nullif(wo->'structure', 'null'::jsonb),
        wo->>'notes',
        wo->>'race_name',
        wo->>'race_priority',
        (wo->>'race_taper_applied_at')::timestamptz,
        (wo->>'target_rpe_min')::numeric::int,
        (wo->>'target_rpe_max')::numeric::int,
        (wo->>'target_hr_min_bpm')::numeric::int,
        (wo->>'target_hr_max_bpm')::numeric::int,
        wo->>'advice'
      );
    end loop;
  end loop;

  return new_plan_id;
end;
$$;

-- From 20280213100000_plan_weeks_advice.sql.
CREATE OR REPLACE FUNCTION public.assign_plan_to_athlete(p_source_plan_id uuid, p_athlete_id uuid, p_start_date date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  caller           uuid := auth.uid();
  src              training_plans%rowtype;
  date_offset_days int;
  new_plan_id      uuid;
  week_record      record;
  workout_record   record;
  new_week_id      uuid;
  overlapping      text;
begin
  if caller is null then
    raise exception 'assign_plan_to_athlete: not authenticated';
  end if;

  if caller = p_athlete_id then
    raise exception 'assign_plan_to_athlete: cannot assign a plan to yourself';
  end if;

  -- Consent gate: the active coach_athletes link is the athlete's consent.
  if not private.is_active_coach_of(caller, p_athlete_id) then
    raise exception 'assign_plan_to_athlete: not an active coach of athlete %', p_athlete_id;
  end if;

  -- Source must exist and be readable by the caller (own plan/template, or a
  -- club template they're a member of) -- mirrors clone_plan_template's gate.
  select * into src from training_plans where id = p_source_plan_id;
  if not found then
    raise exception 'assign_plan_to_athlete: source plan % not found', p_source_plan_id;
  end if;
  if src.user_id <> caller
     and not (src.is_template = true and src.club_id is not null and private.is_club_member(src.club_id))
  then
    raise exception 'assign_plan_to_athlete: not authorised to use source plan %', p_source_plan_id;
  end if;

  date_offset_days := p_start_date - src.start_date;

  -- Never silently clobber the athlete's own plan: refuse only when one of
  -- their active plans covers any of the assigned dates. A plan before or
  -- after the assignment can stay.
  select string_agg(format('"%s" (%s to %s)', name, start_date, end_date), ', ' order by start_date)
  into overlapping
  from training_plans
  where user_id = p_athlete_id and status = 'active'
    and daterange(start_date, end_date, '[]')
        && daterange(p_start_date, src.end_date + date_offset_days, '[]');
  if overlapping is not null then
    raise exception using
      errcode = 'exclusion_violation',
      message = 'assign_plan_to_athlete: these dates overlap the athlete''s active plan ' || overlapping;
  end if;

  insert into training_plans (
    user_id, name, goal_event, goal_distance_m, goal_time_seconds,
    start_date, end_date, days_per_week, vdot, current_5k_seconds,
    status, notes, parent_template_id, is_template, assigned_by_coach_id,
    source, rules
  )
  values (
    p_athlete_id, src.name, src.goal_event, src.goal_distance_m, src.goal_time_seconds,
    p_start_date, src.end_date + date_offset_days,
    src.days_per_week,
    -- Source-owner-private: the coach's own fitness measurements and their own
    -- plan-level free text. The prescription is plan_workouts + rules, both
    -- carried below. Same three columns 20270508_001 strips from a template.
    null, null,
    'active', null, p_source_plan_id, false, caller,
    src.source, src.rules
  )
  returning id into new_plan_id;

  -- Date-shift weeks → workouts by the same offset (mirrors clone_plan_template).
  for week_record in
    select * from plan_weeks where plan_id = p_source_plan_id order by week_index
  loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (new_plan_id, week_record.week_index, week_record.phase,
            week_record.target_volume_m, week_record.notes, week_record.advice)
    returning id into new_week_id;

    for workout_record in
      select * from plan_workouts where week_id = week_record.id
    loop
      insert into plan_workouts (
        week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
        target_pace_sec_per_km, target_pace_end_sec_per_km, target_pace_tolerance_sec,
        pace_zone, structure, notes,
        race_name, race_priority, race_taper_applied_at,
        target_rpe_min, target_rpe_max, advice
      )
      values (
        new_week_id,
        workout_record.scheduled_date + date_offset_days,
        workout_record.kind,
        workout_record.target_distance_m,
        workout_record.target_duration_seconds,
        workout_record.target_pace_sec_per_km,
        workout_record.target_pace_end_sec_per_km,
        workout_record.target_pace_tolerance_sec,
        workout_record.pace_zone,
        workout_record.structure,
        workout_record.notes,
        workout_record.race_name, workout_record.race_priority,
        workout_record.race_taper_applied_at,
        workout_record.target_rpe_min, workout_record.target_rpe_max,
        workout_record.advice
      );
    end loop;
  end loop;

  return new_plan_id;
end;
$function$;

-- From 20280213100000_plan_weeks_advice.sql.
CREATE OR REPLACE FUNCTION public.clone_plan_template(template_id uuid, new_start_date date, p_overlap text DEFAULT 'replace'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  caller uuid := auth.uid();
  tmpl training_plans%rowtype;
  new_plan_id uuid;
  new_week_id uuid;
  date_offset_days int;
  week_record record;
  workout_record record;
  overlapped record;
begin
  if caller is null then
    raise exception 'clone_plan_template: not authenticated';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'clone_plan_template: overlap must be refuse, replace or trim';
  end if;

  -- Anti-bulk-clone rate limit (migration 20260927_001). 20 clones per
  -- hour per caller — same shape as create_route. A club member with
  -- the public-template list cannot loop-clone every public template
  -- UUID and bulk-create rows under their account.
  perform enforce_create_rate_limit('clone_plan_template', caller, 20, 3600);

  select * into tmpl
  from training_plans
  where id = template_id and is_template = true;

  if not found then
    raise exception 'clone_plan_template: template not found';
  end if;

  if tmpl.user_id <> caller
     and not (tmpl.club_id is not null and is_club_member(tmpl.club_id))
  then
    raise exception 'clone_plan_template: not authorised to clone template %', template_id;
  end if;

  date_offset_days := new_start_date - tmpl.start_date;

  -- Resolve the active plans the new window overlaps per p_overlap, inside
  -- this transaction: a later failure rolls the resolution back with it.
  if exists (
    select 1 from training_plans
    where user_id = caller and status = 'active'
      and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]')
  ) then
    if p_overlap = 'refuse' then
      raise exception using
        errcode = 'exclusion_violation',
        message = 'clone_plan_template: these dates overlap an active training plan';
    elsif p_overlap = 'replace' then
      update training_plans
      set status = 'abandoned', updated_at = now()
      where user_id = caller
        and status = 'active'
        and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]');
    else
      if exists (
        select 1 from training_plans
        where user_id = caller and status = 'active'
          and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]')
          and start_date >= new_start_date
      ) then
        raise exception using
          errcode = 'exclusion_violation',
          message = 'clone_plan_template: an overlapping plan starts on or after the new start date, so it cannot be ended early';
      end if;
      for overlapped in
        select id from training_plans
        where user_id = caller and status = 'active'
          and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]')
      loop
        perform trim_training_plan(overlapped.id, new_start_date - 1);
      end loop;
    end if;
  end if;

  insert into training_plans (
    user_id, name, goal_event, goal_distance_m, goal_time_seconds,
    start_date, end_date, days_per_week, vdot, current_5k_seconds,
    status, notes, parent_template_id, is_template, source, rules
  )
  values (
    caller, tmpl.name, tmpl.goal_event, tmpl.goal_distance_m, tmpl.goal_time_seconds,
    new_start_date, tmpl.end_date + date_offset_days,
    tmpl.days_per_week,
    -- Publisher-private fitness data — never propagated to the clone
    -- (migration 20260721_001).
    null, null,
    'active', tmpl.notes, template_id, false, tmpl.source, tmpl.rules
  )
  returning id into new_plan_id;

  for week_record in
    select * from plan_weeks where plan_id = template_id order by week_index
  loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (new_plan_id, week_record.week_index, week_record.phase,
            week_record.target_volume_m, week_record.notes, week_record.advice)
    returning id into new_week_id;

    for workout_record in
      select * from plan_workouts where week_id = week_record.id
    loop
      insert into plan_workouts (
        week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
        target_pace_sec_per_km, target_pace_end_sec_per_km, target_pace_tolerance_sec,
        pace_zone, structure, notes,
        race_name, race_priority, race_taper_applied_at,
        target_rpe_min, target_rpe_max, advice
      )
      values (
        new_week_id,
        workout_record.scheduled_date + date_offset_days,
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
        workout_record.advice
      );
    end loop;
  end loop;

  return new_plan_id;
end;
$function$;

-- From 20280213100000_plan_weeks_advice.sql.
CREATE OR REPLACE FUNCTION public.clone_public_plan(template_id uuid, new_start_date date, p_overlap text DEFAULT 'replace'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  caller uuid := auth.uid();
  tmpl training_plans%rowtype;
  new_plan_id uuid;
  new_week_id uuid;
  date_offset_days int;
  week_record record;
  workout_record record;
  overlapped record;
begin
  if caller is null then
    raise exception 'clone_public_plan: not authenticated';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'clone_public_plan: overlap must be refuse, replace or trim';
  end if;

  -- Anti-bulk-clone rate limit — same shape as clone_plan_template
  -- (20 clones / hour / caller). A caller with the public library list
  -- cannot loop-clone every public template UUID into their account.
  perform enforce_create_rate_limit('clone_public_plan', caller, 20, 3600);

  -- DEFINER context bypasses RLS, so this reads any public template
  -- regardless of caller. The is_public_template gate is the access check.
  select * into tmpl
  from training_plans
  where id = template_id
    and is_template = true
    and is_public_template = true;

  if not found then
    raise exception 'clone_public_plan: public template not found';
  end if;

  date_offset_days := new_start_date - tmpl.start_date;

  -- Resolve the active plans the new window overlaps per p_overlap, inside
  -- this transaction: a later failure rolls the resolution back with it.
  if exists (
    select 1 from training_plans
    where user_id = caller and status = 'active'
      and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]')
  ) then
    if p_overlap = 'refuse' then
      raise exception using
        errcode = 'exclusion_violation',
        message = 'clone_public_plan: these dates overlap an active training plan';
    elsif p_overlap = 'replace' then
      update training_plans
      set status = 'abandoned', updated_at = now()
      where user_id = caller
        and status = 'active'
        and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]');
    else
      if exists (
        select 1 from training_plans
        where user_id = caller and status = 'active'
          and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]')
          and start_date >= new_start_date
      ) then
        raise exception using
          errcode = 'exclusion_violation',
          message = 'clone_public_plan: an overlapping plan starts on or after the new start date, so it cannot be ended early';
      end if;
      for overlapped in
        select id from training_plans
        where user_id = caller and status = 'active'
          and daterange(start_date, end_date, '[]') && daterange(new_start_date, tmpl.end_date + date_offset_days, '[]')
      loop
        perform trim_training_plan(overlapped.id, new_start_date - 1);
      end loop;
    end if;
  end if;

  insert into training_plans (
    user_id, name, goal_event, goal_distance_m, goal_time_seconds,
    start_date, end_date, days_per_week, vdot, current_5k_seconds,
    status, notes, parent_template_id, is_template, is_public_template,
    source, rules, source_author_id
  )
  values (
    caller, tmpl.name, tmpl.goal_event, tmpl.goal_distance_m, tmpl.goal_time_seconds,
    new_start_date, tmpl.end_date + date_offset_days,
    tmpl.days_per_week,
    -- Publisher-private fitness data — never propagated to the clone.
    -- The clone owner sets their own VDOT via /plans/new.
    null, null,
    'active', tmpl.notes, template_id, false, false,
    tmpl.source, tmpl.rules,
    -- "Started from" attribution, and the start a creator can count. A runner
    -- copying their own plan started from nobody else.
    nullif(tmpl.user_id, caller)
  )
  returning id into new_plan_id;

  for week_record in
    select * from plan_weeks where plan_id = template_id order by week_index
  loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (new_plan_id, week_record.week_index, week_record.phase,
            week_record.target_volume_m, week_record.notes, week_record.advice)
    returning id into new_week_id;

    for workout_record in
      select * from plan_workouts where week_id = week_record.id
    loop
      insert into plan_workouts (
        week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
        target_pace_sec_per_km, target_pace_end_sec_per_km,
        target_pace_tolerance_sec, pace_zone, structure, notes,
        race_name, race_priority, race_taper_applied_at,
        target_rpe_min, target_rpe_max, advice
      )
      values (
        new_week_id,
        workout_record.scheduled_date + date_offset_days,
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
        workout_record.advice
      );
    end loop;
  end loop;

  return new_plan_id;
end;
$function$;

-- From 20280312100000_whole_plan_drafts.sql.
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
    source, rules
  )
  values (
    caller, src.name, src.goal_event, src.goal_distance_m, src.goal_time_seconds,
    p_start_date, v_end, src.days_per_week, src.vdot, src.current_5k_seconds,
    'active', src.notes, src.parent_template_id, false, false,
    src.source, src.rules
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
      select * from plan_workouts where week_id = week_record.id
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

-- From 20280213100000_plan_weeks_advice.sql.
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
      target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm, advice
    )
    select v_new_week_id,
           wo.scheduled_date + 7 * (v_current + v_slot - v_src.week_index),
           wo.kind, wo.target_distance_m, wo.target_duration_seconds,
           wo.target_pace_sec_per_km, wo.target_pace_end_sec_per_km, wo.target_pace_tolerance_sec,
           wo.pace_zone, wo.structure, wo.notes,
           wo.target_rpe_min, wo.target_rpe_max,
           case when v_carry_hr then wo.target_hr_min_bpm end,
           case when v_carry_hr then wo.target_hr_max_bpm end,
           wo.advice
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

-- From 20280213100000_plan_weeks_advice.sql.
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
        target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm, advice
      )
      select v_new_week_id,
             wo.scheduled_date + 7 * (p_insert_at + i - v_src.week_index),
             wo.kind, wo.target_distance_m, wo.target_duration_seconds,
             wo.target_pace_sec_per_km, wo.target_pace_end_sec_per_km, wo.target_pace_tolerance_sec,
             wo.pace_zone, wo.structure, wo.notes,
             wo.target_rpe_min, wo.target_rpe_max,
             case when v_carry_hr then wo.target_hr_min_bpm end,
             case when v_carry_hr then wo.target_hr_max_bpm end,
             wo.advice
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

-- From 20280213100000_plan_weeks_advice.sql.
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
      target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm, advice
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
      workout_record.advice
    );
  end loop;

  update training_plans
    set end_date = end_date + 7, updated_at = now()
    where id = p_plan_id;

  return v_new_week_id;
end;
$function$;

-- From 20280213100000_plan_weeks_advice.sql.
create or replace function public.publish_plan_to_library(p_plan_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, private, pg_catalog
as $$
declare
  caller uuid := auth.uid();
  src training_plans%rowtype;
  v_copy_id uuid;
  v_shift int;
  v_week record;
  v_new_week uuid;
begin
  if caller is null then
    raise exception using errcode = '28000', message = 'publish_plan_to_library: not authenticated';
  end if;

  select * into src
    from training_plans
   where id = p_plan_id
     and user_id = caller
     and coalesce(is_template, false) = false
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'publish_plan_to_library: plan not found';
  end if;

  -- A second tap returns the copy the first one made.
  if src.library_copy_id is not null then
    return src.library_copy_id;
  end if;

  v_shift := private.library_copy_start(src.start_date) - src.start_date;

  insert into training_plans (
    user_id, name, goal_event, goal_distance_m, goal_time_seconds,
    start_date, end_date, days_per_week, vdot, current_5k_seconds,
    status, notes, is_template, is_public_template, club_id,
    parent_template_id, source, rules
  )
  values (
    caller, src.name, src.goal_event, src.goal_distance_m, null,
    src.start_date + v_shift, src.end_date + v_shift, src.days_per_week, null, null,
    'completed', null, true, true, null,
    null, coalesce(src.source, 'manual'), src.rules
  )
  returning id into v_copy_id;

  for v_week in
    select * from plan_weeks where plan_id = src.id order by week_index
  loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, notes, advice)
    values (v_copy_id, v_week.week_index, v_week.phase, v_week.target_volume_m, null, v_week.advice)
    returning id into v_new_week;

    -- The redaction trigger drops paces, notes, race names and paired
    -- durations; only the design columns are named here at all.
    insert into plan_workouts (
      week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
      pace_zone, structure, race_priority, race_taper_applied_at,
      target_rpe_min, target_rpe_max, advice
    )
    select v_new_week, wo.scheduled_date + v_shift, wo.kind, wo.target_distance_m,
           wo.target_duration_seconds, wo.pace_zone, wo.structure, wo.race_priority,
           wo.race_taper_applied_at + make_interval(days => v_shift),
           wo.target_rpe_min, wo.target_rpe_max, wo.advice
      from plan_workouts wo
     where wo.week_id = v_week.id;
  end loop;

  update training_plans set library_copy_id = v_copy_id where id = src.id;

  return v_copy_id;
end;
$$;

-- From 20280213100000_plan_weeks_advice.sql.
create or replace function private.official_catalogue_plan(p_item jsonb, p_club_id uuid, p_author_id uuid)
returns table (target_id uuid, action text)
language plpgsql
set search_path = public, private, pg_temp
as $$
#variable_conflict use_column
declare
  c_start constant date := date '2001-01-01';
  v_slug text := p_item ->> 'slug';
  v_weeks jsonb := p_item -> 'weeks';
  v_end date;
  v_id uuid;
  v_created boolean := false;
  v_written int := 0;
  v_rows int;
  v_week jsonb;
  v_week_id uuid;
begin
  if jsonb_typeof(v_weeks) is distinct from 'array' or jsonb_array_length(v_weeks) = 0 then
    raise exception 'load_official_catalogue: plan % has no weeks', v_slug using errcode = '22023';
  end if;
  v_end := c_start + (p_item ->> 'end_day')::int;

  select p.id into v_id
    from private.official_catalogue_items i
    join training_plans p on p.id = i.target_id
   where i.kind = 'training_plan' and i.slug = v_slug
     for update of p;

  if v_id is not null and private.organiser_dispute_hidden('training_plan', v_id) then
    return query select v_id, 'held'::text;
    return;
  end if;

  if v_id is not null then
    update training_plans p set
      user_id = p_author_id,
      club_id = p_club_id,
      name = p_item ->> 'name',
      goal_event = (p_item ->> 'goal_event')::goal_event,
      goal_distance_m = (p_item ->> 'goal_distance_m')::numeric,
      start_date = c_start,
      end_date = v_end,
      days_per_week = (p_item ->> 'days_per_week')::smallint,
      source = coalesce(p_item ->> 'source', 'generated'),
      is_template = true,
      is_public_template = true,
      status = 'completed',
      updated_at = now()
     where p.id = v_id
       and (p.user_id, p.club_id, p.name, p.goal_event::text, p.goal_distance_m, p.start_date, p.end_date,
            p.days_per_week, p.source, p.is_template, p.is_public_template, p.status)
           is distinct from
           (p_author_id, p_club_id, p_item ->> 'name', p_item ->> 'goal_event',
            round((p_item ->> 'goal_distance_m')::numeric, 2), c_start, v_end,
            (p_item ->> 'days_per_week')::smallint, coalesce(p_item ->> 'source', 'generated'), true, true,
            'completed');
    get diagnostics v_rows = row_count;
    v_written := v_written + v_rows;

    if private.official_plan_design_stored(v_id) is not distinct from
       private.official_plan_design_from_payload(v_weeks) then
      return query select v_id, case when v_written = 0 then 'unchanged' else 'updated' end;
      return;
    end if;
    delete from plan_weeks w where w.plan_id = v_id;
  else
    insert into training_plans (
      user_id, club_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week,
      status, source, is_template, is_public_template
    )
    values (
      p_author_id, p_club_id, p_item ->> 'name', (p_item ->> 'goal_event')::goal_event,
      (p_item ->> 'goal_distance_m')::numeric, c_start, v_end, (p_item ->> 'days_per_week')::smallint,
      'completed', coalesce(p_item ->> 'source', 'generated'), true, true
    )
    returning id into v_id;
    perform private.official_catalogue_point('training_plan', v_slug, v_id);
    v_created := true;
  end if;

  for v_week in select * from jsonb_array_elements(v_weeks) loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m, advice)
    values (v_id, (v_week ->> 'week_index')::smallint, (v_week ->> 'phase')::plan_phase,
            (v_week ->> 'target_volume_m')::numeric, v_week ->> 'advice')
    returning id into v_week_id;

    insert into plan_workouts (
      week_id, scheduled_date, kind, target_distance_m, target_duration_seconds, pace_zone, structure,
      target_rpe_min, target_rpe_max, advice
    )
    select v_week_id, c_start + (o ->> 'day')::int, (o ->> 'kind')::workout_kind,
           (o ->> 'target_distance_m')::numeric, (o ->> 'target_duration_seconds')::int, o ->> 'pace_zone',
           nullif(o -> 'structure', 'null'::jsonb), (o ->> 'target_rpe_min')::smallint,
           (o ->> 'target_rpe_max')::smallint, o ->> 'advice'
      from jsonb_array_elements(coalesce(v_week -> 'workouts', '[]'::jsonb)) o;
  end loop;

  return query select v_id, case when v_created then 'created' else 'updated' end;
end;
$$;

-- From 20280213100000_plan_weeks_advice.sql.
create or replace function private.official_plan_design_stored(p_plan_id uuid)
returns jsonb
language sql
stable
set search_path = public, private, pg_catalog
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'week_index', w.week_index::int,
           'phase', w.phase::text,
           'target_volume_m', w.target_volume_m,
           'advice', w.advice,
           'workouts', (
             select coalesce(jsonb_agg(jsonb_build_object(
                      'day', o.scheduled_date - p.start_date,
                      'kind', o.kind::text,
                      'target_distance_m', o.target_distance_m,
                      'target_duration_seconds', o.target_duration_seconds,
                      'pace_zone', o.pace_zone,
                      'structure', o.structure,
                      'target_rpe_min', o.target_rpe_min::int,
                      'target_rpe_max', o.target_rpe_max::int,
                      'advice', o.advice)
                    order by o.scheduled_date), '[]'::jsonb)
               from plan_workouts o
              where o.week_id = w.id))
         order by w.week_index), '[]'::jsonb)
    from plan_weeks w
    join training_plans p on p.id = w.plan_id
   where w.plan_id = p_plan_id;
$$;

-- From 20280213100000_plan_weeks_advice.sql.
create or replace function private.official_plan_design_from_payload(p_weeks jsonb)
returns jsonb
language sql
immutable
set search_path = public, private, pg_catalog
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'week_index', (w ->> 'week_index')::int,
           'phase', w ->> 'phase',
           'target_volume_m', round((w ->> 'target_volume_m')::numeric, 2),
           'advice', w ->> 'advice',
           'workouts', (
             select coalesce(jsonb_agg(jsonb_build_object(
                      'day', (o ->> 'day')::int,
                      'kind', o ->> 'kind',
                      'target_distance_m', round((o ->> 'target_distance_m')::numeric, 2),
                      'target_duration_seconds',
                        case when o ->> 'target_distance_m' is not null or o ->> 'kind' = 'race' then null
                             else (o ->> 'target_duration_seconds')::int end,
                      'pace_zone', o ->> 'pace_zone',
                      'structure', private.redact_plan_structure(nullif(o -> 'structure', 'null'::jsonb)),
                      'target_rpe_min', (o ->> 'target_rpe_min')::int,
                      'target_rpe_max', (o ->> 'target_rpe_max')::int,
                      'advice', o ->> 'advice')
                    order by (o ->> 'day')::int), '[]'::jsonb)
               from jsonb_array_elements(coalesce(w -> 'workouts', '[]'::jsonb)) o))
         order by (w ->> 'week_index')::int), '[]'::jsonb)
    from jsonb_array_elements(p_weeks) w;
$$;

-- From 20280405100000_whole_plan_cap_and_heart_rate.sql.
create or replace function private.check_connector_plan(p_plan jsonb, p_weeks jsonb)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
  c_plan_keys constant text[] := array['name', 'goal_event', 'goal_distance_m', 'goal_time_seconds', 'start_date',
    'end_date', 'days_per_week', 'vdot', 'current_5k_seconds', 'notes', 'race_listing_id'];
  c_week_keys constant text[] := array['week_index', 'phase', 'target_volume_m', 'notes', 'advice', 'workouts'];
  c_workout_keys constant text[] := array['scheduled_date', 'kind', 'target_distance_m', 'target_duration_seconds',
    'target_pace_sec_per_km', 'target_pace_tolerance_sec', 'structure', 'notes', 'race_name', 'race_priority', 'advice'];
  v_key text;
  wk jsonb;
  wo jsonb;
begin
  if jsonb_typeof(p_plan) <> 'object' or jsonb_typeof(p_weeks) <> 'array' then
    raise exception 'plan must be an object and weeks a list.' using errcode = 'MCPV1';
  end if;
  select k into v_key from jsonb_object_keys(p_plan) k where k <> all (c_plan_keys) order by k limit 1;
  if v_key is not null then
    raise exception 'The plan has no field "%".', v_key using errcode = 'MCPV1';
  end if;
  select k into v_key from jsonb_each(p_plan) e(k, v)
   where k in ('goal_distance_m', 'goal_time_seconds', 'days_per_week', 'vdot', 'current_5k_seconds')
     and jsonb_typeof(v) not in ('number', 'null')
   order by k limit 1;
  if v_key is not null then
    raise exception '% must be a number.', v_key using errcode = 'MCPV1';
  end if;
  if coalesce(p_plan->>'goal_event', '') not in ('distance_5k', 'distance_10k', 'distance_half', 'distance_full', 'custom') then
    raise exception 'goal_event must be distance_5k, distance_10k, distance_half, distance_full or custom.' using errcode = 'MCPV1';
  end if;
  if private.mcp_mentions_heart_rate(p_plan->>'name') or private.mcp_mentions_heart_rate(p_plan->>'notes') then
    raise exception 'The plan''s name and notes cannot mention heart rate.' using errcode = 'MCPV1';
  end if;
  if char_length(p_plan->>'name') > 120 or char_length(p_plan->>'notes') > 2000 then
    raise exception 'The name can be at most 120 characters and the notes 2000.' using errcode = 'MCPV1';
  end if;
  if jsonb_array_length(p_weeks) > 60 then
    raise exception 'A plan can have at most 60 weeks.' using errcode = 'MCPV1';
  end if;
  if (select count(distinct value->>'week_index') from jsonb_array_elements(p_weeks)) <> jsonb_array_length(p_weeks) then
    raise exception 'Every week needs its own week_index.' using errcode = 'MCPV1';
  end if;
  for wk in select value from jsonb_array_elements(p_weeks) loop
    if jsonb_typeof(wk) <> 'object' then
      raise exception 'Every week must be an object.' using errcode = 'MCPV1';
    end if;
    select k into v_key from jsonb_object_keys(wk) k where k <> all (c_week_keys) order by k limit 1;
    if v_key is not null then
      raise exception 'A week has no field "%".', v_key using errcode = 'MCPV1';
    end if;
    if coalesce(wk->>'week_index', '') !~ '^\d{1,2}$' then
      raise exception 'week_index must be a whole number from 0.' using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(coalesce(wk->'target_volume_m', 'null'::jsonb)) not in ('number', 'null') then
      raise exception 'target_volume_m must be a number of metres.' using errcode = 'MCPV1';
    end if;
    if wk->>'phase' is not null and wk->>'phase' not in ('base', 'build', 'peak', 'taper', 'race', 'graduation') then
      raise exception 'phase must be base, build, peak, taper, race or graduation.' using errcode = 'MCPV1';
    end if;
    if wk->>'advice' is not null and wk->>'advice' <> 'step_back' then
      raise exception 'advice can only be step_back.' using errcode = 'MCPV1';
    end if;
    if char_length(wk->>'notes') > 2000 then
      raise exception 'Week notes can be at most 2000 characters.' using errcode = 'MCPV1';
    end if;
    if private.mcp_mentions_heart_rate(wk->>'notes') then
      raise exception 'Week notes cannot set heart-rate targets.' using errcode = 'MCPV1';
    end if;
    for wo in select value from jsonb_array_elements(coalesce(wk->'workouts', '[]'::jsonb)) loop
      if jsonb_typeof(wo) <> 'object' then
        raise exception 'Every workout must be an object.' using errcode = 'MCPV1';
      end if;
      select k into v_key from jsonb_object_keys(wo) k where k <> all (c_workout_keys) order by k limit 1;
      if v_key is not null then
        raise exception 'A workout has no field "%"; heart-rate targets are not set from here.', v_key using errcode = 'MCPV1';
      end if;
      select k into v_key from jsonb_each(wo) e(k, v)
       where k like 'target\_%' and jsonb_typeof(v) not in ('number', 'null')
       order by k limit 1;
      if v_key is not null then
        raise exception '% must be a number.', v_key using errcode = 'MCPV1';
      end if;
      if jsonb_typeof(coalesce(wo->'structure', 'null'::jsonb)) not in ('object', 'null') then
        raise exception 'structure must be an object, or null.' using errcode = 'MCPV1';
      end if;
      if coalesce(wo->>'kind', '') not in ('easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'walk_run', 'race', 'rest') then
        raise exception 'kind must be one of easy, long, recovery, tempo, interval, marathon_pace, walk_run, race or rest.'
          using errcode = 'MCPV1';
      end if;
      if coalesce(wo->>'scheduled_date', '') !~ '^\d{4}-\d{2}-\d{2}$' then
        raise exception 'Every workout needs a scheduled_date, YYYY-MM-DD.' using errcode = 'MCPV1';
      end if;
      if wo->>'race_priority' is not null and wo->>'race_priority' not in ('A', 'B', 'C') then
        raise exception 'race_priority must be A, B or C.' using errcode = 'MCPV1';
      end if;
      if wo->>'advice' is not null and wo->>'advice' <> 'back_to_back' then
        raise exception 'A workout''s advice can only be back_to_back.' using errcode = 'MCPV1';
      end if;
      if char_length(wo->>'race_name') > 120 then
        raise exception 'A race name can be at most 120 characters.' using errcode = 'MCPV1';
      end if;
      if private.mcp_mentions_heart_rate(wo->>'notes') or private.mcp_mentions_heart_rate(wo->>'race_name')
         or private.mcp_mentions_heart_rate((wo->'structure')::text) then
        raise exception 'A workout''s notes, race name and steps cannot set heart-rate targets.' using errcode = 'MCPV1';
      end if;
    end loop;
  end loop;
end;
$$;

-- From 20261024_001_plan_workout_audit_notify.sql.
create or replace function stamp_plan_workout_audit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- private.recheck_workout_advice clearing a line that stopped being true is
  -- not an edit: whoever changed the other day is not this workout's editor.
  if pg_trigger_depth() > 1 and new.advice is distinct from old.advice then
    return new;
  end if;
  new.updated_by := auth.uid();
  new.updated_at := now();
  return new;
end;
$$;

-- From 20261024_001_plan_workout_audit_notify.sql.
create or replace function notify_plan_workout_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  plan_owner  uuid;
  the_plan_id uuid;
  editor      uuid := auth.uid();
begin
  -- private.recheck_workout_advice clearing a line that stopped being true is
  -- not an edit: whoever changed the other day is not this workout's editor.
  if pg_trigger_depth() > 1 and new.advice is distinct from old.advice then
    return new;
  end if;
  if editor is null then
    return new;
  end if;
  select tp.user_id, tp.id
    into plan_owner, the_plan_id
  from plan_weeks pw
  join training_plans tp on tp.id = pw.plan_id
  where pw.id = new.week_id;
  -- Only notify when someone other than the owner made the edit.
  if plan_owner is null or plan_owner = editor then
    return new;
  end if;
  insert into notifications (user_id, actor_id, kind, plan_id)
    values (plan_owner, editor, 'plan_update', the_plan_id);
  return new;
end;
$$;
