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
-- 1. Shift dates keeps a layoff on the plan row, whichever source it came from.
--    The clients move the return to the new start's first session.
-- 2. An ended plan made active again has no new start. While its return week is
--    still ahead or under way nothing changes. Once that week has gone by, the
--    pause is stored as ending now and the days from today are eased.
-- 3. A restart writes the layoff onto the new plan.
-- 4. A layoff is spent, and eases nothing more, once the runner has been
--    running again at any time since it ended (private.running_again) or its
--    eased week has been run (private.return_week_run).
-- 5. Once only: when the plan is started over, what a pause_return ease wrote
--    is put back where nobody has changed it since, and the occurrence key is
--    freed. A workout that was changed belongs to whoever changed it: it is
--    left alone and remembered in private.pause_eased_workouts, and no ease
--    for the same layoff touches it again, whichever app asks. A restart
--    copies the plan by the same rule.
-- 6. revert_plan_adjustment locks the plan before the adjustment, the order
--    apply_plan_adjustment and the trigger here use; the other way round
--    deadlocks with a shift. It also leaves a workout whose steps or time were
--    added since, as 5 does.
--
-- Clients ask plan_return_state for 4 and 5, so the rule has one copy and
-- reads every run the account has, not the few a screen loaded.
--
-- Locks: functions, comments, one empty table (its foreign key locks
-- plan_workouts for a moment) and one trigger on plan_adjustments, under a
-- lock_timeout. No row is rewritten.

set local lock_timeout = '5s';

create table private.pause_eased_workouts (
  workout_id uuid primary key references public.plan_workouts(id) on delete cascade,
  eased_at timestamptz not null default now()
);

comment on table private.pause_eased_workouts is
  'Workouts a pause_return ease changed that a start over could not put back. No later ease for the same layoff changes them.';

alter table private.pause_eased_workouts enable row level security;
revoke all on private.pause_eased_workouts from public, anon, authenticated;

-- The pauses the plan knows of: the one it was last resumed from, and the
-- break its runner kept it through.
create function private.plan_pauses(p_plan public.training_plans)
returns table (started_at timestamptz, ended_at timestamptz, days integer)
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
  select w.a, w.b, private.athlete_local_date(v_tz, w.b) - private.athlete_local_date(v_tz, w.a)
  from (values
    (p_plan.last_pause_started_at, p_plan.last_pause_ended_at),
    (v_from, v_until)
  ) as w(a, b)
  where w.a is not null and w.b is not null;
end;
$$;

revoke execute on function private.plan_pauses(public.training_plans) from public, anon, authenticated;

