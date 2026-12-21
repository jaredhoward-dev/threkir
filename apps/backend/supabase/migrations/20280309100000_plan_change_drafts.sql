-- A connected app changes a training plan by draft, check, save and undo
-- (issue #1672 C4, C8, G4, G5, J2, J3, J4; decisions § 3113).
--
--   1. mcp_draft_plan_change works the change out against the plan as it is,
--      grades it, tries it inside a rolled-back subtransaction, and stores a
--      draft: the operations, each touched row before and after, the grade
--      with its reasons, and a fingerprint of the plan's dates and the
--      touched rows. Nothing in the plan moves. A refused change is answered,
--      not stored. A new draft discards the runner's other open drafts for
--      that plan, so an older one cannot be saved by mistake.
--   2. private.grade_plan_change is the one grader. It takes two plan
--      snapshots and the runner's recent volume and touches no table, so a
--      whole new plan is graded by passing an empty `before`.
--   3. mcp_save_plan_change works the same operations out again and refuses
--      when the draft expired, was used, is not the caller's, the fingerprint
--      moved, or a warning the runner was not shown has appeared. `confirm`
--      and `unknown` need p_confirmed.
--   4. plan_changes keeps every saved change: who made it, before and after.
--      Undo puts the rows back, and refuses when one has changed since.
--   5. Nothing Claude is shown comes from the raw rows: every reply goes
--      through private.plan_change_view, which follows mcp_plan_workouts
--      (20280301100000, decisions § 3105). A note that mentions heart rate is
--      withheld whole, and replacing or clearing one needs the runner's yes.
--      A retried save answers what the first one did, with repeated true.
--
-- ── The limits ───────────────────────────────────────────────────────────
--
-- They are the app's: the ACWR bands of coach_load.ts (0.8 / 1.3 / 1.5), the
-- four-week base and three active weeks of plan_ramp.ts, the week volume,
-- hard kinds and adjacent-day rule of plan_edit/apply.ts. The shared cases in
-- fixtures/plan_change_grade_cases.json hold both sides together
-- (plan_change_grade_vectors_test.sql is generated from them by
-- apps/web/src/lib/training/plan_change_grade.test.ts). Where this is
-- stricter than the app:
--
--   * weeks already over count as what the runner ran, not what the plan
--     asked for, so a runner back from two weeks off is graded on that;
--   * a week already over a band cannot be made bigger;
--   * a hard session done yesterday counts as the neighbour of one today;
--   * a session set by time, or whose steps add up to more than its target,
--     counts at the runner's recent pace (6:00 /km with none), so neither is
--     a way around the week's limit.
--
-- The base counts every source, the ones the connector withholds included. No
-- reason carries the base or a ratio: the ratio next to the planned week
-- would give the hidden distance away. Only their count is answered.
--
-- ── A coach's plan ───────────────────────────────────────────────────────
--
-- Saving a change to a plan an active coach assigned sends it through
-- propose_plan_change, so private.apply_plan_edit_changes decides what a
-- coach can be sent, and the coach is notified as from the app. The runner
-- can still apply it themselves (p_apply_without_coach); the coach is then
-- told through private.notify_coach_of_ai_plan_edit.
--
-- mcp_move_planned_workout is dropped: a move is one draft operation, and a
-- second path would skip the check.
--
-- SQLSTATEs as 20280221110000: MCPV1 invalid, MCPN1 not the caller's, MCPF1
-- off or the session gone, MCPL1 the daily cap.
--
-- Lock: two new tables and functions; no existing table is altered
-- (docs/backend/migration_locks.md).

drop function if exists public.mcp_move_planned_workout(uuid, date);

-- ─────────────────────────── Tables ───────────────────────────

create table public.plan_change_drafts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  plan_id uuid not null references public.training_plans (id) on delete cascade,
  client_id text check (client_id is null or char_length(client_id) between 1 and 255),
  operations jsonb not null check (jsonb_typeof(operations) = 'array'),
  changes jsonb not null check (jsonb_typeof(changes) = 'array'),
  verdict text not null check (verdict in ('ok', 'confirm', 'unknown')),
  reasons jsonb not null default '[]'::jsonb check (jsonb_typeof(reasons) = 'array'),
  fingerprint text not null check (fingerprint ~ '^[0-9a-f]{32}$'),
  status text not null default 'open' check (status in ('open', 'saved', 'sent_to_coach', 'discarded')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours',
  decided_at timestamptz,
  check ((status = 'open') = (decided_at is null))
);

comment on table public.plan_change_drafts is
  'A plan change a connected app proposed and the runner has not saved yet: '
  'the operations, the touched rows before and after, the grade, and a '
  'fingerprint. Written only by the plan change functions; the owner reads '
  'their own. Purged 7 days after it expires (purge_stale_plan_change_drafts).';

create index plan_change_drafts_user_created_idx on public.plan_change_drafts (user_id, created_at desc);
create index plan_change_drafts_plan_idx on public.plan_change_drafts (plan_id);
create index plan_change_drafts_expires_idx on public.plan_change_drafts (expires_at);

-- `id` is the draft's id, so a change keeps one name from draft to undo.
create table public.plan_changes (
  id uuid primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  plan_id uuid not null references public.training_plans (id) on delete cascade,
  client_id text check (client_id is null or char_length(client_id) between 1 and 255),
  client_name text check (client_name is null or char_length(client_name) between 1 and 255),
  changes jsonb not null check (jsonb_typeof(changes) = 'array'),
  verdict text not null check (verdict in ('ok', 'confirm', 'unknown')),
  reasons jsonb not null default '[]'::jsonb check (jsonb_typeof(reasons) = 'array'),
  created_at timestamptz not null default now(),
  undone_at timestamptz
);

comment on table public.plan_changes is
  'Every plan change a connected app saved: which app, each row before and '
  'after, the grade it was saved with, and when it was undone. Written only '
  'by the plan change functions; the owner reads their own. Kept as long as '
  'the plan.';

create index plan_changes_user_created_idx on public.plan_changes (user_id, created_at desc);
create index plan_changes_plan_created_idx on public.plan_changes (plan_id, created_at desc);

alter table public.plan_change_drafts enable row level security;
alter table public.plan_changes enable row level security;

create policy "plan_change_drafts: owner reads own"
  on public.plan_change_drafts for select to authenticated
  using ((select auth.uid()) = user_id);
create policy "plan_changes: owner reads own"
  on public.plan_changes for select to authenticated
  using ((select auth.uid()) = user_id);

revoke all on public.plan_change_drafts from public, anon, authenticated;
revoke all on public.plan_changes from public, anon, authenticated;
grant select on public.plan_change_drafts to authenticated;
grant select on public.plan_changes to authenticated;
grant select, insert, update, delete on public.plan_change_drafts to service_role;
grant select, insert, update, delete on public.plan_changes to service_role;

-- ─────────────────────────── The grader ───────────────────────────

-- injuryRiskBand (coach_load.ts).
create or replace function private.load_band(p_acute double precision, p_chronic double precision)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_chronic is null or p_chronic <= 0 then 'insufficient'
    when coalesce(p_acute, 0) / p_chronic < 0.8 then 'low'
    when coalesce(p_acute, 0) / p_chronic < 1.3 then 'optimal'
    when coalesce(p_acute, 0) / p_chronic < 1.5 then 'elevated'
    else 'high'
  end;
$$;

create or replace function private.load_band_rank(p_band text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case p_band when 'high' then 2 when 'elevated' then 1 else 0 end;
$$;

create or replace function private.json_positive(p jsonb)
returns double precision
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p) = 'number' and (p #>> '{}')::numeric > 0
              then least((p #>> '{}')::numeric, 1e9)::double precision end;
$$;

-- Metres a step list asks for, as the recorder runs it: a step counts its
-- distance when it names one, else its time, and a recovery sits between reps
-- (executedSteps, workout_summary.ts).
create or replace function private.workout_structure_metres(p_structure jsonb, p_sec_per_km double precision)
returns double precision
language sql
immutable
set search_path = ''
as $$
  with step(metres, seconds, times) as (
    select private.json_positive(p_structure -> k -> 'distance_m'),
           private.json_positive(p_structure -> k -> 'duration_s'), 1::double precision
      from unnest(array['warmup', 'steady', 'cooldown']) k
    union all
    select private.json_positive(p_structure -> 'repeats' -> 'distance_m'),
           private.json_positive(p_structure -> 'repeats' -> 'duration_s'),
           floor(coalesce(private.json_positive(p_structure -> 'repeats' -> 'count'), 0))
    union all
    select private.json_positive(p_structure -> 'repeats' -> 'recovery_distance_m'),
           private.json_positive(p_structure -> 'repeats' -> 'recovery_duration_s'),
           greatest(floor(coalesce(private.json_positive(p_structure -> 'repeats' -> 'count'), 0)) - 1, 0)
  )
  select coalesce(sum(times * coalesce(metres, seconds / p_sec_per_km * 1000, 0)), 0) from step;
$$;

-- Each week's planned load. `volume_m` is plannedWeekVolumeM (apply.ts): the
-- distances of its sessions that are neither rest nor skipped, or its target
-- volume when none has a distance. `full_m` also counts sessions set by time
-- and steps that add up to more than the target.
create or replace function private.plan_week_loads(p_snapshot jsonb, p_sec_per_km double precision)
returns table (week_index integer, phase text, starts date, ends date, volume_m double precision, full_m double precision)
language sql
immutable
set search_path = ''
as $$
  select (w ->> 'week_index')::integer,
         w ->> 'phase',
         (p_snapshot #>> '{plan,start_date}')::date + (w ->> 'week_index')::integer * 7,
         (p_snapshot #>> '{plan,start_date}')::date + (w ->> 'week_index')::integer * 7 + 6,
         coalesce(s.metres, (w ->> 'target_volume_m')::double precision, 0),
         coalesce(s.full_metres, (w ->> 'target_volume_m')::double precision, 0)
    from jsonb_array_elements(coalesce(p_snapshot -> 'weeks', '[]'::jsonb)) w
    cross join lateral (
      select sum(d.metres) as metres,
             sum(greatest(coalesce(d.metres, d.seconds / p_sec_per_km * 1000), d.steps)) as full_metres
        from jsonb_array_elements(coalesce(p_snapshot -> 'workouts', '[]'::jsonb)) wo
        cross join lateral (
          select (wo ->> 'target_distance_m')::double precision as metres,
                 (wo ->> 'target_duration_seconds')::double precision as seconds,
                 nullif(private.workout_structure_metres(wo -> 'structure', p_sec_per_km), 0) as steps
        ) d
       where wo ->> 'week_id' = w ->> 'id'
         and wo ->> 'kind' <> 'rest'
         and wo ->> 'skipped_at' is null
    ) s;
$$;

create or replace function private.recent_volume_usable(p_recent jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce((p_recent ->> 'active_weeks')::integer, 0) >= 3
     and coalesce((p_recent ->> 'weekly_m')::double precision, 0) > 0;
$$;

-- openWeekBands (apply.ts): each week with a day left, against the mean of
-- the four weeks before it. A week already over, or before the plan, counts
-- as the runner's recent weekly volume, when there is enough of it.
create or replace function private.plan_open_week_bands(p_snapshot jsonb, p_recent jsonb, p_today date)
returns table (week_index integer, phase text, starts date, volume_m double precision, full_m double precision,
               band text, full_band text)
language sql
immutable
set search_path = ''
as $$
  with loads as materialized (
    select * from private.plan_week_loads(
      p_snapshot, coalesce((p_recent ->> 'sec_per_km')::double precision, 360))
  ), recent as (
    select private.recent_volume_usable(p_recent) as usable,
           (p_recent ->> 'weekly_m')::double precision as weekly_m
  )
  select w.week_index, w.phase, w.starts, w.volume_m, w.full_m,
         private.load_band(w.volume_m, base.volume_m), private.load_band(w.full_m, base.full_m)
    from loads w
    cross join recent r
    cross join lateral (
      select sum(case when p.ends >= p_today then p.volume_m else r.weekly_m end) / nullif(count(*), 0) as volume_m,
             sum(case when p.ends >= p_today then p.full_m else r.weekly_m end) / nullif(count(*), 0) as full_m
        from generate_series(1, 4) k
        left join loads p on p.week_index = w.week_index - k
       where p.ends >= p_today
          or (r.usable and (p.ends < p_today or w.week_index - k < 0))
    ) base
   where w.ends >= p_today;
$$;

-- What no plan may ask for, whatever the runner's history. Null when fine.
create or replace function private.plan_workout_error(p_workout jsonb)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  v_distance numeric := (p_workout ->> 'target_distance_m')::numeric;
  v_duration numeric := (p_workout ->> 'target_duration_seconds')::numeric;
  v_pace numeric := (p_workout ->> 'target_pace_sec_per_km')::numeric;
  v_tolerance numeric := (p_workout ->> 'target_pace_tolerance_sec')::numeric;
  v_steps text;
begin
  if v_distance <= 0 or v_distance > 300000 then
    return 'A planned distance must be more than 0 and at most 300 km, in metres.';
  end if;
  if v_duration <= 0 or v_duration > 172800 then
    return 'A planned duration must be more than 0 and at most 48 hours, in seconds.';
  end if;
  if v_pace < 120 or v_pace > 1800 then
    return 'A planned pace must be between 120 and 1800 seconds per km.';
  end if;
  if v_tolerance < 0 or v_tolerance > 300 then
    return 'A pace tolerance must be between 0 and 300 seconds per km.';
  end if;
  if v_distance > 0 and (v_duration * 1000 / v_distance < 120 or v_duration * 1000 / v_distance > 3600) then
    return 'The distance and the duration do not fit each other; check the units (metres and seconds).';
  end if;
  if char_length(p_workout ->> 'notes') > 2000 then
    return 'Notes can be at most 2000 characters.';
  end if;
  if jsonb_typeof(p_workout -> 'structure') <> 'null' then
    v_steps := private.workout_structure_error(p_workout -> 'structure');
    if v_steps is not null then
      return 'The steps are not valid: ' || v_steps;
    end if;
  end if;
  return null;
end;
$$;

-- Hard sessions on the same or adjacent days (hardPairs, apply.ts), keyed by
-- the two ids. One done yesterday counts beside one planned today.
create or replace function private.plan_hard_pairs(p_snapshot jsonb, p_today date)
returns table (pair text, first_day date, second_day date)
language sql
immutable
set search_path = ''
as $$
  with hard as (
    select wo ->> 'id' as id, (wo ->> 'scheduled_date')::date as day
      from jsonb_array_elements(coalesce(p_snapshot -> 'workouts', '[]'::jsonb)) wo
     where wo ->> 'kind' in ('tempo', 'interval', 'marathon_pace', 'long', 'race')
       and wo ->> 'skipped_at' is null
       and ((wo ->> 'scheduled_date')::date >= p_today
            or ((wo ->> 'scheduled_date')::date = p_today - 1 and wo -> 'done' = 'true'::jsonb))
  )
  select least(a.id collate "C", b.id collate "C") || '|' || greatest(a.id collate "C", b.id collate "C"),
         a.day, b.day
    from hard a
    join hard b on (a.day, a.id collate "C") < (b.day, b.id collate "C") and b.day - a.day <= 1
   where b.day >= p_today;
$$;

-- Grades `p_after` against `p_before`. A snapshot is
--   {plan: {start_date, end_date}, weeks: [{id, week_index, phase,
--    target_volume_m}], workouts: [private.plan_workout_image + eased]}
-- and p_recent is private.recent_run_volume's answer. For a whole new plan
-- pass '{}' as p_before: every week and every hard pair is then new. Answers
--   {verdict: refused | confirm | unknown | ok, reasons: [{code, level, …}]}
-- and `ok` is never given without enough history to say so.
create or replace function private.grade_plan_change(p_before jsonb, p_after jsonb, p_recent jsonb, p_today date)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_before jsonb := coalesce(p_before, '{}'::jsonb);
  v_is_edit boolean := jsonb_array_length(coalesce(v_before -> 'workouts', '[]'::jsonb)) > 0;
  v_start date := (p_after #>> '{plan,start_date}')::date;
  v_end date := (p_after #>> '{plan,end_date}')::date;
  v_reasons jsonb := '[]'::jsonb;
  v_error text;
  v_band integer;
  r record;
begin
  for r in
    select a.wo as a, b.wo as b, (a.wo ->> 'scheduled_date')::date as day,
           (wk.w ->> 'week_index')::integer as week_index, wk.w ->> 'phase' as phase
      from jsonb_array_elements(coalesce(p_after -> 'workouts', '[]'::jsonb)) a(wo)
      left join jsonb_array_elements(coalesce(v_before -> 'workouts', '[]'::jsonb)) b(wo)
        on b.wo ->> 'id' = a.wo ->> 'id'
      left join jsonb_array_elements(coalesce(p_after -> 'weeks', '[]'::jsonb)) wk(w)
        on wk.w ->> 'id' = a.wo ->> 'week_id'
     where b.wo is null or (a.wo - 'eased') is distinct from (b.wo - 'eased')
     order by a.wo ->> 'scheduled_date', a.wo ->> 'id'
  loop
    if r.b is null
       or (r.a - array['eased', 'skipped_at', 'scheduled_date', 'missed_ack_at'])
          is distinct from (r.b - array['eased', 'skipped_at', 'scheduled_date', 'missed_ack_at']) then
      v_error := private.plan_workout_error(
        r.a - array(select k from jsonb_object_keys(r.a) k
                     where r.b is not null and k in ('structure', 'notes') and r.a -> k = r.b -> k));
      if v_error is not null then
        v_reasons := v_reasons || jsonb_build_object(
          'code', 'workout_invalid', 'level', 'refused', 'date', r.day, 'message', v_error);
      end if;
    end if;

    if r.week_index is null or r.day < v_start + r.week_index * 7
       or r.day > least(v_start + r.week_index * 7 + 6, v_end) then
      v_reasons := v_reasons || jsonb_build_object('code', 'outside_plan', 'level', 'refused', 'date', r.day);
    end if;

    if r.b is not null and r.b ->> 'kind' <> 'rest' and r.b ->> 'skipped_at' is null
       and r.b -> 'done' is distinct from 'true'::jsonb
       and (r.b ->> 'scheduled_date')::date >= p_today and r.day < p_today then
      v_reasons := v_reasons || jsonb_build_object(
        'code', 'pushed_into_past', 'level', 'confirm', 'kind', r.b ->> 'kind',
        'from', r.b ->> 'scheduled_date', 'to', r.day);
    end if;

    if r.b ->> 'kind' = 'race' then
      if r.a ->> 'scheduled_date' <> r.b ->> 'scheduled_date' then
        v_reasons := v_reasons || jsonb_build_object(
          'code', 'race_moved', 'level', 'confirm', 'from', r.b ->> 'scheduled_date', 'to', r.day);
      end if;
      if r.a ->> 'kind' <> 'race' or (r.b ->> 'skipped_at' is null and r.a ->> 'skipped_at' is not null) then
        v_reasons := v_reasons || jsonb_build_object('code', 'race_dropped', 'level', 'confirm', 'date', r.day);
      end if;
    end if;

    if v_is_edit and r.a ->> 'kind' not in ('rest', 'race') and r.a ->> 'skipped_at' is null
       and (r.phase in ('taper', 'race') or r.a -> 'eased' = 'true'::jsonb)
       and (r.b is null or r.b ->> 'kind' = 'rest'
            or (r.a ->> 'target_distance_m')::numeric > coalesce((r.b ->> 'target_distance_m')::numeric, 0)
            or (r.a ->> 'target_duration_seconds')::numeric > coalesce((r.b ->> 'target_duration_seconds')::numeric, 0)) then
      v_reasons := v_reasons || jsonb_build_object('code', 'more_near_race', 'level', 'confirm', 'date', r.day);
    end if;
  end loop;

  for r in
    select (b.wo ->> 'scheduled_date')::date as day
      from jsonb_array_elements(coalesce(v_before -> 'workouts', '[]'::jsonb)) b(wo)
     where b.wo ->> 'kind' = 'race' and (b.wo ->> 'scheduled_date')::date >= p_today
       and not exists (select 1 from jsonb_array_elements(coalesce(p_after -> 'workouts', '[]'::jsonb)) a(wo)
                        where a.wo ->> 'id' = b.wo ->> 'id')
     order by 1
  loop
    v_reasons := v_reasons || jsonb_build_object('code', 'race_dropped', 'level', 'confirm', 'date', r.day);
  end loop;

  for r in
    select a.week_index, a.starts, a.band, a.full_band,
           private.load_band_rank(a.band) as rank,
           private.load_band_rank(b.band) as was_rank,
           private.load_band_rank(a.full_band) as full_rank,
           a.volume_m > coalesce(b.volume_m, 0) as bigger,
           a.full_m > coalesce(b.full_m, 0) as full_bigger
      from private.plan_open_week_bands(p_after, p_recent, p_today) a
      left join private.plan_open_week_bands(v_before, p_recent, p_today) b on b.week_index = a.week_index
     order by a.week_index
  loop
    v_band := greatest(
      case when r.rank > r.was_rank or r.bigger then r.rank else 0 end,
      case when r.full_bigger then r.full_rank else 0 end);
    if v_band > 0 then
      v_reasons := v_reasons || jsonb_build_object(
        'code', case v_band when 2 then 'week_load_high' else 'week_load_elevated' end,
        'level', case v_band when 2 then 'refused' else 'confirm' end,
        'week', r.week_index + 1, 'week_start', r.starts);
    end if;
  end loop;

  for r in
    select a.first_day, a.second_day
      from private.plan_hard_pairs(p_after, p_today) a
     where not exists (select 1 from private.plan_hard_pairs(v_before, p_today) b where b.pair = a.pair)
     order by a.first_day, a.second_day
  loop
    v_reasons := v_reasons || jsonb_build_object(
      'code', 'hard_days_adjacent', 'level', 'confirm', 'dates', jsonb_build_array(r.first_day, r.second_day));
  end loop;

  if not private.recent_volume_usable(p_recent) then
    v_reasons := v_reasons || jsonb_build_object('code', 'history_too_short', 'level', 'unknown');
  end if;

  return jsonb_build_object(
    'verdict', case
      when v_reasons @> '[{"level":"refused"}]'::jsonb then 'refused'
      when v_reasons @> '[{"level":"confirm"}]'::jsonb then 'confirm'
      when v_reasons @> '[{"level":"unknown"}]'::jsonb then 'unknown'
      else 'ok'
    end,
    'reasons', v_reasons);
end;
$$;

-- recentRunVolume (plan_ramp.ts): four rolling 7-day windows back from now,
-- every activity with a distance except rides, a run stamped in the future
-- counted in this week. Every source counts, hidden ones too.
create or replace function private.recent_run_volume(p_user uuid, p_now timestamptz)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  -- With an activity the connector hides in it, the base is rounded to 5 km
  -- a week and the pace to 30 s a km before it grades anything, so drafting
  -- one workout up and down cannot measure the hidden distance closer than
  -- that (decisions § 3113).
  select case when (v ->> 'hidden_activities')::integer > 0 then v || jsonb_build_object(
           'weekly_m', round((v ->> 'weekly_m')::numeric / 5000) * 5000,
           'sec_per_km', round((v ->> 'sec_per_km')::numeric / 30) * 30)
         else v end
    from (select jsonb_build_object(
      'weekly_m', coalesce(sum(t.distance_m), 0)::double precision / 4,
      'active_weeks', count(distinct t.week),
      'sec_per_km', least(greatest(coalesce(
        sum(t.duration_s) filter (where t.duration_s > 0)::double precision * 1000
          / nullif(sum(t.distance_m) filter (where t.duration_s > 0), 0)::double precision, 360), 180), 900),
      'hidden_activities', count(*) filter (where private.mcp_source_hidden(t.source)))
    from (
      select r.distance_m, r.duration_s, r.source,
             floor(greatest(extract(epoch from p_now - r.started_at), 0) / 604800)::integer as week
        from public.runs r
       where r.user_id = p_user
         and r.started_at > p_now - interval '28 days'
         and r.activity_type is distinct from 'cycle'
         and r.distance_m > 0 and r.distance_m < 'Infinity'
    ) t) x(v);
$$;

-- ─────────────────────────── Working a change out ───────────────────────────

-- The columns a change may touch, and what an undo puts back. No heart-rate
-- target: that is health data, and a workout carrying one is refused.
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
  );
$$;

create or replace function private.plan_change_snapshot(p_plan_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'plan', (select jsonb_build_object('start_date', p.start_date, 'end_date', p.end_date, 'status', p.status)
               from public.training_plans p where p.id = p_plan_id),
    'weeks', coalesce((
      select jsonb_agg(jsonb_build_object('id', w.id, 'week_index', w.week_index, 'phase', w.phase,
                                          'target_volume_m', w.target_volume_m) order by w.week_index)
        from public.plan_weeks w where w.plan_id = p_plan_id), '[]'::jsonb),
    'workouts', coalesce((
      select jsonb_agg(private.plan_workout_image(wo) order by wo.scheduled_date, wo.id)
        from public.plan_workouts wo
        join public.plan_weeks w on w.id = wo.week_id
       where w.plan_id = p_plan_id), '[]'::jsonb));
$$;

create or replace function private.check_plan_change_operations(p_operations jsonb)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
  c_fields constant text[] := array['kind', 'distance_m', 'duration_s', 'pace_sec_per_km', 'pace_tolerance_s',
                                    'notes', 'structure'];
  c_uuid constant text := '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$';
  v_op jsonb;
  v_allowed text[];
  v_unknown text;
begin
  if p_operations is null or jsonb_typeof(p_operations) <> 'array'
     or jsonb_array_length(p_operations) not between 1 and 20 then
    raise exception 'Send between 1 and 20 operations.' using errcode = 'MCPV1';
  end if;
  for v_op in select value from jsonb_array_elements(p_operations) loop
    if jsonb_typeof(v_op) <> 'object' then
      raise exception 'Every operation must be an object.' using errcode = 'MCPV1';
    end if;
    v_allowed := case v_op ->> 'op'
      when 'move' then array['op', 'workout_id', 'date']
      when 'change' then array['op', 'workout_id'] || c_fields
      when 'add' then array['op', 'date'] || c_fields
      when 'skip' then array['op', 'workout_id']
      when 'unskip' then array['op', 'workout_id']
    end;
    if v_allowed is null then
      raise exception 'op must be one of move, change, add, skip or unskip.' using errcode = 'MCPV1';
    end if;
    select k into v_unknown from jsonb_object_keys(v_op) k where k <> all (v_allowed) order by k limit 1;
    if v_unknown is not null then
      raise exception 'The operation "%" has no field "%".', v_op ->> 'op', v_unknown using errcode = 'MCPV1';
    end if;
    if v_op ->> 'op' <> 'add' and coalesce(v_op ->> 'workout_id', '') !~ c_uuid then
      raise exception 'The operation "%" needs a workout_id from get_training_plan.', v_op ->> 'op'
        using errcode = 'MCPV1';
    end if;
    if v_op ->> 'op' in ('move', 'add') then
      if coalesce(v_op ->> 'date', '') !~ '^\d{4}-\d{2}-\d{2}$' then
        raise exception 'The operation "%" needs a date, YYYY-MM-DD.', v_op ->> 'op' using errcode = 'MCPV1';
      end if;
      begin
        perform (v_op ->> 'date')::date;
      exception when datetime_field_overflow or invalid_datetime_format then
        raise exception '% is not a date.', v_op ->> 'date' using errcode = 'MCPV1';
      end;
    end if;
    if v_op ->> 'op' = 'add' and not v_op ? 'kind' then
      raise exception 'An added workout needs a kind.' using errcode = 'MCPV1';
    end if;
    if v_op ->> 'op' = 'change' and not v_op ?| c_fields then
      raise exception 'A change needs at least one field to change.' using errcode = 'MCPV1';
    end if;
  end loop;
end;
$$;

-- One workout image with an operation's fields over it. Steps and notes that
-- describe the old session are never left behind in silence (M6): changing
-- what they describe asks for new ones, or null.
create or replace function private.plan_change_fields(p_image jsonb, p_op jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v jsonb := p_image;
  v_field record;
  v_kind_changed boolean := false;
  v_content boolean;
begin
  if p_op ? 'kind' then
    if p_op ->> 'kind' = 'race' then
      raise exception 'A race is added in the Threkir app, not here.' using errcode = 'MCPV1';
    end if;
    if p_op ->> 'kind' is null
       or p_op ->> 'kind' not in ('easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'walk_run', 'rest') then
      raise exception 'kind must be one of easy, long, recovery, tempo, interval, marathon_pace, walk_run or rest.'
        using errcode = 'MCPV1';
    end if;
    v_kind_changed := p_op ->> 'kind' is distinct from p_image ->> 'kind';
  end if;
  if v_kind_changed then
    if p_image ->> 'notes' is not null and not p_op ? 'notes' then
      if private.mcp_mentions_heart_rate(p_image ->> 'notes') then
        raise exception 'The workout on % has a note about the old session that Claude cannot see, because it mentions heart rate. Tell the runner it is there; to replace it, send new notes, or null to clear it, and they will be asked to agree.',
          p_image ->> 'scheduled_date' using errcode = 'MCPV1';
      end if;
      raise exception 'The workout on % has notes about the old session; send new notes, or null to clear them.',
        p_image ->> 'scheduled_date' using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object(
      'kind', p_op ->> 'kind', 'target_pace_sec_per_km', null, 'target_pace_end_sec_per_km', null,
      'target_pace_tolerance_sec', null, 'pace_zone', null, 'target_rpe_min', null, 'target_rpe_max', null);
  end if;

  for v_field in
    select * from (values
      ('distance_m', 'target_distance_m', false),
      ('duration_s', 'target_duration_seconds', true),
      ('pace_sec_per_km', 'target_pace_sec_per_km', true),
      ('pace_tolerance_s', 'target_pace_tolerance_sec', true)) f(name, col, whole)
     where p_op ? f.name
  loop
    if jsonb_typeof(p_op -> v_field.name) not in ('number', 'null') then
      raise exception '% must be a number, or null to clear it.', v_field.name using errcode = 'MCPV1';
    end if;
    if v_field.whole and (p_op ->> v_field.name)::numeric <> trunc((p_op ->> v_field.name)::numeric) then
      raise exception '% must be a whole number.', v_field.name using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object(v_field.col, round((p_op ->> v_field.name)::numeric, 2));
  end loop;
  if p_op ? 'pace_sec_per_km' then
    v := v || '{"target_pace_end_sec_per_km": null, "pace_zone": null}'::jsonb;
  end if;

  if p_op ? 'notes' then
    if jsonb_typeof(p_op -> 'notes') not in ('string', 'null') then
      raise exception 'notes must be text, or null to clear them.' using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object('notes', nullif(btrim(p_op ->> 'notes'), ''));
  end if;
  if p_op ? 'structure' then
    if jsonb_typeof(p_op -> 'structure') not in ('object', 'null') then
      raise exception 'structure must be an object, or null to clear the steps.' using errcode = 'MCPV1';
    end if;
    v := v || jsonb_build_object('structure', p_op -> 'structure');
  end if;

  if v ->> 'kind' = 'rest' then
    if p_op ?| array['distance_m', 'duration_s', 'pace_sec_per_km', 'pace_tolerance_s', 'structure'] then
      raise exception 'A rest day has no distance, duration, pace or steps.' using errcode = 'MCPV1';
    end if;
    return v || '{"target_distance_m": null, "target_duration_seconds": null, "structure": null}'::jsonb;
  end if;

  v_content := v_kind_changed
    or (v -> 'target_distance_m') is distinct from (p_image -> 'target_distance_m')
    or (v -> 'target_duration_seconds') is distinct from (p_image -> 'target_duration_seconds')
    or (v -> 'target_pace_sec_per_km') is distinct from (p_image -> 'target_pace_sec_per_km');
  if v_content and jsonb_typeof(p_image -> 'structure') <> 'null' and not p_op ? 'structure' then
    raise exception 'The workout on % has steps for the old session; send new steps in structure, or null to clear them.',
      p_image ->> 'scheduled_date' using errcode = 'MCPV1';
  end if;
  if v_content and v ->> 'target_distance_m' is null and v ->> 'target_duration_seconds' is null then
    raise exception 'A workout needs a distance or a duration.' using errcode = 'MCPV1';
  end if;
  return v;
end;
$$;

-- Runs the operations, in order, over a copy of the plan. Answers
--   {before, after, changes: [{id, before, after}], fingerprint}
-- where a change's `before` is null for a row that will be added (its id is
-- then "new:<n>") and skipped_at "now" is a skip not yet written.
create or replace function private.build_plan_change(p_plan_id uuid, p_operations jsonb, p_today date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_snapshot jsonb := private.plan_change_snapshot(p_plan_id);
  v_start date := (v_snapshot #>> '{plan,start_date}')::date;
  v_end date := (v_snapshot #>> '{plan,end_date}')::date;
  v_was jsonb;
  v_now jsonb;
  v_op jsonb;
  v_id text;
  v_w jsonb;
  v_other jsonb;
  v_date date;
  v_week jsonb;
  v_week_start date;
  v_new integer := 0;
  v_changes jsonb;
begin
  select coalesce(jsonb_object_agg(wo ->> 'id', wo), '{}'::jsonb) into v_was
    from jsonb_array_elements(v_snapshot -> 'workouts') wo;
  v_now := v_was;

  for v_op in select value from jsonb_array_elements(p_operations) loop
    v_w := null;
    v_other := null;
    if v_op ->> 'op' <> 'add' then
      v_id := lower(v_op ->> 'workout_id');
      v_w := v_now -> v_id;
      if v_w is null then
        raise exception 'No planned workout of yours in this plan has the id %.', v_id using errcode = 'MCPN1';
      end if;
      if v_w -> 'done' = 'true'::jsonb then
        raise exception 'The workout on % is done, so it stays as it is.', v_w ->> 'scheduled_date'
          using errcode = 'MCPV1';
      end if;
    end if;

    if v_op ->> 'op' in ('move', 'add') then
      v_date := (v_op ->> 'date')::date;
      if v_date < p_today then
        raise exception '% is already past; a workout can be put only on today or later.', v_date using errcode = 'MCPV1';
      end if;
      if v_date < v_start or v_date > v_end then
        raise exception '% is outside the plan, which runs % to %.', v_date, v_start, v_end using errcode = 'MCPV1';
      end if;
      select w into v_week from jsonb_array_elements(v_snapshot -> 'weeks') w
       where case when v_op ->> 'op' = 'move' then w ->> 'id' = v_w ->> 'week_id'
                  else (w ->> 'week_index')::integer = (v_date - v_start) / 7 end;
      if v_week is null then
        raise exception 'The plan has no week holding %.', v_date using errcode = 'MCPV1';
      end if;
      select value into v_other from jsonb_each(v_now)
       where value ->> 'week_id' = v_week ->> 'id' and value ->> 'scheduled_date' = v_date::text
         and value ->> 'id' is distinct from v_w ->> 'id';
    end if;

    case v_op ->> 'op'
      when 'move' then
        if v_w ->> 'kind' = 'race' and v_w ->> 'scheduled_date' = v_end::text then
          raise exception 'This race is the plan''s goal; change its date in the Threkir app, which moves the plan with it.'
            using errcode = 'MCPV1';
        end if;
        v_week_start := v_start + (v_week ->> 'week_index')::integer * 7;
        if v_date not between v_week_start and least(v_week_start + 6, v_end) then
          raise exception 'A workout moves only within its own plan week, % to %.',
            v_week_start, least(v_week_start + 6, v_end) using errcode = 'MCPV1';
        end if;
        if v_other -> 'done' = 'true'::jsonb then
          raise exception 'The workout on % is done, so it keeps its day.', v_date using errcode = 'MCPV1';
        end if;
        if v_other ->> 'kind' = 'race' then
          raise exception 'A race is on %, so it keeps its day.', v_date using errcode = 'MCPV1';
        end if;
        if v_w ->> 'scheduled_date' <> v_date::text then
          if v_other is not null then
            v_now := v_now || jsonb_build_object(v_other ->> 'id', v_other || jsonb_build_object(
              'scheduled_date', v_w ->> 'scheduled_date', 'missed_ack_at', null));
          end if;
          v_now := v_now || jsonb_build_object(v_id, v_w || jsonb_build_object(
            'scheduled_date', v_date, 'missed_ack_at', null));
        end if;

      when 'add' then
        if v_other is not null and (v_other ->> 'kind' <> 'rest' or v_other -> 'done' = 'true'::jsonb) then
          raise exception '% already has a workout; change or move that one.', v_date using errcode = 'MCPV1';
        end if;
        if v_other is null then
          v_new := v_new + 1;
          v_other := jsonb_build_object(
            'id', 'new:' || v_new, 'week_id', v_week ->> 'id', 'scheduled_date', v_date, 'kind', 'rest',
            'target_distance_m', null, 'target_duration_seconds', null, 'target_pace_sec_per_km', null,
            'target_pace_end_sec_per_km', null, 'target_pace_tolerance_sec', null, 'pace_zone', null,
            'target_rpe_min', null, 'target_rpe_max', null, 'structure', null, 'notes', null,
            'race_name', null, 'race_priority', null, 'race_taper_applied_at', null,
            'skipped_at', null, 'missed_ack_at', null, 'done', false);
        end if;
        v_now := v_now || jsonb_build_object(v_other ->> 'id',
          private.plan_change_fields(v_other || '{"notes": null, "skipped_at": null}'::jsonb, v_op));

      when 'change' then
        if (v_w ->> 'scheduled_date')::date < p_today then
          raise exception 'The workout on % is already past; move it to today or later first.', v_w ->> 'scheduled_date'
            using errcode = 'MCPV1';
        end if;
        if v_w ->> 'kind' = 'race' then
          raise exception 'A race is changed in the Threkir app, not here.' using errcode = 'MCPV1';
        end if;
        if v_w ->> 'skipped_at' is not null then
          raise exception 'The workout on % is skipped; unskip it first.', v_w ->> 'scheduled_date' using errcode = 'MCPV1';
        end if;
        v_now := v_now || jsonb_build_object(v_id, private.plan_change_fields(v_w, v_op));

      when 'skip' then
        if v_w ->> 'kind' = 'rest' then
          raise exception '% is a rest day; there is nothing to skip.', v_w ->> 'scheduled_date' using errcode = 'MCPV1';
        end if;
        if v_w ->> 'skipped_at' is not null then
          raise exception 'The workout on % is already skipped.', v_w ->> 'scheduled_date' using errcode = 'MCPV1';
        end if;
        v_now := v_now || jsonb_build_object(v_id, v_w || '{"skipped_at": "now"}'::jsonb);

      when 'unskip' then
        if v_w ->> 'skipped_at' is null then
          raise exception 'The workout on % is not skipped.', v_w ->> 'scheduled_date' using errcode = 'MCPV1';
        end if;
        v_now := v_now || jsonb_build_object(v_id, v_w || '{"skipped_at": null}'::jsonb);
    end case;
  end loop;

  select jsonb_agg(jsonb_build_object('id', n.key, 'before', v_was -> n.key, 'after', n.value,
                                      'edited_by_coach', coalesce((
                                        select wo.updated_by is not null and wo.updated_by <> p.user_id
                                          from public.plan_workouts wo
                                          join public.plan_weeks w on w.id = wo.week_id
                                          join public.training_plans p on p.id = w.plan_id
                                         where n.key !~ '^new:' and wo.id = (case when n.key !~ '^new:' then n.key end)::uuid),
                                        false))
                   order by coalesce(v_was -> n.key ->> 'scheduled_date', n.value ->> 'scheduled_date'), n.key)
    into v_changes
    from jsonb_each(v_now) n
   where v_was -> n.key is null or n.value is distinct from v_was -> n.key;
  if v_changes is null then
    raise exception 'That changes nothing: the plan already reads like that.' using errcode = 'MCPV1';
  end if;

  if exists (
    select 1
      from jsonb_array_elements(v_changes) c
      join public.plan_workouts wo on c ->> 'id' !~ '^new:' and wo.id = (case when c ->> 'id' !~ '^new:' then c ->> 'id' end)::uuid
     where (wo.target_hr_min_bpm is not null or wo.target_hr_max_bpm is not null)
       and (c -> 'before') - array['scheduled_date', 'skipped_at', 'missed_ack_at']
           is distinct from (c -> 'after') - array['scheduled_date', 'skipped_at', 'missed_ack_at']
  ) then
    raise exception 'One of these workouts has targets that can only be changed in the Threkir app.' using errcode = 'MCPV1';
  end if;

  return jsonb_build_object(
    'before', v_snapshot,
    'after', v_snapshot || jsonb_build_object('workouts', (
      select jsonb_agg(n.value || jsonb_build_object('eased',
               n.value is distinct from v_was -> n.key
               and (n.value ->> 'race_taper_applied_at' is not null
                    or private.in_bc_race_window(array[p_plan_id], (n.value ->> 'scheduled_date')::date))))
        from jsonb_each(v_now) n)),
    'changes', v_changes,
    'fingerprint', md5((v_snapshot -> 'plan')::text || v_changes::text));
end;
$$;

-- ─────────────────────────── Writing rows ───────────────────────────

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

-- Writes a worked-out change and answers it with the rows as they now are.
create or replace function private.write_plan_change(p_changes jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c jsonb;
  v_id uuid;
  v_out jsonb := '[]'::jsonb;
begin
  set constraints public.plan_workouts_one_per_day deferred;
  for c in select value from jsonb_array_elements(p_changes) loop
    if c ->> 'before' is null then
      insert into public.plan_workouts (week_id, scheduled_date, kind)
      values ((c #>> '{after,week_id}')::uuid, (c #>> '{after,scheduled_date}')::date,
              (c #>> '{after,kind}')::public.workout_kind)
      returning id into v_id;
    else
      v_id := (c ->> 'id')::uuid;
    end if;
    perform private.put_plan_workout((c -> 'after') || jsonb_build_object('id', v_id));
    v_out := v_out || jsonb_build_object('id', v_id, 'before', c -> 'before', 'edited_by_coach', c -> 'edited_by_coach');
  end loop;
  set constraints public.plan_workouts_one_per_day immediate;

  return (
    select jsonb_agg(o.value || jsonb_build_object('after', private.plan_workout_image(wo)) order by o.ordinality)
      from jsonb_array_elements(v_out) with ordinality o
      join public.plan_workouts wo on wo.id = (o.value ->> 'id')::uuid);
end;
$$;

-- ─────────────────────────── The coach's side ───────────────────────────

create or replace function private.plan_change_coach(p_user uuid, p_plan_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select p.assigned_by_coach_id
    from public.training_plans p
   where p.id = p_plan_id and p.user_id = p_user
     and p.assigned_by_coach_id <> p_user
     and private.is_active_coach_of(p.assigned_by_coach_id, p_user);
$$;

-- The change as propose_plan_change's workouts, or null when that payload has
-- no way to say it (an added workout, new notes or steps, an unskip). Its
-- rules stay in private.apply_plan_edit_changes, which the caller tries it on.
create or replace function private.plan_change_as_request(p_changes jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  c jsonb;
  v_line jsonb;
  v_key text;
  v_out jsonb := '[]'::jsonb;
begin
  for c in select value from jsonb_array_elements(p_changes) loop
    if c ->> 'before' is null then
      return null;
    end if;
    v_line := jsonb_build_object('id', c ->> 'id');
    for v_key in
      select k from jsonb_object_keys(c -> 'after') k
       where c -> 'after' -> k is distinct from c -> 'before' -> k
    loop
      if v_key in ('scheduled_date', 'kind', 'target_distance_m', 'target_duration_seconds',
                   'target_pace_sec_per_km', 'target_pace_tolerance_sec', 'structure') then
        v_line := v_line || jsonb_build_object(v_key, c -> 'after' -> v_key);
      elsif v_key = 'skipped_at' and c #>> '{after,skipped_at}' = 'now' then
        v_line := v_line || '{"skip": true}'::jsonb;
      elsif v_key in ('skipped_at', 'notes') then
        return null;
      end if;
    end loop;
    v_out := v_out || v_line;
  end loop;
  return v_out;
end;
$$;

-- ─────────────────────────── What Claude is shown ───────────────────────────

-- One workout as a connector reply may show it, under mcp_plan_workouts'
-- rules (decisions § 3105): no heart-rate target, a note or pace label that
-- mentions heart rate withheld whole, steps only as the recorder runs them.
-- The raw image stays in the stored change, for undo.
create or replace function private.plan_change_view(p_image jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when p_image is not null and jsonb_typeof(p_image) = 'object' then jsonb_build_object(
    'date', p_image -> 'scheduled_date',
    'kind', p_image -> 'kind',
    'distance_m', p_image -> 'target_distance_m',
    'duration_s', p_image -> 'target_duration_seconds',
    'pace_sec_per_km', p_image -> 'target_pace_sec_per_km',
    'pace_end_sec_per_km', p_image -> 'target_pace_end_sec_per_km',
    'pace_tolerance_s', p_image -> 'target_pace_tolerance_sec',
    'rpe_min', p_image -> 'target_rpe_min',
    'rpe_max', p_image -> 'target_rpe_max',
    'pace_zone', case when not private.mcp_mentions_heart_rate(p_image ->> 'pace_zone') then p_image -> 'pace_zone' end,
    'race_name', case when not private.mcp_mentions_heart_rate(p_image ->> 'race_name') then p_image -> 'race_name' end,
    'race_name_withheld', private.mcp_mentions_heart_rate(p_image ->> 'race_name'),
    'notes', case when not private.mcp_mentions_heart_rate(p_image ->> 'notes')
                  then to_jsonb(nullif(btrim(p_image ->> 'notes'), '')) end,
    'notes_withheld', private.mcp_mentions_heart_rate(p_image ->> 'notes'),
    'steps', private.mcp_plan_steps(nullif(p_image -> 'structure', 'null'::jsonb)),
    'skipped', p_image ->> 'skipped_at' is not null,
    'done', coalesce(p_image -> 'done', 'false'::jsonb)) end;
$$;

-- A change list as a reply: each row before and after through
-- plan_change_view, whether its notes or steps change (worked out on the raw
-- rows, so a change to a withheld note still shows), and whether a coach
-- last edited the row.
create or replace function private.plan_change_reply(p_changes jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'workout_id', case when c ->> 'id' !~ '^new:' then c ->> 'id' end,
      'before', private.plan_change_view(c -> 'before'),
      'after', private.plan_change_view(c -> 'after'),
      'notes_change', coalesce(c -> 'before' ->> 'notes', '') is distinct from coalesce(c -> 'after' ->> 'notes', ''),
      'steps_change', coalesce(c -> 'before' -> 'structure', 'null'::jsonb)
                      is distinct from coalesce(c -> 'after' -> 'structure', 'null'::jsonb),
      'edited_by_coach', coalesce(c -> 'edited_by_coach', 'false'::jsonb)) order by o), '[]'::jsonb)
    from jsonb_array_elements(coalesce(p_changes, '[]'::jsonb)) with ordinality x(c, o);
$$;

-- ─────────────────────────── Evaluate ───────────────────────────

-- Everything a draft and a save both need, worked out on the plan as it is:
-- build_plan_change's answer without its snapshots, the grade, and for a
-- coach's plan whether the coach can be sent it.
create or replace function private.evaluate_plan_change(p_user uuid, p_plan_id uuid, p_operations jsonb, p_today date)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_plan public.training_plans%rowtype;
  v_built jsonb;
  v_grade jsonb;
  v_recent jsonb;
  v_withheld jsonb;
  v_coach uuid;
  v_request jsonb;
  v_message text;
begin
  select * into v_plan from public.training_plans p
   where p.id = p_plan_id and p.user_id = p_user and not p.is_template and p.club_id is null
     for update;
  if not found then
    raise exception 'No training plan of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform 1
     from public.plan_workouts wo
     join public.plan_weeks w on w.id = wo.week_id
    where w.plan_id = p_plan_id
    order by wo.id
      for update of wo;

  if v_plan.status = 'paused' then
    raise exception 'This plan is paused; the runner can resume it in the Threkir app first.' using errcode = 'MCPV1';
  end if;
  if v_plan.status <> 'active' or v_plan.end_date < p_today then
    raise exception 'This plan has ended, so it stays as it is.' using errcode = 'MCPV1';
  end if;

  v_built := private.build_plan_change(p_plan_id, p_operations, p_today);
  v_recent := private.recent_run_volume(p_user, now());
  v_grade := private.grade_plan_change(v_built -> 'before', v_built -> 'after', v_recent, p_today);
  -- Claude cannot see a note or pace label that mentions heart rate, so the
  -- runner is asked before one is replaced or cleared.
  v_withheld := coalesce((
    select jsonb_agg(jsonb_build_object('code', 'withheld_note_replaced', 'level', 'confirm',
                                        'date', c -> 'before' ->> 'scheduled_date')
                     order by c -> 'before' ->> 'scheduled_date')
      from jsonb_array_elements(v_built -> 'changes') c
     where c ->> 'before' is not null
       and ((private.mcp_mentions_heart_rate(c -> 'before' ->> 'notes')
             and (c -> 'before' -> 'notes') is distinct from (c -> 'after' -> 'notes'))
         or (private.mcp_mentions_heart_rate(c -> 'before' ->> 'pace_zone')
             and (c -> 'before' -> 'pace_zone') is distinct from (c -> 'after' -> 'pace_zone'))
         or (private.mcp_mentions_heart_rate(c -> 'before' ->> 'race_name')
             and (c -> 'before' -> 'race_name') is distinct from (c -> 'after' -> 'race_name')))), '[]'::jsonb);
  if jsonb_array_length(v_withheld) > 0 then
    v_grade := jsonb_build_object(
      'verdict', case when v_grade ->> 'verdict' = 'refused' then 'refused' else 'confirm' end,
      'reasons', (v_grade -> 'reasons') || v_withheld);
  end if;

  if v_grade ->> 'verdict' <> 'refused' then
    -- Try it, so what the tables' own rules refuse is refused here. MCPDR is
    -- this function's signal that the write went through.
    begin
      perform private.write_plan_change(v_built -> 'changes');
      raise exception 'dry run' using errcode = 'MCPDR';
    exception
      when sqlstate 'MCPDR' then null;
      when check_violation or unique_violation or insufficient_privilege or invalid_parameter_value then
        get stacked diagnostics v_message = message_text;
        raise exception 'The plan''s own rules refuse this: %.',
          case when v_message like 'plan_workouts: %' then substr(v_message, 16)
               else 'two workouts on one day, or a value it cannot hold' end
          using errcode = 'MCPV1';
    end;

    v_coach := private.plan_change_coach(p_user, p_plan_id);
    if v_coach is not null then
      v_request := private.plan_change_as_request(v_built -> 'changes');
      if v_request is not null then
        begin
          perform private.apply_plan_edit_changes(p_user, p_plan_id, p_today, false, v_request, '[]'::jsonb);
          raise exception 'dry run' using errcode = 'MCPDR';
        exception
          when sqlstate 'MCPDR' then null;
          when invalid_parameter_value or no_data_found or insufficient_privilege or check_violation or unique_violation then
            v_request := null;
        end;
      end if;
    end if;
  end if;

  return (v_built - 'before' - 'after') || v_grade || jsonb_build_object(
    'hidden_activities', v_recent -> 'hidden_activities',
    'has_coach', v_coach is not null,
    'written_by', private.plan_written_by(p_plan_id),
    'coach_request', v_request,
    'replaces_request', v_coach is not null and exists (
      select 1 from public.plan_change_requests q where q.plan_id = p_plan_id and q.status = 'pending'));
end;
$$;

create or replace function private.plan_change_today(p_user uuid)
returns date
language sql
stable
security definer
set search_path = ''
as $$
  select private.athlete_local_date(
    (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = p_user), now());
$$;

create or replace function private.request_client_id()
returns text
language sql
stable
set search_path = ''
as $$
  select left(nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'client_id', ''), 255);
$$;

-- The app's name as Auth holds it now, kept with the change so the label
-- outlives the connection. Null when Auth has no such table or client.
-- An app picks its own name when it registers, so the name is text a stranger
-- wrote, and it reaches emails, replies and the plan page. The same rule as the
-- apps' client_name helpers: whitespace runs become one space; control, format
-- (zero-width, direction, tag) and private-use characters go; 60 characters at
-- most. The characters are listed, not classed, because what \s and [:cntrl:]
-- cover depends on the database's locale.
create or replace function private.clean_client_name(p_name text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(case when length(n) > 60 then rtrim(left(n, 59)) || '…' else n end, '')
    from (select btrim(regexp_replace(
                   regexp_replace(coalesce(p_name, ''),
                     '[\u0009-\u000D\u0020\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]+', ' ', 'g'),
                   '[\u0001-\u001F\u007F-\u009F\u00AD\u0600-\u0605\u061C\u06DD\u070F\u0890\u0891\u08E2\u180E'
                   || '\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u206F\uE000-\uF8FF\uFFF9-\uFFFB'
                   || '\U000110BD\U000110CD\U00013430-\U0001343F\U0001BCA0-\U0001BCA3\U0001D173-\U0001D17A'
                   || '\U000E0001\U000E0020-\U000E007F\U000F0000-\U000FFFFD\U00100000-\U0010FFFD]',
                   '', 'g')) as n) x;
$$;

create or replace function private.oauth_client_name(p_client_id text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_name text;
begin
  select private.clean_client_name(c.client_name) into v_name
    from auth.oauth_clients c
   where c.id::text = p_client_id;
  return v_name;
exception when undefined_table or undefined_column or insufficient_privilege then
  return null;
end;
$$;

-- ─────────────────────────── Draft ───────────────────────────

create or replace function public.mcp_draft_plan_change(p_operations jsonb, p_plan_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_drafts_a_day constant integer := 30;
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_plan uuid := p_plan_id;
  v_first jsonb;
  v_allowed boolean;
  v_result jsonb;
  v_draft public.plan_change_drafts%rowtype;
begin
  perform private.check_plan_change_operations(p_operations);

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_plan_draft_day', c_drafts_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Claude can draft at most % plan changes a day; try again tomorrow.', c_drafts_a_day
      using errcode = 'MCPL1';
  end if;

  if v_plan is null then
    select value into v_first from jsonb_array_elements(p_operations) where value ->> 'op' <> 'add' limit 1;
    if v_first is not null then
      select w.plan_id into v_plan
        from public.plan_workouts wo
        join public.plan_weeks w on w.id = wo.week_id
        join public.training_plans p on p.id = w.plan_id
       where wo.id = (v_first ->> 'workout_id')::uuid and p.user_id = v_uid;
      if v_plan is null then
        raise exception 'No planned workout of yours has that id.' using errcode = 'MCPN1';
      end if;
    else
      select p.id into v_plan from public.training_plans p
       where p.user_id = v_uid and p.status = 'active' and not p.is_template and p.club_id is null
         and (p_operations -> 0 ->> 'date')::date between p.start_date and p.end_date
       order by p.start_date limit 1;
      if v_plan is null then
        raise exception 'No active training plan of yours covers %.', p_operations -> 0 ->> 'date' using errcode = 'MCPN1';
      end if;
    end if;
  end if;

  v_result := private.evaluate_plan_change(v_uid, v_plan, p_operations, v_today);
  if v_result ->> 'verdict' <> 'refused' then
    update public.plan_change_drafts d
       set status = 'discarded', decided_at = now()
     where d.user_id = v_uid and d.plan_id = v_plan and d.status = 'open';
    insert into public.plan_change_drafts (user_id, plan_id, client_id, operations, changes, verdict, reasons, fingerprint)
    values (v_uid, v_plan, private.request_client_id(), p_operations, v_result -> 'changes',
            v_result ->> 'verdict', v_result -> 'reasons', v_result ->> 'fingerprint')
    returning * into v_draft;
  end if;

  return jsonb_build_object(
    'draft_id', v_draft.id,
    'expires_at', v_draft.expires_at,
    'plan_id', v_plan,
    'verdict', v_result -> 'verdict',
    'reasons', v_result -> 'reasons',
    'changes', private.plan_change_reply(v_result -> 'changes'),
    'written_by', v_result -> 'written_by',
    'hidden_activities', v_result -> 'hidden_activities',
    'has_coach', v_result -> 'has_coach',
    'coach_can_be_sent_it', jsonb_typeof(v_result -> 'coach_request') = 'array',
    'replaces_request', v_result -> 'replaces_request');
end;
$$;

-- ─────────────────────────── Save ───────────────────────────

create or replace function public.mcp_save_plan_change(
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
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_client text := private.request_client_id();
  v_plan uuid;
  d public.plan_change_drafts%rowtype;
  v_result jsonb;
  v_changes jsonb;
begin
  -- The plan before the draft, the order a new draft takes them in.
  select q.plan_id into v_plan from public.plan_change_drafts q where q.id = p_draft_id and q.user_id = v_uid;
  if not found then
    raise exception 'No draft of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform 1 from public.training_plans p where p.id = v_plan for update;
  select * into d from public.plan_change_drafts q where q.id = p_draft_id and q.user_id = v_uid for update;
  if not found then
    raise exception 'No draft of yours has that id.' using errcode = 'MCPN1';
  end if;
  -- A retry after a lost reply answers what the first call did.
  if d.status = 'saved' then
    v_result := (select jsonb_build_object('outcome', 'saved', 'change_id', l.id, 'plan_id', l.plan_id, 'repeated', true,
                                      'undone', l.undone_at is not null,
                                      'changes', private.plan_change_reply(l.changes),
                                      'written_by', private.plan_written_by(l.plan_id),
                                      'coach_told', private.plan_change_coach(v_uid, l.plan_id) is not null)
              from public.plan_changes l where l.id = d.id);
    if v_result is null then
      raise exception 'This draft was saved, but the record of that change is gone; read the plan again before changing it.'
        using errcode = 'MCPV1';
    end if;
    return v_result;
  end if;
  if d.status = 'sent_to_coach' then
    return jsonb_build_object('outcome', 'sent_to_coach', 'change_id', null, 'plan_id', d.plan_id, 'repeated', true,
                              'undone', false, 'changes', private.plan_change_reply(d.changes),
                              'written_by', private.plan_written_by(d.plan_id), 'coach_told', true);
  end if;
  case d.status
    when 'discarded' then
      raise exception 'This draft was dropped or replaced by a newer one; draft the change again.' using errcode = 'MCPV1';
    else null;
  end case;
  if d.expires_at <= now() then
    raise exception 'This draft has expired; draft the change again.' using errcode = 'MCPV1';
  end if;

  v_result := private.evaluate_plan_change(v_uid, d.plan_id, d.operations, v_today);
  if v_result ->> 'fingerprint' <> d.fingerprint then
    raise exception 'The plan changed after this draft was made; draft the change again.' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_array_elements(v_result -> 'reasons') n
              where not d.reasons @> jsonb_build_array(n.value)) then
    raise exception 'There is a new warning about this change since it was drafted; draft it again and show the runner.'
      using errcode = 'MCPV1';
  end if;
  if v_result ->> 'verdict' <> 'ok' and p_confirmed is not true then
    raise exception 'This change has warnings the runner must agree to. Show them, and save with confirmed only after a clear yes.'
      using errcode = 'MCPV1';
  end if;

  if (v_result -> 'has_coach') = 'true'::jsonb and p_apply_without_coach is not true then
    if jsonb_typeof(v_result -> 'coach_request') <> 'array' then
      raise exception 'This plan is from the runner''s coach, and a change like this cannot be sent to the coach from here. The runner can talk to the coach, or apply it themselves (apply_without_coach), and the coach is told.'
        using errcode = 'MCPV1';
    end if;
    perform public.propose_plan_change(d.plan_id, v_today, false, v_result -> 'coach_request', '[]'::jsonb);
    update public.plan_change_drafts set status = 'sent_to_coach', decided_at = now() where id = d.id;
    return jsonb_build_object('outcome', 'sent_to_coach', 'change_id', null, 'plan_id', d.plan_id, 'repeated', false,
                              'undone', false, 'changes', private.plan_change_reply(v_result -> 'changes'),
                              'written_by', v_result -> 'written_by', 'coach_told', true);
  end if;

  v_changes := private.write_plan_change(v_result -> 'changes');
  insert into public.plan_changes (id, user_id, plan_id, client_id, client_name, changes, verdict, reasons)
  values (d.id, v_uid, d.plan_id, v_client, private.oauth_client_name(v_client), v_changes,
          v_result ->> 'verdict', v_result -> 'reasons');
  update public.plan_change_drafts set status = 'saved', decided_at = now() where id = d.id;
  perform private.notify_coach_of_ai_plan_edit(d.plan_id);
  return jsonb_build_object('outcome', 'saved', 'change_id', d.id, 'plan_id', d.plan_id, 'repeated', false,
                            'undone', false, 'changes', private.plan_change_reply(v_changes),
                            'written_by', v_result -> 'written_by', 'coach_told', v_result -> 'has_coach');
end;
$$;

-- ─────────────────────────── Undo and discard ───────────────────────────

create or replace function private.undo_plan_change(p_user uuid, p_change_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_plan uuid;
  v_log public.plan_changes%rowtype;
  c jsonb;
  v_row public.plan_workouts%rowtype;
begin
  select l.plan_id into v_plan from public.plan_changes l where l.id = p_change_id and l.user_id = p_user;
  if not found then
    raise exception 'No saved plan change of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform 1 from public.training_plans p where p.id = v_plan for update;
  select * into v_log from public.plan_changes l where l.id = p_change_id and l.user_id = p_user for update;
  if v_log.undone_at is not null then
    raise exception 'This change was already undone.' using errcode = 'MCPV1';
  end if;

  perform 1 from public.plan_workouts wo
    where wo.id in (select (e ->> 'id')::uuid from jsonb_array_elements(v_log.changes) e)
    order by wo.id
      for update;

  for c in select value from jsonb_array_elements(v_log.changes) loop
    select * into v_row from public.plan_workouts wo where wo.id = (c ->> 'id')::uuid;
    if not found then
      raise exception 'A workout in this change was removed since, so it cannot be undone.' using errcode = 'MCPV1';
    end if;
    if v_row.completed_run_id is not null or v_row.manually_completed then
      raise exception 'The workout on % was done since, so this change cannot be undone.', v_row.scheduled_date
        using errcode = 'MCPV1';
    end if;
    if private.plan_workout_image(v_row) is distinct from c -> 'after' then
      raise exception 'The workout on % was changed again since, so this change cannot be undone.', v_row.scheduled_date
        using errcode = 'MCPV1';
    end if;
  end loop;

  begin
    set constraints public.plan_workouts_one_per_day deferred;
    for c in select value from jsonb_array_elements(v_log.changes) loop
      if c ->> 'before' is null then
        delete from public.plan_workouts wo where wo.id = (c ->> 'id')::uuid;
      else
        perform private.put_plan_workout(c -> 'before');
      end if;
    end loop;
    set constraints public.plan_workouts_one_per_day immediate;
  exception
    when unique_violation then
      raise exception 'A day this change used is taken by another workout now, so it cannot be undone.' using errcode = 'MCPV1';
    -- plan_workouts_check_structure (20280307100000) refuses steps saved
    -- before it existed, and the old steps cannot go back without breaking
    -- that rule; nothing is changed.
    when invalid_parameter_value then
      raise exception 'A workout in this change had steps that Threkir no longer accepts, so it cannot be put back exactly; nothing was changed. Draft a new change instead.'
        using errcode = 'MCPV1';
  end;

  update public.plan_changes set undone_at = now() where id = v_log.id;
  perform private.notify_coach_of_ai_plan_edit(v_log.plan_id);
  return jsonb_build_object(
    'change_id', v_log.id, 'plan_id', v_log.plan_id, 'written_by', private.plan_written_by(v_log.plan_id),
    'changes', private.plan_change_reply((
      select jsonb_agg(jsonb_build_object('id', e ->> 'id', 'before', e -> 'after', 'after', e -> 'before',
                                          'edited_by_coach', e -> 'edited_by_coach') order by o)
        from jsonb_array_elements(v_log.changes) with ordinality x(e, o))));
end;
$$;

create or replace function public.mcp_undo_plan_change(p_change_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  return private.undo_plan_change(private.mcp_training_write_gate(), p_change_id);
end;
$$;

-- The app's own two. Neither reads the connector's flag: what Claude already
-- did stays undoable with the connector switched off.
create or replace function public.undo_plan_change(p_change_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'undo_plan_change: not authenticated' using errcode = '42501';
  end if;
  return private.undo_plan_change(auth.uid(), p_change_id);
end;
$$;

create or replace function public.discard_plan_change_draft(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'discard_plan_change_draft: not authenticated' using errcode = '42501';
  end if;
  update public.plan_change_drafts d
     set status = 'discarded', decided_at = now()
   where d.id = p_draft_id and d.user_id = auth.uid() and d.status = 'open';
  if not found then
    raise exception 'No open draft of yours has that id.' using errcode = 'MCPN1';
  end if;
end;
$$;

-- ─────────────────────────── Retention ───────────────────────────

create or replace function public.purge_stale_plan_change_drafts()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.plan_change_drafts where expires_at < now() - interval '7 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

select cron.schedule(
  'purge-stale-plan-change-drafts',
  '25 4 * * *',
  $$select public.purge_stale_plan_change_drafts()$$
);

-- ─────────────────────────── Grants ───────────────────────────

revoke execute on function private.load_band(double precision, double precision) from public, anon, authenticated;
revoke execute on function private.load_band_rank(text) from public, anon, authenticated;
revoke execute on function private.json_positive(jsonb) from public, anon, authenticated;
revoke execute on function private.workout_structure_metres(jsonb, double precision) from public, anon, authenticated;
revoke execute on function private.plan_week_loads(jsonb, double precision) from public, anon, authenticated;
revoke execute on function private.recent_volume_usable(jsonb) from public, anon, authenticated;
revoke execute on function private.plan_open_week_bands(jsonb, jsonb, date) from public, anon, authenticated;
revoke execute on function private.plan_workout_error(jsonb) from public, anon, authenticated;
revoke execute on function private.plan_hard_pairs(jsonb, date) from public, anon, authenticated;
revoke execute on function private.grade_plan_change(jsonb, jsonb, jsonb, date) from public, anon, authenticated;
revoke execute on function private.recent_run_volume(uuid, timestamptz) from public, anon, authenticated;
revoke execute on function private.plan_workout_image(public.plan_workouts) from public, anon, authenticated;
revoke execute on function private.plan_change_snapshot(uuid) from public, anon, authenticated;
revoke execute on function private.check_plan_change_operations(jsonb) from public, anon, authenticated;
revoke execute on function private.plan_change_fields(jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.build_plan_change(uuid, jsonb, date) from public, anon, authenticated;
revoke execute on function private.put_plan_workout(jsonb) from public, anon, authenticated;
revoke execute on function private.write_plan_change(jsonb) from public, anon, authenticated;
revoke execute on function private.plan_change_coach(uuid, uuid) from public, anon, authenticated;
revoke execute on function private.plan_change_as_request(jsonb) from public, anon, authenticated;
revoke execute on function private.evaluate_plan_change(uuid, uuid, jsonb, date) from public, anon, authenticated;
revoke execute on function private.plan_change_today(uuid) from public, anon, authenticated;
revoke execute on function private.request_client_id() from public, anon, authenticated;
revoke execute on function private.clean_client_name(text) from public, anon, authenticated;
revoke execute on function private.oauth_client_name(text) from public, anon, authenticated;
revoke execute on function private.undo_plan_change(uuid, uuid) from public, anon, authenticated;
revoke execute on function private.plan_change_view(jsonb) from public, anon, authenticated;
revoke execute on function private.plan_change_reply(jsonb) from public, anon, authenticated;

revoke execute on function public.mcp_draft_plan_change(jsonb, uuid) from public, anon, authenticated;
revoke execute on function public.mcp_save_plan_change(uuid, boolean, boolean) from public, anon, authenticated;
revoke execute on function public.mcp_undo_plan_change(uuid) from public, anon, authenticated;
revoke execute on function public.purge_stale_plan_change_drafts() from public, anon, authenticated;
revoke execute on function public.undo_plan_change(uuid) from public, anon;
revoke execute on function public.discard_plan_change_draft(uuid) from public, anon;

grant execute on function public.mcp_draft_plan_change(jsonb, uuid) to mcp_connector, service_role;
grant execute on function public.mcp_save_plan_change(uuid, boolean, boolean) to mcp_connector, service_role;
grant execute on function public.mcp_undo_plan_change(uuid) to mcp_connector, service_role;
grant execute on function public.purge_stale_plan_change_drafts() to service_role;
grant execute on function public.undo_plan_change(uuid) to authenticated, service_role;
grant execute on function public.discard_plan_change_draft(uuid) to authenticated, service_role;
