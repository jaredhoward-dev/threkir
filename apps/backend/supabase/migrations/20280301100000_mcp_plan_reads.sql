-- The Claude connector reads the whole training plan: past and future
-- workouts, their notes and steps, which run completed each one, paused plans,
-- and who wrote the plan (issue #1672, decisions § 3105).
--
-- Two functions rather than wider column grants, the mcp_session_workouts()
-- pattern (decisions § 3036): PostgREST answers a connector token directly, so
-- whatever the connector must never return has to be missing from what the role
-- can read, not filtered in the Edge Function.
--
--   * `structure` is a jsonb bag a column grant cannot narrow, and an imported
--     or coach-written one may carry heart-rate targets. private.mcp_plan_steps
--     rebuilds it from the keys the recorder runs (expandWorkoutSteps), numbers
--     and known pace words only; every other key is dropped.
--   * `notes`, `pace_zone`, `race_name` and the plan's `name` are free text.
--     A name that mentions heart rate comes back null, flagged. One that mentions heart rate is
--     withheld WHOLE, with notes_withheld true: leaving out only the sentence
--     that names it would still send "keep it under 150" from the next one. Health-data
--     consent does not lift this, because the consent screen says the
--     connector never sees heart rate.
--   * `completed_run_id` may name a run from a source the connector leaves out
--     (EXCLUDED_RUN_SOURCES in functions/mcp/lib.ts). Its id, date and
--     distance come back null with completed_by_hidden_run true.
--   * Completion is completed_run_id or manually_completed, as
--     isWorkoutCompleted reads it; completed_at outlives a deleted run.
--   * written_by says whose words the plan holds without handing over the
--     coach's or author's user id. A source that was since deleted leaves no
--     trace, and such a plan reads as the runner's own.
--
-- Both answer only for auth.uid() while the grant's session lives. Plans are
-- the runner's own active and paused ones, never a template.
--
-- The role keeps the column SELECT it had on `training_plans.name` and
-- `plan_workouts.pace_zone` / `.race_name` (20280219100000), because the `mcp`
-- function deployed before this release reads them directly until the same
-- release redeploys it; revoking them would make its plan and race tools fail
-- in between. Instead a restrictive policy hides from the role every plan
-- whose name, and every workout whose pace zone or race name, mentions heart
-- rate, so a direct PostgREST read returns no such text in those three
-- columns at any point (the role has no grant on notes or steps at all). The
-- cost falls on the deployed function until it is replaced: it silently loses
-- those whole plans and workouts, so its totals and countdowns can read low
-- and a matching plan name reads as no plan (docs/ops/releasing.md). The
-- definer functions below are not subject to the policies and screen the text
-- themselves.
--
-- Temporary: the backend release after the one carrying this migration, once
-- the new `mcp` function is live, revokes the role's column grants on
-- training_plans.name and plan_workouts.pace_zone / race_name and drops both
-- policies (docs/product/followups.md, "Drop the connector's heart-rate row
-- policies").
--
-- Lock: CREATE POLICY takes a brief ACCESS EXCLUSIVE on training_plans and
-- plan_workouts and scans nothing; the rest is functions and grants
-- (docs/backend/migration_locks.md).

create or replace function private.mcp_mentions_heart_rate(p_text text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  -- "1 hr easy" is a length of time and "keep HR under 150" is not, so hours
  -- are taken out before the abbreviations are looked for. An hour count is 0
  -- to 24 with no letter or digit against it, which leaves "Z2 HR" and
  -- "150 HR" as heart rate; "zone 2 HR" is read before the hours go.
  with t as (
    select lower(normalize(coalesce(p_text, ''), nfkc)) as s
  ), h as (
    select s,
           regexp_replace(
             s,
             '(^|[^[:alnum:].,])((\d{1,2}\s*[-–/]\s*)?([01]?\d|2[0-4])([.,]\d+)?|an?|half|per|one|two|three|four|five|six)[\s-]*hrs?(?![[:alpha:]])',
             '\1 ', 'g'
           ) as no_hours
      from t
  )
  select s ~ 'heart[\s-]*(rate|beat|rhythm|zone)'
      or s ~ 'beats?\s*(per|a|/)\s*min'
      or s ~ 'zon[ea]s?\s*\d(\s*[-–/]\s*\d)?\s*hr(?![[:alnum:]])'
      or s ~ '(^|[^[:alpha:]])(bpm|ppm|lpm|pulse|puls|pulso|pouls|pulsation|pulsaci|pulsaç|latido|battement|batimento|maf|karvonen)'
      or s ~ '(herzfrequen|herzschl|ruhepuls|maximalpuls|maxpuls|fr[eé]quence\s*card|frecuencia\s*card|frequência\s*card|frequencia\s*card)'
      or s ~ '(card[iíì]a[cq]|心拍|脈拍|心拍数)'
      or no_hours ~ '(^|[^[:alpha:]])(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|fc)(max|máx|m|r)?(?![[:alpha:]])'
    from h;
$$;

create or replace function private.mcp_plan_step(p_block jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_block) = 'object' then
    nullif(jsonb_strip_nulls(jsonb_build_object(
      'distance_m', case when jsonb_typeof(p_block -> 'distance_m') = 'number' then p_block -> 'distance_m' end,
      'duration_s', case when jsonb_typeof(p_block -> 'duration_s') = 'number' then p_block -> 'duration_s' end,
      'pace_sec_per_km', case when jsonb_typeof(p_block -> 'pace_sec_per_km') = 'number' then p_block -> 'pace_sec_per_km' end,
      'pace', case when p_block ->> 'pace' in ('easy', 'jog', 'walk', 'marathon', 'tempo', 'interval', 'repetition')
                   then p_block -> 'pace' end
    )), '{}'::jsonb)
  end;
$$;

-- The two shapes expandWorkoutSteps reads, as one: repeats always comes back
-- as {count, rep, recovery}.
create or replace function private.mcp_plan_steps(p_structure jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_structure) = 'object' then
    jsonb_strip_nulls(jsonb_build_object(
      'warmup', private.mcp_plan_step(p_structure -> 'warmup'),
      'repeats', case when jsonb_typeof(p_structure -> 'repeats') = 'object' then
        jsonb_build_object(
          'count', case when jsonb_typeof(p_structure -> 'repeats' -> 'count') = 'number'
                        then p_structure -> 'repeats' -> 'count' end,
          'rep', private.mcp_plan_step(
            case when jsonb_typeof(p_structure -> 'repeats' -> 'rep') = 'object'
                 then p_structure -> 'repeats' -> 'rep'
                 else p_structure -> 'repeats' end),
          'recovery', private.mcp_plan_step(
            case when jsonb_typeof(p_structure -> 'repeats' -> 'rep') = 'object'
                 then p_structure -> 'repeats' -> 'recovery'
                 else jsonb_build_object(
                   'distance_m', p_structure -> 'repeats' -> 'recovery_distance_m',
                   'duration_s', p_structure -> 'repeats' -> 'recovery_duration_s',
                   'pace_sec_per_km', p_structure -> 'repeats' -> 'recovery_pace_sec_per_km',
                   'pace', p_structure -> 'repeats' -> 'recovery_pace') end)
        ) end,
      'steady', private.mcp_plan_step(p_structure -> 'steady'),
      'cooldown', private.mcp_plan_step(p_structure -> 'cooldown')
    ))
  end;
$$;

revoke execute on function private.mcp_mentions_heart_rate(text) from public, anon, authenticated;
revoke execute on function private.mcp_plan_step(jsonb) from public, anon, authenticated;
revoke execute on function private.mcp_plan_steps(jsonb) from public, anon, authenticated;

-- The connector's one hidden-source rule (EXCLUDED_RUN_SOURCES in
-- functions/mcp/lib.ts). Its home is 20280302100000_mcp_run_reads, which runs
-- after this file and re-creates it with the same body; it is created here too
-- because mcp_plan_workouts below calls it.
create or replace function private.mcp_source_hidden(p_source text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_source in ('healthkit', 'healthconnect', 'strava', 'garmin');
$$;

revoke execute on function private.mcp_source_hidden(text) from public, anon, authenticated;

-- Whose words a plan holds, for every connector reply that says so.
-- 20280312100000 re-creates it with 'connected_app', once a connected app can
-- draft a plan.
create or replace function private.plan_written_by(p_plan_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select case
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

create or replace function public.mcp_training_plans()
returns table (
  id uuid,
  name text,
  status text,
  goal_event text,
  goal_distance_m double precision,
  goal_time_seconds integer,
  start_date date,
  end_date date,
  trimmed_at timestamptz,
  paused_at timestamptz,
  written_by text
)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id,
         case when not private.mcp_mentions_heart_rate(p.name) then p.name end,
         p.status::text, p.goal_event::text, p.goal_distance_m::double precision,
         p.goal_time_seconds, p.start_date, p.end_date, p.trimmed_at, p.paused_at,
         private.plan_written_by(p.id)
    from public.training_plans p
   where p.user_id = auth.uid()
     and private.mcp_session_live()
     and p.status in ('active', 'paused')
     and not p.is_template
   order by p.start_date, p.id;
$$;

create or replace function public.mcp_plan_workouts(
  p_plan_ids uuid[],
  p_from date,
  p_to date,
  p_race_only boolean default false
)
returns table (
  id uuid,
  plan_id uuid,
  week_index integer,
  phase text,
  scheduled_date date,
  kind text,
  target_distance_m double precision,
  target_duration_seconds integer,
  target_pace_sec_per_km integer,
  target_pace_end_sec_per_km integer,
  target_rpe_min integer,
  target_rpe_max integer,
  pace_zone text,
  race_name text,
  race_name_withheld boolean,
  race_priority text,
  notes text,
  notes_withheld boolean,
  steps jsonb,
  completed boolean,
  completed_run_id uuid,
  completed_run_started_at timestamptz,
  completed_run_distance_m double precision,
  completed_by_hidden_run boolean,
  skipped boolean,
  edited_by_coach boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select wo.id, w.plan_id, w.week_index::integer, w.phase::text, wo.scheduled_date, wo.kind::text,
         wo.target_distance_m::double precision, wo.target_duration_seconds::integer,
         wo.target_pace_sec_per_km::integer, wo.target_pace_end_sec_per_km::integer,
         wo.target_rpe_min::integer, wo.target_rpe_max::integer,
         case when not private.mcp_mentions_heart_rate(wo.pace_zone) then wo.pace_zone end,
         case when not private.mcp_mentions_heart_rate(wo.race_name) then wo.race_name end,
         private.mcp_mentions_heart_rate(wo.race_name),
         wo.race_priority,
         case when not private.mcp_mentions_heart_rate(wo.notes) then nullif(btrim(wo.notes), '') end,
         private.mcp_mentions_heart_rate(wo.notes),
         private.mcp_plan_steps(wo.structure),
         wo.completed_run_id is not null or wo.manually_completed,
         r.id, r.started_at, r.distance_m::double precision,
         wo.completed_run_id is not null and r.id is null,
         wo.skipped_at is not null,
         wo.updated_by is not null and wo.updated_by <> p.user_id
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
    left join public.runs r
      on r.id = wo.completed_run_id
     and r.user_id = p.user_id
     and not private.mcp_source_hidden(r.source)
   where p.user_id = auth.uid()
     and private.mcp_session_live()
     and p.status in ('active', 'paused')
     and not p.is_template
     and w.plan_id = any (p_plan_ids)
     and wo.scheduled_date between p_from and p_to
     and (not coalesce(p_race_only, false) or wo.kind = 'race')
   order by wo.scheduled_date, wo.id
   limit 1000;
$$;

revoke execute on function public.mcp_training_plans() from public, anon, authenticated;
revoke execute on function public.mcp_plan_workouts(uuid[], date, date, boolean) from public, anon, authenticated;
set local lock_timeout = '5s';

grant execute on function private.mcp_mentions_heart_rate(text) to mcp_connector;

create policy "mcp connector reads no plan named for heart rate"
  on public.training_plans as restrictive for select to mcp_connector
  using (not private.mcp_mentions_heart_rate(name));
create policy "mcp connector reads no workout text naming heart rate"
  on public.plan_workouts as restrictive for select to mcp_connector
  using (not private.mcp_mentions_heart_rate(pace_zone) and not private.mcp_mentions_heart_rate(race_name));

grant execute on function public.mcp_training_plans() to mcp_connector, service_role;
grant execute on function public.mcp_plan_workouts(uuid[], date, date, boolean) to mcp_connector, service_role;
