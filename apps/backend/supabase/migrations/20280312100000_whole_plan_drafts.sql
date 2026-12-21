-- A whole training plan, generated or written by a connected app, is graded
-- by the same SQL as a single change and stored as a draft that only the
-- runner starts, by tapping "Start plan" in the Threkir app (issue #1672 C3,
-- J3; decisions § 3115).
--
--   1. private.grade_whole_plan turns a create_training_plan payload into the
--      snapshot private.grade_plan_change (20280309100000) reads, grades it
--      with an empty `before`, and adds what the new plan ends: a plan it
--      replaces or trims is a `confirm`, an overlap it may not touch is a
--      `refused`.
--   2. create_training_plan grades every plan the app saves: a refused plan
--      (a week at 1.5x the four before it, an impossible workout) raises
--      PLNR1, and replacing or trimming a plan with p_confirmed false raises
--      PLNC1. Null, the default, is a build from before the argument, whose
--      overlap dialog already asked but cannot say so. A step-up week and `unknown` (too little history) are allowed
--      here: the app shows its own ramp check and estimated-pace notice.
--   3. mcp_draft_training_plan (the connector) stores a draft; it cannot
--      start one. mcp_discard_training_plan_draft drops it.
--   4. start_drafted_plan is the app's "Start plan": refused when the draft
--      expired, an overlapping plan changed since, or a fresh grade shows a
--      warning the draft did not; `confirm` and `unknown` need p_confirmed.
--      Replacing a plan from an active coach goes to the coach first
--      (notified as plan_ai_edit on that plan); the runner can still start it.
--      The plan it writes is recorded in private.app_drafted_plans, so the
--      connector's reads call its text the app's, not the runner's.
--
-- SQLSTATEs: MCPV1 / MCPN1 / MCPF1 / MCPL1 as 20280221110000; PLND1 a draft
-- that cannot be started (detail: expired, not_found, not_open,
-- plan_changed, regraded, needs_yes); PLNR1 refused; PLNC1 needs a yes.
--
-- Lock: two new tables and functions; create_training_plan gains an argument,
-- so the three-argument form is dropped and replaced in one transaction. No
-- existing table is altered (docs/backend/migration_locks.md).

-- ─────────────────────────── Table ───────────────────────────

create table public.training_plan_drafts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id text check (client_id is null or char_length(client_id) between 1 and 255),
  client_name text check (client_name is null or char_length(client_name) between 1 and 255),
  request_id text check (request_id is null or request_id ~ '^[A-Za-z0-9_-]{8,64}$'),
  plan jsonb not null check (jsonb_typeof(plan) = 'object'),
  weeks jsonb not null check (jsonb_typeof(weeks) = 'array'),
  overlap text not null check (overlap in ('refuse', 'replace', 'trim')),
  replaces jsonb not null default '[]'::jsonb check (jsonb_typeof(replaces) = 'array'),
  verdict text not null check (verdict in ('ok', 'confirm', 'unknown')),
  reasons jsonb not null default '[]'::jsonb check (jsonb_typeof(reasons) = 'array'),
  hidden_activities integer not null default 0 check (hidden_activities >= 0),
  fingerprint text not null check (fingerprint ~ '^[0-9a-f]{32}$'),
  status text not null default 'open' check (status in ('open', 'started', 'sent_to_coach', 'discarded')),
  plan_id uuid references public.training_plans (id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days',
  decided_at timestamptz,
  check ((status = 'open') = (decided_at is null))
);

comment on table public.training_plan_drafts is
  'A whole training plan a connected app drafted for the runner, graded, '
  'waiting for the runner to start it in the app (start_drafted_plan). '
  'Written only by the plan draft functions; the owner reads their own. '
  'Purged 30 days after it expires (purge_stale_training_plan_drafts).';

create index training_plan_drafts_user_created_idx on public.training_plan_drafts (user_id, created_at desc);
create index training_plan_drafts_expires_idx on public.training_plan_drafts (expires_at);
create unique index training_plan_drafts_user_request_idx on public.training_plan_drafts (user_id, request_id)
  where request_id is not null;
