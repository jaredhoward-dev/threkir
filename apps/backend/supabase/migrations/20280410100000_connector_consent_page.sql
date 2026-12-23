-- A connected app gets only what the consent page it was approved on listed
-- (issue #1684 P0.6, decisions § 3189).
--
-- The page at /oauth/consent has been published in three versions, and each
-- names more than the one before:
--
--   1  web@1.42.0: run summaries, weekly totals, the plan and its upcoming
--      workouts, races, records, follow-along sessions, a food log of five
--      figures, and session plan writes.
--   2  web@1.43.0: adds moving pace, splits, laps, typed-in runs and what was
--      left out, the plan's past workouts, steps, notes and completion, goals,
--      gym workouts and routines, the whole food log with water and targets,
--      and the gym, goal, food correction and plan change writes.
--   3  the wording of decisions § 3157, for things not built yet.
--
--   * private.connector_consent_pages holds the version per runner and OAuth
--     client. The only writer is public.record_connector_consent(), which the
--     consent page calls in the runner's own session when they press Allow. It
--     takes the client from the authorization Auth has just approved for that
--     runner, never from an argument, and refuses a token with a `client_id`;
--     mcp_connector may not execute it.
--   * The row carries the consent's `granted_at` and counts only while Auth
--     still holds that same grant, unrevoked. So a denial records nothing, a
--     removed app's row is dead, and an app approved again without a new
--     record is back to version 1.
--   * private.mcp_consent_page() is the calling token's version. No row, a dead
--     row, or a version this database does not know reads as 1, the oldest.
--   * private.mcp_first_page_listing() says which version first listed each
--     capability; private.mcp_page_lists() is the one check, false for a
--     capability nobody registered. A new connector read or write names a
--     capability here; mcp_consent_page_test.sql walks the catalogue and fails
--     for one that does not.
--
-- Where page 1 listed part of what a function answers, the rest comes back null
-- and the past workouts are left out. Row policies cannot hide a column per
-- app, so a table holding anything page 1 did not name needs page 2 whole:
-- training_plans, plan_weeks and plan_workouts (page 1 still reads them through
-- the two plan functions), gym_workouts, and food_log. Food reads and writes,
-- and every training write, therefore start at page 2. No released switch is on
-- for them, so nobody loses anything they had.
--
-- Every function below the helpers is its latest definition (the migration
-- named above it) with only the page check added; `create or replace` keeps
-- its owner and grants.
--
-- Lock: a new table and functions; each new policy takes a brief ACCESS
-- EXCLUSIVE on its table and scans nothing (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create table private.connector_consent_pages (
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id uuid not null,
  page_version integer not null check (page_version >= 1),
  granted_at timestamptz not null,
  approved_at timestamptz not null default now(),
  primary key (user_id, client_id)
);

comment on table private.connector_consent_pages is
  'The consent page version a runner pressed Allow on, per OAuth client. Written only by '
  'public.record_connector_consent(); counts only while auth.oauth_consents holds the grant with the same '
  'granted_at, unrevoked (decisions § 3189).';

alter table private.connector_consent_pages enable row level security;
revoke all on private.connector_consent_pages from public, anon, authenticated;

-- CONSENT_PAGE_VERSION in apps/web/src/lib/oauth/consent.ts; consent.test.ts
-- fails when the two differ.
create or replace function private.mcp_newest_consent_page()
returns integer
language sql
immutable
set search_path = ''
as $$
  select 3;
$$;

revoke execute on function private.mcp_newest_consent_page() from public, anon, authenticated;

-- TOOL_PAGES in functions/mcp/consent_page.ts says the same per tool.
create or replace function private.mcp_first_page_listing(p_capability text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case p_capability
    when 'preferences' then 1
    when 'runs' then 1
    when 'plan' then 1
    when 'records' then 1
    when 'sessions' then 1
    when 'session_plan_write' then 1
    when 'run_detail' then 2
    when 'plan_detail' then 2
    when 'goals' then 2
    when 'gym' then 2
    when 'food' then 2
    when 'training_write' then 2
    when 'goal_write' then 2
    when 'gym_write' then 2
    when 'food_write' then 2
  end;
$$;

revoke execute on function private.mcp_first_page_listing(text) from public, anon, authenticated;

create or replace function private.mcp_consent_page()
returns integer
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_page integer;
begin
  select c.page_version into v_page
    from private.connector_consent_pages c
    join auth.oauth_consents g
      on g.user_id = c.user_id
     and g.client_id = c.client_id
     and g.granted_at = c.granted_at
     and g.revoked_at is null
   where c.user_id = auth.uid()
     and c.client_id::text = private.request_client_id()
     and c.page_version <= private.mcp_newest_consent_page();
  return coalesce(v_page, 1);
exception when undefined_table or undefined_column then
  return 1;
end;
$$;

revoke execute on function private.mcp_consent_page() from public, anon, authenticated;

create or replace function private.mcp_page_lists(p_capability text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(private.mcp_consent_page() >= private.mcp_first_page_listing(p_capability), false);
$$;

comment on function private.mcp_page_lists(text) is
  'Whether the consent page the calling app was approved on listed a capability. False for a capability '
  'private.mcp_first_page_listing() does not name (decisions § 3189).';

revoke execute on function private.mcp_page_lists(text) from public, anon, authenticated;
grant execute on function private.mcp_page_lists(text) to mcp_connector;

create or replace function private.mcp_require_page(p_capability text)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.mcp_page_lists(p_capability) then
    raise exception 'The Threkir page the runner approved this app on did not list this. They can connect the app again and choose Allow on the Threkir page that opens.'
      using errcode = 'MCPF1';
  end if;
end;
$$;

revoke execute on function private.mcp_require_page(text) from public, anon, authenticated;

-- The mcp function asks this once a request, to word a refusal.
create or replace function public.mcp_consent_page()
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select private.mcp_consent_page();
$$;

revoke execute on function public.mcp_consent_page() from public, anon, authenticated;
grant execute on function public.mcp_consent_page() to mcp_connector, service_role;

-- ─────────────────────────── The runner's approval ───────────────────────────

-- Auth has marked the authorization approved, for the runner who is signed in,
-- before the page calls this: by the Allow button, or by itself for an app
-- approved before, whose finished redirect the page holds back until Allow.
create or replace function public.record_connector_consent(p_authorization_id text, p_page_version integer)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_client uuid;
  v_granted_at timestamptz;
begin
  if v_uid is null or private.request_client_id() is not null then
    raise exception 'record_connector_consent: only the runner''s own session may record an approval'
      using errcode = '42501';
  end if;
  if p_page_version is null or p_page_version not between 1 and private.mcp_newest_consent_page() then
    raise exception 'record_connector_consent: unknown consent page version' using errcode = '22023';
  end if;

  select g.client_id, g.granted_at into v_client, v_granted_at
    from auth.oauth_authorizations a
    join auth.oauth_consents g
      on g.user_id = a.user_id and g.client_id = a.client_id and g.revoked_at is null
   where a.authorization_id = p_authorization_id
     and a.user_id = v_uid
     and a.status::text = 'approved';
  if not found then
    raise exception 'record_connector_consent: no approved request of yours has that id' using errcode = '42501';
  end if;

  insert into private.connector_consent_pages as c (user_id, client_id, page_version, granted_at, approved_at)
  values (v_uid, v_client, p_page_version, v_granted_at, now())
  on conflict (user_id, client_id) do update
    set page_version = excluded.page_version,
        granted_at = excluded.granted_at,
        approved_at = excluded.approved_at;
end;
$$;

comment on function public.record_connector_consent(text, integer) is
  'Records the consent page version the signed-in runner pressed Allow on. The app comes from the approved '
  'authorization, not from the caller; a connected app''s token is refused (decisions § 3189).';

revoke execute on function public.record_connector_consent(text, integer) from public, anon;
grant execute on function public.record_connector_consent(text, integer) to authenticated;

-- ─────────────────────────── Tables ───────────────────────────

create policy "mcp connector reads what its consent page listed"
  on public.runs as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('runs')));
create policy "mcp connector reads what its consent page listed"
  on public.training_plans as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('plan_detail')));