create function private.plan_layoff(p_plan public.training_plans)
returns table (started_at timestamptz, ended_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select p.started_at, p.ended_at
  from private.plan_pauses(p_plan) p
  where p.days >= 28
  order by p.ended_at desc
  limit 1;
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
begin
  select us.prefs ->> 'time_zone' into v_tz
  from public.user_settings us
  where us.user_id = p_user_id;
  v_today := private.athlete_local_date(v_tz, now());

  return exists (
    select 1
    from (
      select d.day, lead(d.day, 3) over (order by d.day) as fourth
      from (
        select distinct private.athlete_local_date(v_tz, r.started_at) as day
        from public.runs r
        where r.user_id = p_user_id
          and coalesce(r.activity_type, 'run') in ('run', 'stroller')
          and r.started_at >= p_since - interval '1 day'
      ) d
      where d.day >= private.athlete_local_date(v_tz, p_since) and d.day < v_today
    ) w
    where w.fourth <= w.day + 27 and w.day <= v_today - 7
  );
end;
$$;

comment on function private.running_again(uuid, timestamptz) is
  'Whether, at any time since p_since, the runner ran on four or more days within 28, the first a week ago or more. Today does not count.';

revoke execute on function private.running_again(uuid, timestamptz) from public, anon, authenticated;

create function private.return_week_run(p_plan_id uuid, p_since timestamptz)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tz text;
begin
  select us.prefs ->> 'time_zone' into v_tz
  from public.training_plans tp
  join public.user_settings us on us.user_id = tp.user_id
  where tp.id = p_plan_id;

  return exists (
    select 1
    from public.plan_adjustments pa
    cross join lateral jsonb_array_elements(pa.changes) e
    join public.plan_workouts wo on wo.id = (e.value ->> 'workout_id')::uuid
    where pa.plan_id = p_plan_id
      and pa.trigger = 'pause_return'
      and pa.reverted_at is null
      and pa.created_at >= p_since
    group by pa.id
    having 2 * count(*) filter (where wo.completed_run_id is not null or wo.manually_completed) >= count(*)
       and bool_and(wo.completed_run_id is not null or wo.manually_completed
                    or wo.scheduled_date < private.athlete_local_date(v_tz, now()))
  );
end;
$$;

comment on function private.return_week_run(uuid, timestamptz) is
  'Whether a week eased since p_since is behind the runner with at least half of its eased workouts done.';

revoke execute on function private.return_week_run(uuid, timestamptz) from public, anon, authenticated;

create function private.layoff_spent(p_plan public.training_plans, p_since timestamptz)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.running_again(p_plan.user_id, p_since) or private.return_week_run(p_plan.id, p_since);
$$;

revoke execute on function private.layoff_spent(public.training_plans, timestamptz) from public, anon, authenticated;

-- The workouts an ease has changed since the plan's newest pause began, but
-- for those a start over put back.
create function private.already_eased(p_plan public.training_plans)
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  with since as (
    select coalesce(max(p.started_at), '-infinity') as at from private.plan_pauses(p_plan) p
  )
  select coalesce(array_agg(distinct x.id), '{}')
  from (
    select (e.value ->> 'workout_id')::uuid as id
    from since, public.plan_adjustments pa, jsonb_array_elements(pa.changes) e
    where pa.plan_id = p_plan.id
      and pa.trigger = 'pause_return'
      and pa.occurrence_key not like 'pause\_return:started\_over:%'
      and pa.created_at >= since.at
    union all
    select k.workout_id
    from since, private.pause_eased_workouts k
    join public.plan_workouts wo on wo.id = k.workout_id
    join public.plan_weeks w on w.id = wo.week_id
    where w.plan_id = p_plan.id and k.eased_at >= since.at
  ) x;
$$;

revoke execute on function private.already_eased(public.training_plans) from public, anon, authenticated;

create function public.plan_return_state(p_plan_id uuid)
returns table (spent boolean, eased_workout_ids uuid[])
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_plan public.training_plans%rowtype;
  v_tz text;
begin
  select * into v_plan from public.training_plans tp
  where tp.id = p_plan_id and tp.user_id = auth.uid();
  if not found then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'plan_return_state: not the plan owner';
  end if;
  select us.prefs ->> 'time_zone' into v_tz
  from public.user_settings us
  where us.user_id = v_plan.user_id;

  return query select
    coalesce(
      v_plan.start_date >= private.athlete_local_date(v_tz, v_plan.last_pause_ended_at)
        - case when v_tz is null then 1 else 0 end
      and private.athlete_local_date(v_tz, v_plan.last_pause_ended_at)
        - private.athlete_local_date(v_tz, v_plan.last_pause_started_at) >= 28
      and private.layoff_spent(v_plan, v_plan.last_pause_ended_at), false),
    private.already_eased(v_plan);
end;
$$;

comment on function public.plan_return_state(uuid) is
  'For the runner''s own plan: whether the layoff it was started over after is spent, and the workouts already eased for it.';

revoke execute on function public.plan_return_state(uuid) from public, anon;
grant execute on function public.plan_return_state(uuid) to authenticated;

-- An app that does not ask plan_return_state would ease them again.
create function private.refuse_second_pause_ease()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.training_plans%rowtype;
  v_eased uuid[];
begin
  select * into v_plan from public.training_plans tp where tp.id = new.plan_id;
  v_eased := private.already_eased(v_plan);
  if exists (
    select 1 from jsonb_array_elements(new.changes) e
    where (e.value ->> 'workout_id')::uuid = any (v_eased)
  ) then
    raise exception using errcode = 'PADJ3', message = 'stale';
  end if;
  return new;
end;
$$;

revoke execute on function private.refuse_second_pause_ease() from public, anon, authenticated;

create trigger plan_adjustments_refuse_second_pause_ease
  before insert on public.plan_adjustments
  for each row when (new.trigger = 'pause_return')
  execute function private.refuse_second_pause_ease();

-- A workout as it was before any pause_return ease still standing on it. The
-- ease wrote the distance and cleared the steps and the time, so all three
-- must still read that way: anything else was changed since, and is not ours
-- to replace. The day is not compared, since a shift moves it.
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
    exit when p_workout.kind::text is distinct from ch -> 'after' ->> 'kind'
      or p_workout.target_distance_m is distinct from
         round((ch -> 'after' ->> 'target_distance_m')::numeric, 2)
      or p_workout.target_duration_seconds is not null
      or p_workout.structure is not null;
    p_workout.target_distance_m := round((ch -> 'before' ->> 'target_distance_m')::numeric, 2);
    p_workout.target_duration_seconds := (ch -> 'restore' ->> 'target_duration_seconds')::integer;
    p_workout.structure := private.savable_workout_structure(
      nullif(ch -> 'restore' -> 'structure', 'null'::jsonb));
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
  v_kept jsonb;
  v_reopened boolean := new.status = 'active' and old.status not in ('active', 'paused');
  v_past_pause boolean := false;
  v_past_kept boolean := false;
  v_layoff record;
  v_spent boolean;
  v_return date;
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

  if not v_reopened and new.start_date is not distinct from old.start_date then
    return new;
  end if;

  select us.prefs ->> 'time_zone', us.prefs -> 'plan_break_dismissed'
    into v_tz, v_kept
  from public.user_settings us
  where us.user_id = new.user_id;

  if new.start_date is distinct from old.start_date then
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

  select l.started_at, l.ended_at into v_layoff from private.plan_layoff(new) l;
  v_spent := v_layoff.started_at is null or private.layoff_spent(new, v_layoff.ended_at);

  if v_past_pause or v_past_kept then
    perform private.put_back_pause_eases(new.id);
    if v_past_pause or new.last_pause_ended_at is null then
      new.last_pause_started_at := case when not v_spent then v_layoff.started_at end;
      new.last_pause_ended_at := case when not v_spent then v_layoff.ended_at end;
    end if;
    return new;
  end if;

  v_return := private.athlete_local_date(v_tz, v_layoff.ended_at);
  if new.start_date >= v_return then
    select min(wo.scheduled_date) into v_return
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    where w.plan_id = new.id and wo.kind <> 'rest' and wo.scheduled_date >= new.start_date;
  end if;
  if private.athlete_local_date(v_tz, now()) <= v_return + 6 then
    return new;
  end if;
  new.last_pause_started_at := case when not v_spent then v_layoff.started_at end;
  new.last_pause_ended_at := case when not v_spent then now() end;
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

-- From 20280806200000: the plan is locked first, and a workout given steps or
-- a time since is left alone. A session that brought its own steps is matched
-- as before.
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
          e.value ? 'structure_from' as carried,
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
             or (wo.target_duration_seconds is null and wo.structure is null))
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