create index training_plan_drafts_plan_idx on public.training_plan_drafts (plan_id) where plan_id is not null;

alter table public.training_plan_drafts enable row level security;

create policy "training_plan_drafts: owner reads own"
  on public.training_plan_drafts for select to authenticated
  using ((select auth.uid()) = user_id);

revoke all on public.training_plan_drafts from public, anon, authenticated;
grant select on public.training_plan_drafts to authenticated;
grant select, insert, update, delete on public.training_plan_drafts to service_role;

-- Which plans a connected app wrote. Its own table because the draft is
-- purged within weeks and the plan is not.
create table private.app_drafted_plans (
  plan_id uuid primary key references public.training_plans (id) on delete cascade,
  created_at timestamptz not null default now()
);

alter table private.app_drafted_plans enable row level security;
revoke all on private.app_drafted_plans from public, anon, authenticated;

comment on table private.app_drafted_plans is
  'The training plans start_drafted_plan wrote from a connected app''s draft, '
  'so the connector''s reads do not present the app''s text as the runner''s. '
  'Kept while the plan exists.';

-- As 20280301100000, with 'connected_app'.
create or replace function private.plan_written_by(p_plan_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select case
             when exists (select 1 from private.app_drafted_plans a where a.plan_id = p.id) then 'connected_app'
             when p.assigned_by_coach_id <> p.user_id then 'coach'
             when p.source_author_id <> p.user_id then 'library'
             when t.user_id <> p.user_id and t.club_id is not null then 'club_template'
             when t.user_id <> p.user_id then 'library'
             else 'runner'
           end
      from public.training_plans p
      left join public.training_plans t on t.id = p.parent_template_id
     where p.id = p_plan_id), 'unknown');
$$;

revoke execute on function private.plan_written_by(uuid) from public, anon, authenticated;

-- As 20280213100000, except that a copy of a plan an app wrote stays marked.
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
        target_hr_min_bpm, target_hr_max_bpm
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
        case when v_carry_hr then workout_record.target_hr_max_bpm end
      );
    end loop;
  end loop;

  return new_plan_id;
end;
$$;

-- ─────────────────────────── Checking a payload ───────────────────────────

-- create_training_plan's shape rules, unchanged, so every writer of a whole
-- plan refuses the same things. Raises invalid_parameter_value.
create or replace function private.check_training_plan_payload(p_plan jsonb, p_weeks jsonb)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
  v_start date;
  v_end date;
  v_days integer;
  v_goal_distance numeric;
  wk jsonb;
  wo jsonb;