create policy "mcp connector reads what its consent page listed"
  on public.plan_weeks as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('plan_detail')));
create policy "mcp connector reads what its consent page listed"
  on public.plan_workouts as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('plan_detail')));
create policy "mcp connector reads what its consent page listed"
  on public.personal_records as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('records')));
create policy "mcp connector reads what its consent page listed"
  on public.gym_workouts as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('gym')));
create policy "mcp connector reads what its consent page listed"
  on public.session_plans as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('sessions')));
create policy "mcp connector reads what its consent page listed"
  on public.session_plan_blocks as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('sessions')));
create policy "mcp connector reads what its consent page listed"
  on public.session_plan_items as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('sessions')));
create policy "mcp connector reads what its consent page listed"
  on public.food_log as restrictive for select to mcp_connector
  using ((select private.mcp_page_lists('food')));

-- ─────────────────────────── Functions ───────────────────────────

-- From 20280219100000_mcp_connector_role.sql.
create or replace function public.mcp_training_prefs()
returns table (week_start_day text, time_zone text)
language sql
stable
security definer
set search_path = ''
as $$
  select s.prefs ->> 'week_start_day', s.prefs ->> 'time_zone'
    from public.user_settings s
   where s.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('preferences');
$$;

-- From 20280306110000_mcp_session_plan_round_trip.sql.
create or replace function public.mcp_session_workouts(
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_plan_id text default null,
  p_workout_id uuid default null,
  p_limit integer default 30
)
returns table (
  id uuid,
  started_at timestamptz,
  title text,
  duration_s integer,
  plan_id text,
  adherence jsonb,
  step_results jsonb,
  checkin jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at, g.title, g.duration_s,
         g.metadata ->> 'session_plan_id',
         g.metadata -> 'session_adherence',
         g.metadata -> 'session_step_results',
         case when public.has_health_data_consent()
              then g.metadata -> 'session_checkin'
         end
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('sessions')
     and g.metadata ->> 'session_plan_id' is not null
     and (p_workout_id is null or g.id = p_workout_id)
     and (p_from is null or g.started_at >= p_from)
     and (p_to is null or g.started_at < p_to)
     and (p_plan_id is null or g.metadata ->> 'session_plan_id' = p_plan_id)
   order by g.started_at desc
   limit least(greatest(coalesce(p_limit, 30), 1), 101);
$$;

-- From 20280306110000_mcp_session_plan_round_trip.sql.
create or replace function public.mcp_session_plan_usage()
returns table (plan_id text, last_followed_at timestamptz, times_followed integer)
language sql
stable
security definer
set search_path = ''
as $$
  select g.metadata ->> 'session_plan_id', max(g.started_at), count(*)::integer
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('sessions')
     and g.metadata ->> 'session_plan_id' is not null
   group by 1
   order by 2 desc;
$$;

-- From 20280301100000_mcp_plan_reads.sql.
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
         case when private.mcp_page_lists('plan_detail') then p.goal_time_seconds end, p.start_date, p.end_date, p.trimmed_at, p.paused_at,
         case when private.mcp_page_lists('plan_detail') then private.plan_written_by(p.id) else 'unknown' end
    from public.training_plans p
   where p.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('plan')
     and p.status in ('active', 'paused')
     and not p.is_template
   order by p.start_date, p.id;
$$;

-- From 20280315100000_mcp_gym.sql.
create or replace function public.mcp_gym_workouts(
  p_from timestamptz,
  p_to timestamptz,
  p_limit integer default 20
)
returns table (
  id uuid,
  started_at timestamptz,
  title text,
  title_withheld boolean,
  notes text,
  notes_withheld boolean,
  duration_s integer,
  set_count integer,
  volume_kg double precision,
  from_routine_id uuid,
  sets jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at,
         case when not private.mcp_mentions_heart_rate(g.title) then nullif(btrim(g.title), '') end,
         private.mcp_mentions_heart_rate(g.title),
         case when not private.mcp_mentions_heart_rate(g.notes) then nullif(btrim(g.notes), '') end,
         private.mcp_mentions_heart_rate(g.notes),
         g.duration_s::integer, g.set_count::integer, g.volume_kg::double precision,
         case when g.metadata ->> 'routine_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              then (g.metadata ->> 'routine_id')::uuid end,
         coalesce((
           select jsonb_agg(jsonb_build_object(
                    'exercise', s.exercise_name,
                    'set_type', s.set_type,
                    'reps', s.reps,
                    'weight_kg', s.weight_kg,
                    'rpe', s.rpe,
                    'duration_s', s.duration_s) order by s.set_index, s.id)
             from public.gym_sets s
            where s.workout_id = g.id
         ), '[]'::jsonb)
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('gym')
     and g.started_at >= p_from
     and g.started_at < p_to
     and not (g.metadata ? 'session_plan_id')
     and not (g.metadata ? 'gym_session_draft')
   order by g.started_at desc, g.id
   limit least(greatest(coalesce(p_limit, 20), 1), 50) + 1;
$$;

-- From 20280315100000_mcp_gym.sql.
create or replace function public.mcp_gym_routines()
returns table (
  id uuid,
  title text,
  title_withheld boolean,
  notes text,
  notes_withheld boolean,
  exercise_count integer,
  made_by_claude boolean,
  is_public_template boolean,
  updated_at timestamptz,
  exercises jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id,
         case when not private.mcp_mentions_heart_rate(r.title) then r.title end,
         private.mcp_mentions_heart_rate(r.title),
         case when not private.mcp_mentions_heart_rate(r.notes) then nullif(btrim(r.notes), '') end,
         private.mcp_mentions_heart_rate(r.notes),
         r.exercise_count::integer,
         exists (select 1 from private.mcp_gym_routine_requests q
                  where q.user_id = r.author_id and q.routine_id = r.id),
         r.is_public_template,
         r.last_modified_at,
         coalesce((
           select jsonb_agg(jsonb_build_object(
                    'name', e.exercise_name,
                    'modality', e.modality,
                    'superset_group', e.superset_group,
                    'notes', case when not private.mcp_mentions_heart_rate(e.notes) then e.notes end,
                    'sets', coalesce((
                      select jsonb_agg(jsonb_build_object(
                               'set_type', s.set_type,
                               'reps_min', s.target_reps_min,
                               'reps_max', s.target_reps_max,
                               'weight_kg', s.target_weight_kg,
                               'percent_1rm', s.target_percent_1rm,
                               'rpe', s.target_rpe,
                               'rest_s', s.rest_s,
                               'duration_s', s.target_duration_s,
                               'distance_m', s.target_distance_m) order by s.set_index, s.id)
                        from public.gym_routine_sets s
                       where s.routine_exercise_id = e.id), '[]'::jsonb))
                  order by e.position, e.superset_order nulls first, e.id)
             from public.gym_routine_exercises e
            where e.routine_id = r.id
         ), '[]'::jsonb)
    from public.gym_routines r
   where r.author_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('gym')
     and r.club_id is null
   order by r.last_modified_at desc, r.id
   limit 101;
$$;

-- From 20280301100000_mcp_plan_reads.sql.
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
  with page as materialized (
    select private.mcp_page_lists('plan_detail') as detail,
           private.athlete_local_date(
             (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = auth.uid()), now()) as today
  )
  select wo.id, w.plan_id, w.week_index::integer, w.phase::text, wo.scheduled_date, wo.kind::text,
         wo.target_distance_m::double precision, wo.target_duration_seconds::integer,
         wo.target_pace_sec_per_km::integer, wo.target_pace_end_sec_per_km::integer,
         wo.target_rpe_min::integer, wo.target_rpe_max::integer,
         case when not private.mcp_mentions_heart_rate(wo.pace_zone) then wo.pace_zone end,
         case when not private.mcp_mentions_heart_rate(wo.race_name) then wo.race_name end,
         private.mcp_mentions_heart_rate(wo.race_name),
         wo.race_priority,
         case when page.detail and not private.mcp_mentions_heart_rate(wo.notes) then nullif(btrim(wo.notes), '') end,
         page.detail and private.mcp_mentions_heart_rate(wo.notes),
         case when page.detail then private.mcp_plan_steps(wo.structure) end,
         case when page.detail then wo.completed_run_id is not null or wo.manually_completed end,
         r.id, r.started_at, r.distance_m::double precision,
         case when page.detail then wo.completed_run_id is not null and r.id is null end,
         wo.skipped_at is not null,
         case when page.detail then wo.updated_by is not null and wo.updated_by <> p.user_id end
    from page
   cross join public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
    left join public.runs r
      on r.id = wo.completed_run_id
     and r.user_id = p.user_id
     and not private.mcp_source_hidden(r.source)
     and page.detail
   where p.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('plan')
     and (page.detail or wo.kind = 'race' or wo.scheduled_date >= page.today)
     and p.status in ('active', 'paused')
     and not p.is_template
     and w.plan_id = any (p_plan_ids)
     and wo.scheduled_date between p_from and p_to
     and (not coalesce(p_race_only, false) or wo.kind = 'race')
   order by wo.scheduled_date, wo.id
   limit 1000;
$$;

-- From 20280302100000_mcp_run_reads.sql.
create or replace function public.mcp_personal_records()
returns table (
  distance text,
  best_time_s integer,
  achieved_at timestamptz,
  entered_by_hand boolean,
  faster_hidden boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  with page as materialized (
    select private.mcp_page_lists('run_detail') as detail
  ),
  candidates as (
    select c.*, private.mcp_source_hidden(c.source) as hidden
      from page
     cross join private.personal_record_candidates(auth.uid()) c
     where (select private.mcp_session_live())
       and (select private.mcp_page_lists('records'))
       and (page.detail or not private.mcp_source_hidden(c.source))
  ),
  best as (
    select distinct on (c.distance) c.distance, c.run_id, c.time_s, c.achieved_at
      from candidates c
     where not c.hidden
     order by c.distance, c.time_s, c.achieved_at, c.run_id
  ),
  hidden_best as (
    select c.distance, min(c.time_s) as time_s
      from candidates c
     where c.hidden
     group by c.distance
  )
  select coalesce(b.distance, h.distance),
         b.time_s,
         b.achieved_at,
         case when page.detail then private.mcp_run_entered_by_hand(r.metadata) end,
         case when page.detail then h.time_s is not null and (b.time_s is null or h.time_s < b.time_s) end
    from best b
    full join hidden_best h on h.distance = b.distance
   cross join page
    left join public.runs r on r.id = b.run_id
   order by 1;
$$;

-- From 20280302100000_mcp_run_reads.sql.
create or replace function public.mcp_hidden_run_counts(p_from date, p_to date)
returns table (week_start date, hidden_count integer)
language sql
stable
security definer
set search_path = ''
as $$
  with prefs as (
    select (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = auth.uid()) as tz,
           coalesce((select s.prefs ->> 'week_start_day' from public.user_settings s where s.user_id = auth.uid()), 'monday')
             = 'sunday' as sunday
  ),
  hidden as (
    select private.athlete_local_date(p.tz, r.started_at) as day, p.sunday
      from public.runs r
     cross join prefs p
     where r.user_id = auth.uid()
       and (select private.mcp_session_live())
       and (select private.mcp_page_lists('run_detail'))
       and private.mcp_source_hidden(r.source)
       -- A day either side covers every zone's offset from UTC.
       and r.started_at >= ((greatest(p_from, p_to - 200) - 1)::timestamp at time zone 'UTC')
       and r.started_at < ((p_to + 2)::timestamp at time zone 'UTC')
  )
  select h.day - case when h.sunday then extract(dow from h.day)::integer
                      else extract(isodow from h.day)::integer - 1 end,
         count(*)::integer
    from hidden h
   where h.day between greatest(p_from, p_to - 200) and p_to
   group by 1
   order by 1;
$$;

-- From 20280302100000_mcp_run_reads.sql.
create or replace function public.mcp_marked_done_workouts(p_from date, p_to date)
returns table (scheduled_date date, kind text, target_distance_m double precision)
language sql
stable
security definer
set search_path = ''
as $$
  select wo.scheduled_date, wo.kind::text, wo.target_distance_m::double precision
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
   where p.user_id = auth.uid()
     and (select private.mcp_session_live())
     and (select private.mcp_page_lists('plan_detail'))
     and not p.is_template
     and wo.manually_completed
     and wo.completed_run_id is null
     and wo.scheduled_date between greatest(p_from, p_to - 200) and p_to
   order by wo.scheduled_date;
$$;

-- From 20280302100000_mcp_run_reads.sql.
create or replace function public.mcp_hand_entered_runs(p_run_ids uuid[])
returns table (run_id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id
    from public.runs r
   where r.id = any(p_run_ids)
     and r.user_id = auth.uid()
     and (select private.mcp_session_live())
     and (select private.mcp_page_lists('run_detail'))
     and not private.mcp_source_hidden(r.source)
     and private.mcp_run_entered_by_hand(r.metadata);
$$;

-- From 20280302100000_mcp_run_reads.sql.
create or replace function public.mcp_run_laps(p_run_id uuid)
returns table (lap jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'index', e.value -> 'index',
           'start_offset_s', e.value -> 'start_offset_s',
           'distance_m', e.value -> 'distance_m',
           'duration_s', e.value -> 'duration_s')
    from public.runs r
   cross join lateral jsonb_array_elements(
           case when jsonb_typeof(r.metadata -> 'laps') = 'array' then r.metadata -> 'laps' else '[]'::jsonb end
         ) with ordinality as e(value, ord)
   where r.id = p_run_id
     and r.user_id = auth.uid()
     and (select private.mcp_session_live())
     and (select private.mcp_page_lists('run_detail'))
     and not private.mcp_source_hidden(r.source)
     and jsonb_typeof(e.value) = 'object'
   order by e.ord
   limit 200;
$$;

-- From 20280320100300_run_motion_functions.sql.
create or replace function public.mcp_run_motion(p_run_ids uuid[])
returns table (run_id uuid, moving_time_s integer, splits_km jsonb, splits_mi jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  select m.run_id, m.moving_time_s, m.splits_km, m.splits_mi
    from public.run_motion m
    join public.runs r on r.id = m.run_id
   where r.id = any (p_run_ids[1:100])
     and r.user_id = auth.uid()
     and (select private.mcp_session_live())
     and (select private.mcp_page_lists('run_detail'))
     and not private.mcp_source_hidden(r.source)
     and m.track_url = r.track_url
     and m.track_version is not distinct from public.runs_track_object_version(r.track_url);
$$;

-- From 20280305100000_mcp_food_corrections.sql.
create or replace function public.mcp_nutrition_targets(p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_tz text;
  v_from timestamptz;
  v_to timestamptz;
  v_hidden integer;
  v_targets jsonb;
  v_food record;
  v_budget jsonb := '{}';
  v_unknown jsonb := '[]';
  v_key text;
  v_target numeric;
  v_eaten numeric;
  v_missing integer;
begin
  if v_uid is null or not private.mcp_session_live() or not private.mcp_food_log_enabled()
     or not private.mcp_page_lists('food')
     or not private.health_data_consented(v_uid) then
    return null;
  end if;
  v_tz := coalesce((select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = v_uid), 'UTC');
  begin
    perform now() at time zone v_tz;
  exception when invalid_parameter_value then
    v_tz := 'UTC';
  end;
  if p_day is null or p_day > (now() at time zone v_tz)::date + 1 then
    raise exception 'the day can be at most tomorrow' using errcode = 'MCPV1';
  end if;
  v_from := p_day::timestamp at time zone v_tz;
  v_to := (p_day + 1)::timestamp at time zone v_tz;

  select count(*)::integer into v_hidden from public.runs r
   where r.user_id = v_uid and r.started_at >= v_from and r.started_at < v_to
     and private.mcp_source_hidden(r.source);

  v_targets := private.nutrition_day_targets(jsonb_build_object(
    'day', p_day,
    'weight_kg', (select b.weight_kg from public.body_metrics b where b.user_id = v_uid order by b.recorded_at desc limit 1),
    'height_cm', (select u.height_cm from public.user_profiles u where u.id = v_uid),
    'age_years', (select case when a between 0 and 120 then a end
                    from (select extract(year from age((now() at time zone 'UTC')::date, u.date_of_birth))::integer as a
                            from public.user_profiles u where u.id = v_uid) x),
    'sex', (select u.gender from public.user_profiles u where u.id = v_uid),
    'activity_level', (select s.prefs ->> 'nutrition_activity_level' from public.user_settings s where s.user_id = v_uid),
    'goal', (select s.prefs ->> 'nutrition_goal' from public.user_settings s where s.user_id = v_uid),
    'run_distances_m', (select coalesce(jsonb_agg(r.distance_m order by r.started_at, r.id), '[]') from public.runs r
                         where r.user_id = v_uid and r.started_at >= v_from and r.started_at < v_to
                           and not private.mcp_source_hidden(r.source)),
    'hidden_activities', v_hidden,
    'gym_sessions', (select coalesce(jsonb_agg(jsonb_build_object(
                       'duration_s', g.duration_s,
                       'session_plan_id', g.metadata ->> 'session_plan_id',
                       'session_discipline', g.metadata ->> 'session_discipline') order by g.started_at, g.id), '[]')
                       from public.gym_workouts g
                      where g.user_id = v_uid and g.started_at >= v_from and g.started_at < v_to),
    'plans', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', a.id, 'start_date', a.start_date, 'end_date', a.end_date, 'status', a.status,
                'created_at', a.created_at,
                'target_calories', n.target_calories, 'target_protein_g', n.target_protein_g,
                'target_carbs_g', n.target_carbs_g, 'target_fat_g', n.target_fat_g,
                'training_calories', n.training_calories, 'training_carbs_g', n.training_carbs_g)), '[]')
                from public.nutrition_plan_assignments a
                join public.nutrition_plans n on n.id = a.plan_id
               where a.client_id = v_uid and a.start_date <= p_day)));

  select count(*)::integer as entries,
         count(*) filter (where f.is_estimate)::integer as estimated,
         round(coalesce(sum(f.calories), 0)) as calories, count(*) filter (where f.calories is null)::integer as calories_missing,
         round(coalesce(sum(f.protein_g), 0)) as protein_g, count(*) filter (where f.protein_g is null)::integer as protein_g_missing,
         round(coalesce(sum(f.carbs_g), 0)) as carbs_g, count(*) filter (where f.carbs_g is null)::integer as carbs_g_missing,
         round(coalesce(sum(f.fat_g), 0)) as fat_g, count(*) filter (where f.fat_g is null)::integer as fat_g_missing
    into v_food
    from public.food_log f
   where f.user_id = v_uid and f.started_at >= v_from and f.started_at < v_to;

  if v_targets ->> 'source' is null then
    v_unknown := (select jsonb_agg(jsonb_build_object('value', 'targets', 'reason', x.m))
                    from jsonb_array_elements_text(v_targets -> 'missing') as x(m));
  end if;
  foreach v_key in array array['calories', 'protein_g', 'carbs_g', 'fat_g'] loop
    v_target := (v_targets ->> v_key)::numeric;
    v_eaten := (to_jsonb(v_food) ->> v_key)::numeric;
    v_missing := (to_jsonb(v_food) ->> (v_key || '_missing'))::integer;
    if v_target is null then
      v_budget := v_budget || jsonb_build_object(v_key, null);
      if v_targets ->> 'source' is not null then
        v_unknown := v_unknown || jsonb_build_object('value', v_key || '.target', 'reason', 'not_in_nutrition_plan');
      end if;
    else
      v_budget := v_budget || jsonb_build_object(v_key, jsonb_build_object(
        'target', v_target,
        'eaten_at_least', v_eaten,
        'left', case when v_missing > 0 then null else v_target - v_eaten end,
        'left_at_most', v_target - v_eaten,
        'entries_missing', v_missing));
      if v_missing > 0 then
        v_unknown := v_unknown || jsonb_build_object('value', v_key || '.left', 'reason', 'entries_without_value',
                                                     'entries', v_missing);
      end if;
    end if;
  end loop;

  return jsonb_build_object(
    'date', p_day,
    'time_zone', v_tz,
    'source', v_targets -> 'source',
    'targets', case when v_targets ->> 'source' is null then null else v_budget end,
    'unknown', v_unknown,
    'hidden_activities', v_hidden,
    'entry_count', v_food.entries,
    'estimated_entries', v_food.estimated);
end;
$$;

-- From 20280318100000_water_intake.sql.
create or replace function public.mcp_water_intake(p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() or not private.mcp_food_log_enabled()
     or not private.mcp_page_lists('food')
     or not private.health_data_consented(v_uid) then
    return null;
  end if;
  if p_day is null then
    raise exception 'a day is needed' using errcode = 'MCPV1';
  end if;
  return jsonb_build_object(
    'date', p_day,
    'drunk_ml', (select w.ml from public.water_intake w where w.user_id = v_uid and w.day = p_day)
  );
end;
$$;

-- From 20280405100100_mcp_goal_title_screening.sql.
create or replace function public.mcp_get_goals()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_prefs jsonb;
  v_plans jsonb;
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;

  perform private.mcp_require_page('goals');

  select s.prefs into v_prefs from public.user_settings s where s.user_id = v_uid;
  v_prefs := coalesce(v_prefs, '{}'::jsonb);

  select coalesce(jsonb_agg(jsonb_build_object(
           'plan_id', p.id,
           'name', case when not private.mcp_mentions_heart_rate(p.name) then p.name end,
           'goal_event', p.goal_event,
           'goal_distance_m', p.goal_distance_m,
           'goal_time_seconds', p.goal_time_seconds,
           'start_date', p.start_date,
           'end_date', p.end_date,
           'paused', p.status = 'paused' or p.paused_at is not null,
           'written_by', private.plan_written_by(p.id)
         ) order by p.end_date, p.id), '[]'::jsonb)
    into v_plans
    from public.training_plans p
   where p.user_id = v_uid
     and p.status in ('active', 'paused')
     and not p.is_template;

  return jsonb_build_object(
    'weekly_goal_m',
      case when jsonb_typeof(v_prefs -> 'weekly_mileage_goal_m') = 'number'
                and (v_prefs ->> 'weekly_mileage_goal_m')::numeric > 0
           then round((v_prefs ->> 'weekly_mileage_goal_m')::numeric) end,
    'run_goals',
      case when jsonb_typeof(v_prefs -> 'run_goals') = 'object'
           then (select coalesce(jsonb_object_agg(g.key, private.mcp_screen_run_goal(g.value)), '{}'::jsonb)
                   from jsonb_each(v_prefs -> 'run_goals') g)
           else '{}'::jsonb end,
    'week_start_day', v_prefs ->> 'week_start_day',
    'time_zone', v_prefs ->> 'time_zone',
    'plans', v_plans
  );
end;
$$;

-- From 20280405100100_mcp_goal_title_screening.sql.
create or replace function public.mcp_set_goals(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_saves_a_day constant integer := 30;
  c_goals_a_call constant integer := 10;
  c_goals_held constant integer := 30;
  c_max_weekly_m constant integer := 804672;
  v_uid uuid := auth.uid();
  v_key text;
  v_prev_md5 text;
  v_request text;
  v_md5 text;
  v_done jsonb;
  v_problem text;
  v_allowed boolean;
  v_retry integer;
  v_prefs jsonb;
  v_goals jsonb;
  v_held numeric;
  v_new numeric;
  v_expected numeric;
  v_weekly boolean := false;
  v_changes jsonb := '{}'::jsonb;
  v_run_goals jsonb;
  v_undo jsonb := '{}'::jsonb;
  v_undo_goals jsonb := '{}'::jsonb;
  v_goal_rows jsonb := '[]'::jsonb;
  v_after jsonb;
  v_after_goals jsonb;
  v_reply jsonb;
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_goal_write_enabled() then
    raise exception 'Changing your goals from a connected app is not switched on.' using errcode = 'MCPF1';
  end if;

  perform private.mcp_require_page('goal_write');

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'The change must be an object.' using errcode = 'MCPV1';
  end if;
  for v_key in select jsonb_object_keys(payload) loop
    if v_key not in ('request_id', 'runner_agreed', 'weekly_goal_m', 'expected_weekly_goal_m', 'run_goals') then
      raise exception 'A goal change has no field "%".', v_key using errcode = 'MCPV1';
    end if;
  end loop;

  if jsonb_typeof(payload -> 'request_id') is distinct from 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id is required: 8 to 64 letters, digits, - or _, such as a UUID.' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_md5 := md5((payload - 'request_id')::text);
  perform pg_advisory_xact_lock(hashtextextended('mcp_set_goals:' || v_uid || ':' || v_request, 0));
  select w.payload_md5, w.reply into v_prev_md5, v_done
    from private.mcp_goal_writes w
   where w.user_id = v_uid and w.request_id = v_request;
  if v_done is not null then
    if v_prev_md5 <> v_md5 then
      raise exception 'request_id % was already used for a different change; use a new one.', v_request
        using errcode = 'MCPV1';
    end if;
    return v_done || jsonb_build_object('repeated', true);
  end if;

  if (payload -> 'runner_agreed') is distinct from 'true'::jsonb then
    raise exception 'Show the runner the change and ask first; send runner_agreed: true only after they say yes.'
      using errcode = 'MCPV1';
  end if;
  if not (payload ? 'weekly_goal_m') and not (payload ? 'run_goals') then
    raise exception 'Nothing to change: send weekly_goal_m, run_goals or both.' using errcode = 'MCPV1';
  end if;

  if payload ? 'weekly_goal_m' then
    v_weekly := true;
    if jsonb_typeof(payload -> 'weekly_goal_m') = 'null' then
      v_new := null;
    elsif jsonb_typeof(payload -> 'weekly_goal_m') <> 'number'
          or (payload ->> 'weekly_goal_m')::numeric < 100
          or (payload ->> 'weekly_goal_m')::numeric > c_max_weekly_m then
      raise exception 'weekly_goal_m is metres a week, from 100 to % (500 miles), or null to remove the goal.', c_max_weekly_m
        using errcode = 'MCPV1';
    else
      v_new := round((payload ->> 'weekly_goal_m')::numeric);
    end if;
    if not (payload ? 'expected_weekly_goal_m') then
      raise exception 'expected_weekly_goal_m is required with weekly_goal_m: the weekly goal get_goals last returned, or null when there was none.'
        using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(payload -> 'expected_weekly_goal_m') = 'null' then
      v_expected := null;
    elsif jsonb_typeof(payload -> 'expected_weekly_goal_m') = 'number' then
      v_expected := round((payload ->> 'expected_weekly_goal_m')::numeric);
    else
      raise exception 'expected_weekly_goal_m is metres, or null.' using errcode = 'MCPV1';
    end if;
  elsif payload ? 'expected_weekly_goal_m' then
    raise exception 'expected_weekly_goal_m goes with weekly_goal_m.' using errcode = 'MCPV1';
  end if;

  if payload ? 'run_goals' then
    if jsonb_typeof(payload -> 'run_goals') <> 'object' then
      raise exception 'run_goals is an object of goal id to goal, or to null to remove one.' using errcode = 'MCPV1';
    end if;
    if (select count(*) from jsonb_object_keys(payload -> 'run_goals')) = 0 then
      raise exception 'run_goals names no goal.' using errcode = 'MCPV1';
    end if;
    if (select count(*) from jsonb_object_keys(payload -> 'run_goals')) > c_goals_a_call then
      raise exception 'At most % goals in one change.', c_goals_a_call using errcode = 'MCPV1';
    end if;
    for v_key in select jsonb_object_keys(payload -> 'run_goals') loop
      v_problem := private.mcp_run_goal_problem(v_key, payload -> 'run_goals' -> v_key);
      if v_problem is not null then
        raise exception '%', v_problem using errcode = 'MCPV1';
      end if;
    end loop;
    v_run_goals := payload -> 'run_goals';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_goal_write_day', c_saves_a_day, 86400) c;
  if not coalesce(v_allowed, false) then
    raise exception 'Goals can be changed from a connected app % times a day; try again in % minutes.',
      c_saves_a_day, greatest(1, ceil(coalesce(v_retry, 60) / 60.0))
      using errcode = 'MCPL1';
  end if;

  select s.prefs into v_prefs from public.user_settings s where s.user_id = v_uid for update;
  v_prefs := coalesce(v_prefs, '{}'::jsonb);
  v_goals := case when jsonb_typeof(v_prefs -> 'run_goals') = 'object' then v_prefs -> 'run_goals' else '{}'::jsonb end;
  v_held := case when jsonb_typeof(v_prefs -> 'weekly_mileage_goal_m') = 'number'
                      and (v_prefs ->> 'weekly_mileage_goal_m')::numeric > 0
                 then round((v_prefs ->> 'weekly_mileage_goal_m')::numeric) end;

  if v_weekly then
    if v_expected is distinct from v_held then
      raise exception 'The weekly goal changed since you read it: it is now %. Read the goals again and ask the runner.',
        coalesce(v_held::text || ' m', 'not set') using errcode = 'MCPV1';
    end if;
    if v_new is distinct from v_held then
      v_undo := v_undo || jsonb_build_object('weekly_goal_m', v_held, 'expected_weekly_goal_m', v_new);
      if v_held is null then
        v_changes := v_changes || jsonb_build_object('new_weekly_goal', jsonb_build_object(
          'id', 'weekly',
          'distance_m', v_new,
          'entry', jsonb_build_object('period', 'week', 'distance_m', v_new),
          'extras', case
                      when v_run_goals ? 'weekly' then nullif(v_run_goals -> 'weekly', 'null'::jsonb)
                      when jsonb_typeof(v_goals -> 'weekly') = 'object' then v_goals -> 'weekly'
                    end,
          'if_taken', 'keep'));
      else
        v_changes := v_changes || jsonb_build_object('weekly_mileage_goal_m', v_new);
      end if;
    end if;
  end if;

  if v_run_goals is not null then
    for v_key in select jsonb_object_keys(v_run_goals) loop
      if private.mcp_screen_run_goal(v_goals -> v_key) is distinct from (v_goals -> v_key) then
        raise exception 'Goal "%" has a title a connected app cannot see, so it can only be changed or removed in the Threkir app.', v_key
          using errcode = 'MCPV1';
      end if;
    end loop;
    for v_key in select jsonb_object_keys(v_run_goals) loop
      if (v_run_goals -> v_key) is distinct from coalesce(v_goals -> v_key, 'null'::jsonb) then
        v_undo_goals := v_undo_goals || jsonb_build_object(v_key, coalesce(v_goals -> v_key, 'null'::jsonb));
      end if;
    end loop;
    if v_undo_goals <> '{}'::jsonb then
      v_changes := v_changes || jsonb_build_object('run_goals', v_run_goals);
      v_undo := v_undo || jsonb_build_object('run_goals', v_undo_goals);
    end if;
  end if;

  if v_changes = '{}'::jsonb then
    v_after := v_prefs;
  else
    v_after := public.merge_my_settings(v_changes);
  end if;
  v_after_goals := case when jsonb_typeof(v_after -> 'run_goals') = 'object' then v_after -> 'run_goals' else '{}'::jsonb end;
  if (select count(*) from jsonb_object_keys(v_after_goals)) > c_goals_held then
    raise exception 'A runner can hold at most % goals; remove one first.', c_goals_held using errcode = 'MCPV1';
  end if;

  for v_key in select jsonb_object_keys(v_undo_goals) loop
    v_goal_rows := v_goal_rows || jsonb_build_object(
      'id', v_key,
      'before', v_goals -> v_key,
      'after', v_after_goals -> v_key);
  end loop;

  v_reply := jsonb_build_object(
    'changed', v_undo <> '{}'::jsonb,
    'weekly_goal_m_before', v_held,
    'weekly_goal_m',
      case when jsonb_typeof(v_after -> 'weekly_mileage_goal_m') = 'number'
                and (v_after ->> 'weekly_mileage_goal_m')::numeric > 0
           then round((v_after ->> 'weekly_mileage_goal_m')::numeric) end,
    'goals', v_goal_rows,
    'undo', case when v_undo = '{}'::jsonb then null else v_undo end,
    'repeated', false);

  delete from private.mcp_goal_writes w where w.user_id = v_uid and w.created_at < now() - interval '1 day';
  insert into private.mcp_goal_writes (user_id, request_id, payload_md5, reply)
  values (v_uid, v_request, v_md5, v_reply);

  return v_reply;
end;
$$;

-- From 20280327100000_mcp_refusals_any_connected_app.sql.
create or replace function private.mcp_food_write_gate()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_food_write_enabled() or not private.mcp_food_log_enabled() then
    raise exception 'Logging food from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('food_write');
  if not private.health_data_consented(auth.uid()) then
    raise exception 'Turn on health data consent in Threkir to log food from a connected app.'
      using errcode = 'MCPF1';
  end if;
end;
$$;

-- From 20280327100000_mcp_refusals_any_connected_app.sql.
create or replace function private.mcp_gym_write_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_gym_write_enabled() then
    raise exception 'Creating gym routines from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('gym_write');
  return v_uid;
end;
$$;

-- From 20280327100000_mcp_refusals_any_connected_app.sql.
create or replace function private.mcp_plan_write_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_plan_write_enabled() then
    raise exception 'Changing session plans from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('session_plan_write');
  return v_uid;
end;
$$;

-- From 20280327100000_mcp_refusals_any_connected_app.sql.
create or replace function private.mcp_training_write_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_training_write_enabled() then
    raise exception 'Changing your training from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('training_write');
  return v_uid;
end;
$$;

-- ─────────────────────────── Data export ───────────────────────────

-- From 20280319110000_export_connected_apps.sql, with the page each app was
-- approved on. New columns change the return type, so it is dropped first.
drop function public.export_connected_apps(uuid);

create function public.export_connected_apps(p_user_id uuid)
returns table (
  id uuid,
  client_id uuid,
  client_name text,
  scopes text,
  granted_at timestamptz,
  revoked_at timestamptz,
  consent_page_version integer,
  consent_page_approved_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return query
    select oc.id, oc.client_id, nullif(btrim(c.client_name), ''), oc.scopes::text, oc.granted_at, oc.revoked_at,
           p.page_version, p.approved_at
      from auth.oauth_consents oc
      left join auth.oauth_clients c on c.id = oc.client_id
      left join private.connector_consent_pages p on p.user_id = oc.user_id and p.client_id = oc.client_id
     where oc.user_id = p_user_id;
exception when undefined_table or undefined_column then
  return;
end;
$$;

revoke execute on function public.export_connected_apps(uuid) from public, anon, authenticated;
grant execute on function public.export_connected_apps(uuid) to service_role;

comment on function public.export_connected_apps(uuid) is
  'The data export''s connected apps: one row per consent the subject gave an OAuth app in Supabase Auth, removed ones included with revoked_at, and the consent page version they approved it on, null when none was recorded. Service role only (issue #1672 N6, #1684 P0.6).';