begin
  if p_plan is null or jsonb_typeof(p_plan) <> 'object' then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: plan must be an object';
  end if;
  v_start := (p_plan->>'start_date')::date;
  v_end := (p_plan->>'end_date')::date;
  v_days := (p_plan->>'days_per_week')::integer;
  v_goal_distance := (p_plan->>'goal_distance_m')::numeric;

  if btrim(coalesce(p_plan->>'name', '')) = '' then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: name is required';
  end if;
  if v_start is null or v_end is null or v_end < v_start then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: the plan needs a start date on or before its end date';
  end if;
  if v_days is null or v_days not between 2 and 7 then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: days per week must be between 2 and 7';
  end if;
  perform (p_plan->>'goal_event')::public.goal_event;
  if v_goal_distance is null or v_goal_distance <= 0 then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: goal distance must be positive';
  end if;
  if (p_plan->>'goal_time_seconds')::numeric <= 0 then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: goal time must be positive';
  end if;
  if (p_plan->>'current_5k_seconds')::numeric <= 0 then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: recent 5K time must be positive';
  end if;
  if p_weeks is null or jsonb_typeof(p_weeks) <> 'array' or jsonb_array_length(p_weeks) = 0 then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: the plan has no weeks';
  end if;
  for wk in select value from jsonb_array_elements(p_weeks) loop
    if jsonb_typeof(wk) <> 'object' or wk->>'week_index' is null then
      raise exception using errcode = 'invalid_parameter_value',
        message = 'create_training_plan: every week needs a week_index';
    end if;
    perform (wk->>'phase')::public.plan_phase;
    if wk ? 'workouts' and jsonb_typeof(wk->'workouts') <> 'array' then
      raise exception using errcode = 'invalid_parameter_value',
        message = 'create_training_plan: a week''s workouts must be a list';
    end if;
    for wo in select value from jsonb_array_elements(coalesce(wk->'workouts', '[]'::jsonb)) loop
      if jsonb_typeof(wo) <> 'object' or coalesce(wo->>'kind', '') = '' or wo->>'scheduled_date' is null then
        raise exception using errcode = 'invalid_parameter_value',
          message = 'create_training_plan: every workout needs a kind and a date';
      end if;
      perform (wo->>'kind')::public.workout_kind;
      if (wo->>'scheduled_date')::date not between v_start and v_end then
        raise exception using errcode = 'invalid_parameter_value',
          message = 'create_training_plan: every workout must fall between the plan''s start and end dates';
      end if;
    end loop;
  end loop;

  if v_days = 2 and (
    not exists (
      select 1 from jsonb_array_elements(p_weeks) d_wk,
                    jsonb_array_elements(coalesce(d_wk->'workouts', '[]'::jsonb)) d_wo
       where d_wo->>'kind' = 'walk_run')
    or exists (
      select 1 from jsonb_array_elements(p_weeks) d_wk,
                    jsonb_array_elements(coalesce(d_wk->'workouts', '[]'::jsonb)) d_wo
       where coalesce(d_wo->>'kind', '') not in ('walk_run', 'rest', 'race'))
  ) then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: only a walk-run plan may train two days a week; other plans need 3 to 7';
  end if;
end;
$$;

-- ─────────────────────────── Grading a whole plan ───────────────────────────

-- The payload as private.grade_plan_change's snapshot. Weeks and workouts
-- get stand-in ids: nothing is in a table yet.
create or replace function private.whole_plan_snapshot(p_plan jsonb, p_weeks jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'plan', jsonb_build_object('start_date', p_plan->>'start_date', 'end_date', p_plan->>'end_date'),
    'weeks', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', 'week:' || (wk->>'week_index'),
               'week_index', (wk->>'week_index')::integer,
               'phase', coalesce(wk->>'phase', 'base'),
               'target_volume_m', wk->'target_volume_m') order by (wk->>'week_index')::integer)
        from jsonb_array_elements(p_weeks) wk), '[]'::jsonb),
    'workouts', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', 'new:' || wn || ':' || n,
               'week_id', 'week:' || (wk->>'week_index'),
               'scheduled_date', wo->>'scheduled_date',
               'kind', wo->>'kind',
               'target_distance_m', wo->'target_distance_m',
               'target_duration_seconds', wo->'target_duration_seconds',
               'target_pace_sec_per_km', wo->'target_pace_sec_per_km',
               'target_pace_tolerance_sec', wo->'target_pace_tolerance_sec',
               'structure', coalesce(wo->'structure', 'null'::jsonb),
               'notes', wo->'notes',
               'race_name', wo->'race_name',
               'skipped_at', null,
               'done', false) order by wo->>'scheduled_date', wn, n)
        from jsonb_array_elements(p_weeks) with ordinality w(wk, wn)
        cross join lateral jsonb_array_elements(coalesce(wk->'workouts', '[]'::jsonb)) with ordinality x(wo, n)),
      '[]'::jsonb));
$$;

-- The runner's active plans the new window overlaps, and what the new plan
-- would do to each. Ordered, so it fingerprints the same way twice.
create or replace function private.whole_plan_overlaps(p_user uuid, p_start date, p_end date, p_overlap text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'plan_id', p.id,
           'name', p.name,
           'start_date', p.start_date,
           'end_date', p.end_date,
           'updated_at', p.updated_at,
           'action', p_overlap,
           'ends_on', case when p_overlap = 'trim' then p_start - 1 end,
           'coach', private.plan_change_coach(p_user, p.id) is not null) order by p.start_date, p.id), '[]'::jsonb)
    from public.training_plans p
   where p.user_id = p_user and p.status = 'active' and not p.is_template
     and daterange(p.start_date, p.end_date, '[]') && daterange(p_start, p_end, '[]');
$$;

-- Answers {verdict, reasons, replaces, hidden_activities, fingerprint}. The
-- fingerprint covers the overlapping plans, so a draft is refused at start
-- when one of them changed.
create or replace function private.grade_whole_plan(p_user uuid, p_plan jsonb, p_weeks jsonb, p_overlap text, p_today date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_start date := (p_plan->>'start_date')::date;
  v_end date := (p_plan->>'end_date')::date;
  v_recent jsonb := private.recent_run_volume(p_user, now());
  v_grade jsonb;
  v_overlaps jsonb := private.whole_plan_overlaps(p_user, v_start, v_end, p_overlap);
  v_reasons jsonb;
  v_extra jsonb := '[]'::jsonb;
  o jsonb;
begin
  v_grade := private.grade_plan_change('{}'::jsonb, private.whole_plan_snapshot(p_plan, p_weeks), v_recent, p_today);
  for o in select value from jsonb_array_elements(v_overlaps) loop
    if p_overlap = 'refuse' then
      v_extra := v_extra || jsonb_build_object('code', 'overlaps_plan', 'level', 'refused',
        'plan_id', o->'plan_id', 'name', o->'name', 'from', o->'start_date', 'to', o->'end_date');
    elsif p_overlap = 'trim' and (o->>'start_date')::date >= v_start then
      v_extra := v_extra || jsonb_build_object('code', 'trim_impossible', 'level', 'refused',
        'plan_id', o->'plan_id', 'name', o->'name', 'from', o->'start_date', 'to', o->'end_date');
    else
      v_extra := v_extra || jsonb_build_object(
        'code', case p_overlap when 'trim' then 'trims_plan' else 'replaces_plan' end, 'level', 'confirm',
        'plan_id', o->'plan_id', 'name', o->'name', 'from', o->'start_date', 'to', o->'end_date',
        'ends_on', o->'ends_on', 'coach', o->'coach');
    end if;
  end loop;
  -- A race week's distance is the race itself, not training load, so a
  -- 100-mile race week is not graded against the taper before it.
  select coalesce(jsonb_agg(x order by n), '[]'::jsonb) into v_reasons
    from jsonb_array_elements(v_grade -> 'reasons') with ordinality r(x, n)
   where not (x ->> 'code' in ('week_load_high', 'week_load_elevated')
              and exists (select 1 from jsonb_array_elements(p_weeks) wk
                           where (wk ->> 'week_index')::integer = (x ->> 'week')::integer - 1
                             and wk ->> 'phase' = 'race'));
  v_reasons := v_reasons || v_extra;
  return jsonb_build_object(
    'verdict', case
      when v_reasons @> '[{"level":"refused"}]'::jsonb then 'refused'
      when v_reasons @> '[{"level":"confirm"}]'::jsonb then 'confirm'
      when v_reasons @> '[{"level":"unknown"}]'::jsonb then 'unknown'
      else 'ok'
    end,
    'reasons', v_reasons,
    'replaces', (select coalesce(jsonb_agg(o2 - 'updated_at'), '[]'::jsonb)
                   from jsonb_array_elements(v_overlaps) o2
                  where p_overlap <> 'refuse'),
    'hidden_activities', coalesce((v_recent ->> 'hidden_activities')::integer, 0),
    'fingerprint', md5(v_overlaps::text));
end;
$$;

-- ─────────────────────────── Writing a plan ───────────────────────────

-- create_training_plan's write, for a payload already checked and graded.
-- Callers pass the user from auth.uid(), never from input.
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
        target_rpe_min, target_rpe_max, target_hr_min_bpm, target_hr_max_bpm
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
        (wo->>'target_hr_max_bpm')::numeric::int
      );
    end loop;
  end loop;

  return new_plan_id;
end;
$$;

-- ─────────────────────────── create_training_plan ───────────────────────────

drop function if exists public.create_training_plan(jsonb, jsonb, text);

create or replace function public.create_training_plan(
  p_plan jsonb,
  p_weeks jsonb,
  p_overlap text default 'refuse',
  p_confirmed boolean default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  v_grade jsonb;
begin
  if caller is null then
    raise exception 'create_training_plan: not authenticated';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'create_training_plan: overlap must be refuse, replace or trim';
  end if;
  perform private.check_training_plan_payload(p_plan, p_weeks);

  v_grade := private.grade_whole_plan(caller, p_plan, p_weeks, p_overlap, private.plan_change_today(caller));
  -- An overlap with `refuse` keeps its old error, which clients already read.
  if v_grade ->> 'verdict' = 'refused'
     and not (v_grade -> 'reasons') @> '[{"code":"overlaps_plan"}]'::jsonb
     and not (v_grade -> 'reasons') @> '[{"code":"trim_impossible"}]'::jsonb then
    raise exception using
      errcode = 'PLNR1',
      message = 'create_training_plan: this plan is past the safe limits',
      detail = (v_grade -> 'reasons')::text;
  end if;
  -- In the app, the runner's yes is for what the plan ends: the overlap
  -- dialog names those plans. Only an explicit false is a missing yes: a
  -- build from before p_confirmed showed the same dialog and sends nothing. A step-up week is shown by the app's own ramp
  -- check (plan_ramp.ts) and two hard days side by side are the generator's
  -- back-to-back weekend for an ultra; grade_training_plan lists both.
  if ((v_grade -> 'reasons') @> '[{"code":"replaces_plan"}]'::jsonb
      or (v_grade -> 'reasons') @> '[{"code":"trims_plan"}]'::jsonb)
     and p_confirmed is false then
    raise exception using
      errcode = 'PLNC1',
      message = 'create_training_plan: this plan needs the runner''s yes first',
      detail = (v_grade -> 'reasons')::text;
  end if;

  return private.insert_training_plan(caller, p_plan, p_weeks, p_overlap);
end;
$$;

-- What create_training_plan would say, for the app to show before saving.
create or replace function public.grade_training_plan(p_plan jsonb, p_weeks jsonb, p_overlap text default 'refuse')
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  v_grade jsonb;
begin
  if caller is null then
    raise exception 'grade_training_plan: not authenticated';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'create_training_plan: overlap must be refuse, replace or trim';
  end if;
  perform private.check_training_plan_payload(p_plan, p_weeks);
  v_grade := private.grade_whole_plan(caller, p_plan, p_weeks, p_overlap, private.plan_change_today(caller));
  return jsonb_build_object('verdict', v_grade -> 'verdict', 'reasons', v_grade -> 'reasons',
                            'replaces', v_grade -> 'replaces');
end;
$$;

-- ─────────────────────────── The connector's draft ───────────────────────────

-- What a connected app may put in a whole plan, on top of create_training_plan's
-- rules: no heart-rate target, a known kind and phase, a bounded size.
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
    'target_pace_sec_per_km', 'target_pace_tolerance_sec', 'structure', 'notes', 'race_name', 'race_priority'];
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
      if char_length(wo->>'race_name') > 120 then
        raise exception 'A race name can be at most 120 characters.' using errcode = 'MCPV1';
      end if;
      if private.mcp_mentions_heart_rate(wo->>'notes') then
        raise exception 'Workout notes cannot set heart-rate targets.' using errcode = 'MCPV1';
      end if;
    end loop;
  end loop;
end;
$$;

-- Each week's planned distance, as the grader counts it, for Claude to show.
create or replace function private.whole_plan_week_list(p_plan jsonb, p_weeks jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'week', l.week_index + 1, 'starts', l.starts, 'phase', l.phase,
           'planned_m', round(l.volume_m::numeric)) order by l.week_index), '[]'::jsonb)
    from private.plan_week_loads(private.whole_plan_snapshot(p_plan, p_weeks), 360) l;
$$;

-- What the connector is told about a stored draft.
create or replace function private.whole_plan_draft_reply(p_draft public.training_plan_drafts)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'draft_id', p_draft.id,
    'expires_at', p_draft.expires_at,
    'status', p_draft.status,
    'verdict', p_draft.verdict,
    'reasons', p_draft.reasons,
    'replaces', (select coalesce(jsonb_agg(r - 'plan_id'), '[]'::jsonb) from jsonb_array_elements(p_draft.replaces) r),
    'hidden_activities', p_draft.hidden_activities,
    'weeks', private.whole_plan_week_list(p_draft.plan, p_draft.weeks));
$$;

create or replace function public.mcp_draft_training_plan(
  p_plan jsonb,
  p_weeks jsonb,
  p_overlap text default 'refuse',
  p_request_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_drafts_a_day constant integer := 10;
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_allowed boolean;
  v_grade jsonb;
  v_message text;
  v_draft public.training_plan_drafts%rowtype;
begin
  if coalesce(p_request_id, '') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _.' using errcode = 'MCPV1';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception 'overlap must be refuse, replace or trim.' using errcode = 'MCPV1';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('mcp_draft_training_plan:' || v_uid || ':' || p_request_id, 0));
  select * into v_draft from public.training_plan_drafts d
   where d.user_id = v_uid and d.request_id = p_request_id;
  if found then
    if v_draft.plan is distinct from p_plan or v_draft.weeks is distinct from p_weeks
       or v_draft.overlap is distinct from p_overlap then
      raise exception 'This request_id was used for a different plan; send a new request_id.' using errcode = 'MCPV1';
    end if;
    return private.whole_plan_draft_reply(v_draft) || jsonb_build_object('repeated', true);
  end if;

  perform private.check_connector_plan(p_plan, p_weeks);
  begin
    perform private.check_training_plan_payload(p_plan, p_weeks);
  exception
    when invalid_parameter_value or invalid_datetime_format or datetime_field_overflow or invalid_text_representation then
      get stacked diagnostics v_message = message_text;
      raise exception '%', regexp_replace(v_message, '^create_training_plan: ', '') using errcode = 'MCPV1';
  end;
  if (p_plan->>'end_date')::date < v_today then
    raise exception 'The plan ends before today.' using errcode = 'MCPV1';
  end if;

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_whole_plan_draft_day', c_drafts_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Claude can draft at most % whole plans a day; try again tomorrow.', c_drafts_a_day
      using errcode = 'MCPL1';
  end if;

  v_grade := private.grade_whole_plan(v_uid, p_plan, p_weeks, p_overlap, v_today);

  if v_grade ->> 'verdict' <> 'refused' then
    update public.training_plan_drafts d
       set status = 'discarded', decided_at = now()
     where d.user_id = v_uid and d.status = 'open';
    insert into public.training_plan_drafts (user_id, client_id, client_name, request_id, plan, weeks, overlap,
                                             replaces, verdict, reasons, hidden_activities, fingerprint)
    values (v_uid, private.request_client_id(), private.oauth_client_name(private.request_client_id()), p_request_id,
            p_plan, p_weeks, p_overlap, v_grade -> 'replaces',
            v_grade ->> 'verdict', v_grade -> 'reasons', (v_grade ->> 'hidden_activities')::integer,
            v_grade ->> 'fingerprint')
    returning * into v_draft;
    return private.whole_plan_draft_reply(v_draft) || jsonb_build_object('repeated', false);
  end if;

  return jsonb_build_object(
    'draft_id', null, 'expires_at', null, 'verdict', 'refused', 'reasons', v_grade -> 'reasons',
    'replaces', (select coalesce(jsonb_agg(r - 'plan_id'), '[]'::jsonb) from jsonb_array_elements(v_grade -> 'replaces') r),
    'hidden_activities', v_grade -> 'hidden_activities',
    'weeks', private.whole_plan_week_list(p_plan, p_weeks), 'repeated', false);
end;
$$;

create or replace function public.mcp_discard_training_plan_draft(p_draft_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_training_write_gate();
  v_status text;
begin
  select d.status into v_status from public.training_plan_drafts d
   where d.id = p_draft_id and d.user_id = v_uid
     for update;
  if v_status is null then
    raise exception 'No plan draft of yours has that id.' using errcode = 'MCPN1';
  end if;
  if v_status = 'open' or v_status = 'sent_to_coach' then
    update public.training_plan_drafts d set status = 'discarded', decided_at = coalesce(d.decided_at, now())
     where d.id = p_draft_id;
    v_status := 'discarded';
  end if;
  return jsonb_build_object('draft_id', p_draft_id, 'status', v_status);
end;
$$;

-- ─────────────────────────── The app's "Start plan" ───────────────────────────

create or replace function public.start_drafted_plan(
  p_draft_id uuid,
  p_confirmed boolean default false,
  p_apply_without_coach boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_draft public.training_plan_drafts%rowtype;
  v_grade jsonb;
  v_new jsonb;
  v_plan_id uuid;
  r jsonb;
begin
  -- The connector's role holds no EXECUTE here; a token from any connected
  -- app is refused as well, so only the runner in the app starts a plan.
  if v_uid is null or coalesce(auth.role(), '') <> 'authenticated'
     or private.request_client_id() is not null then
    raise exception 'start_drafted_plan: only the runner can start a plan, in the app'
      using errcode = 'insufficient_privilege';
  end if;

  select * into v_draft from public.training_plan_drafts d
   where d.id = p_draft_id and d.user_id = v_uid
     for update;
  if not found then
    raise exception using errcode = 'PLND1', message = 'start_drafted_plan: no plan draft of yours has that id',
      detail = 'not_found';
  end if;
  if v_draft.status = 'started' then
    return jsonb_build_object('outcome', 'started', 'plan_id', v_draft.plan_id, 'replaced', v_draft.replaces,
                              'repeated', true);
  end if;
  if v_draft.status = 'discarded' then
    raise exception using errcode = 'PLND1', message = 'start_drafted_plan: this draft was discarded',
      detail = 'not_open';
  end if;
  if v_draft.expires_at <= now() then
    raise exception using errcode = 'PLND1', message = 'start_drafted_plan: this draft has expired',
      detail = 'expired';
  end if;
  if v_draft.status = 'sent_to_coach' and not coalesce(p_apply_without_coach, false) then
    return jsonb_build_object('outcome', 'sent_to_coach', 'plan_id', null, 'replaced', v_draft.replaces,
                              'repeated', true);
  end if;

  perform 1 from public.training_plans p
   where p.user_id = v_uid and p.status = 'active'
   order by p.id
     for update;
  v_grade := private.grade_whole_plan(v_uid, v_draft.plan, v_draft.weeks, v_draft.overlap,
                                      private.plan_change_today(v_uid));
  if v_grade ->> 'fingerprint' <> v_draft.fingerprint then
    raise exception using errcode = 'PLND1',
      message = 'start_drafted_plan: one of your plans changed since this was drafted',
      detail = 'plan_changed';
  end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_new
    from jsonb_array_elements(v_grade -> 'reasons') x
   where x ->> 'level' <> 'unknown' and not v_draft.reasons @> jsonb_build_array(x);
  if v_grade ->> 'verdict' = 'refused' or jsonb_array_length(v_new) > 0 then
    raise exception using errcode = 'PLND1',
      message = 'start_drafted_plan: graded again, this plan now has a warning it was drafted without',
      detail = 'regraded', hint = (v_grade -> 'reasons')::text;
  end if;
  if v_grade ->> 'verdict' in ('confirm', 'unknown') and not coalesce(p_confirmed, false) then
    raise exception using errcode = 'PLND1',
      message = 'start_drafted_plan: show the runner the warnings and ask for a yes first',
      detail = 'needs_yes', hint = (v_grade -> 'reasons')::text;
  end if;

  if not coalesce(p_apply_without_coach, false)
     and exists (select 1 from jsonb_array_elements(v_grade -> 'replaces') x where x -> 'coach' = 'true'::jsonb) then
    update public.training_plan_drafts d set status = 'sent_to_coach', decided_at = now() where d.id = v_draft.id;
    for r in select value from jsonb_array_elements(v_grade -> 'replaces') where value -> 'coach' = 'true'::jsonb loop
      perform private.notify_coach_of_ai_plan_edit((r ->> 'plan_id')::uuid);
    end loop;
    return jsonb_build_object('outcome', 'sent_to_coach', 'plan_id', null, 'replaced', v_grade -> 'replaces',
                              'repeated', false);
  end if;

  for r in select value from jsonb_array_elements(v_grade -> 'replaces') where value -> 'coach' = 'true'::jsonb loop
    perform private.notify_coach_of_ai_plan_edit((r ->> 'plan_id')::uuid);
  end loop;
  v_plan_id := private.insert_training_plan(v_uid, v_draft.plan, v_draft.weeks, v_draft.overlap);
  insert into private.app_drafted_plans (plan_id) values (v_plan_id);
  update public.training_plan_drafts d
     set status = 'started', decided_at = now(), plan_id = v_plan_id
   where d.id = v_draft.id;
  return jsonb_build_object('outcome', 'started', 'plan_id', v_plan_id, 'replaced', v_grade -> 'replaces',
                            'repeated', false);
end;
$$;

create or replace function public.discard_training_plan_draft(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.training_plan_drafts d
     set status = 'discarded', decided_at = coalesce(d.decided_at, now())
   where d.id = p_draft_id and d.user_id = auth.uid() and d.status in ('open', 'sent_to_coach');
end;
$$;

create or replace function public.purge_stale_training_plan_drafts()
returns integer
language sql
security definer
set search_path = ''
as $$
  with gone as (
    delete from public.training_plan_drafts d
     where d.expires_at < now() - interval '30 days'
    returning 1)
  select count(*)::integer from gone;
$$;

select cron.schedule(
  'purge-stale-training-plan-drafts',
  '35 4 * * *',
  $$select public.purge_stale_training_plan_drafts()$$
);

-- ─────────────────────────── Grants ───────────────────────────

revoke execute on function private.check_training_plan_payload(jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.whole_plan_snapshot(jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.whole_plan_overlaps(uuid, date, date, text) from public, anon, authenticated;
revoke execute on function private.grade_whole_plan(uuid, jsonb, jsonb, text, date) from public, anon, authenticated;
revoke execute on function private.insert_training_plan(uuid, jsonb, jsonb, text) from public, anon, authenticated;
revoke execute on function private.check_connector_plan(jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.whole_plan_week_list(jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.whole_plan_draft_reply(public.training_plan_drafts) from public, anon, authenticated;

revoke execute on function public.create_training_plan(jsonb, jsonb, text, boolean) from public, anon;
revoke execute on function public.grade_training_plan(jsonb, jsonb, text) from public, anon;
revoke execute on function public.start_drafted_plan(uuid, boolean, boolean) from public, anon;
revoke execute on function public.discard_training_plan_draft(uuid) from public, anon;
revoke execute on function public.mcp_draft_training_plan(jsonb, jsonb, text, text) from public, anon, authenticated;
revoke execute on function public.mcp_discard_training_plan_draft(uuid) from public, anon, authenticated;
revoke execute on function public.purge_stale_training_plan_drafts() from public, anon, authenticated;

grant execute on function public.create_training_plan(jsonb, jsonb, text, boolean) to authenticated, service_role;
grant execute on function public.grade_training_plan(jsonb, jsonb, text) to authenticated, service_role;
grant execute on function public.start_drafted_plan(uuid, boolean, boolean) to authenticated;
grant execute on function public.discard_training_plan_draft(uuid) to authenticated, service_role;
grant execute on function public.mcp_draft_training_plan(jsonb, jsonb, text, text) to mcp_connector, service_role;
grant execute on function public.mcp_discard_training_plan_draft(uuid) to mcp_connector, service_role;
grant execute on function public.purge_stale_training_plan_drafts() to service_role;
