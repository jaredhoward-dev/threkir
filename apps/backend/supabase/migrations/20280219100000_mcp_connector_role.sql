-- A Claude connector's token reads only what the connector's tools read
-- (issue #1650, decisions § 3036).
--
-- Supabase Auth's OAuth server issues a connected client an ordinary
-- `role = authenticated` JWT that also carries `client_id`. Signed like a
-- first-party session, it opened PostgREST, Storage and Realtime with the
-- user's full power (GPS tracks, writes, deletes), and PostgREST kept
-- honouring it for up to an hour after the runner revoked the grant. The MCP
-- function's own checks (decisions § 3031) bound only the function.
--
--   * mcp_connector: a NOLOGIN role PostgREST may switch to, holding nothing
--     of `authenticated`'s. It gets SELECT on exactly the columns the MCP
--     function reads, no write privilege anywhere, nothing in Storage.
--   * private.custom_access_token_hook: Auth's custom access token hook. A
--     token whose claims carry a non-empty `client_id` leaves Auth with
--     `role = mcp_connector`; a first-party token is returned untouched. `aud`
--     stays `authenticated`: PostgREST and Auth both check it, and a
--     resource-bound audience is upstream's to add (supabase/auth#2610).
--   * Every table it reads carries a permissive AND a restrictive policy
--     `to mcp_connector`: the row is the token's user's own, and the token's
--     `session_id` is still a live `auth.sessions` row. Revoking the grant
--     deletes that row, so the next request reads nothing. The restrictive
--     twin is what keeps the existing `to public` policies (public runs, a
--     coach's athletes, club templates) from widening the role's reach.
--     food_log also needs the runner's health-data consent (§ 2514), read
--     through public.has_health_data_consent(), which the nutrition tool
--     calls too, and the `mcp_food_log` feature flag, which the tool reads
--     through public.mcp_food_log_enabled(): one gate for both.
--   * The training preferences come through public.mcp_training_prefs(), two
--     keys of the settings bag, because a grant on `user_settings.prefs` would
--     hand over the whole bag, health values included. The follow-along
--     sessions come through public.mcp_session_workouts() for the same reason:
--     `gym_workouts.metadata` also holds the gym runner's step results and
--     drafts, so the role holds no grant on it.
--   * The existing `to public` policies on those tables still run for this
--     role, so the closure block at the end grants the role EXECUTE on the
--     functions and SELECT on the columns those policies reference, and gives
--     every table they reach outside the read set a restrictive `false`
--     policy for this role.
--
-- The hook is enabled in config.toml for local and CI stacks; the hosted
-- project enables it in the dashboard (docs/ops/deployment.md) before the
-- OAuth server or MCP_CONNECTOR_ENABLED.
--
-- Lock: policies are catalogue-only ACCESS EXCLUSIVE on each table, held to
-- commit; the file scans nothing (docs/backend/migration_locks.md). The apply
-- script's 5 s lock_timeout retries the file rather than queueing behind a
-- long reader.

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'mcp_connector') then
    create role mcp_connector nologin noinherit;
  end if;
end;
$$;

grant mcp_connector to authenticator;
grant usage on schema public to mcp_connector;
grant usage on schema private to mcp_connector;

-- ─────────────────────────── The token hook ───────────────────────────

create or replace function private.custom_access_token_hook(event jsonb)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_claims jsonb := event -> 'claims';
begin
  if v_claims is null or jsonb_typeof(v_claims) <> 'object' then
    return event;
  end if;
  if coalesce(v_claims ->> 'client_id', '') = '' then
    return event;
  end if;
  return jsonb_set(event, '{claims,role}', to_jsonb('mcp_connector'::text));
end;
$$;

grant usage on schema private to supabase_auth_admin;
revoke execute on function private.custom_access_token_hook(jsonb) from public, anon, authenticated;
grant execute on function private.custom_access_token_hook(jsonb) to supabase_auth_admin;

-- ─────────────────────────── Row helpers ───────────────────────────

-- The token's session still exists. Auth deletes the row when the runner
-- revokes the grant or signs the session out.
create or replace function private.mcp_session_live()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from auth.sessions s
     where s.user_id = auth.uid()
       and s.id::text = nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'session_id'
       and (s.not_after is null or s.not_after > now())
  );
$$;

create or replace function private.mcp_owns_training_plan(p_plan_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.training_plans p
     where p.id = p_plan_id and p.user_id = auth.uid()
  );
$$;

create or replace function private.mcp_owns_plan_week(p_week_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.plan_weeks w
      join public.training_plans p on p.id = w.plan_id
     where w.id = p_week_id and p.user_id = auth.uid()
  );
$$;

create or replace function private.mcp_owns_session_plan(p_plan_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.session_plans s
     where s.id = p_plan_id and s.author_id = auth.uid()
  );
$$;

revoke execute on function private.mcp_session_live() from public, anon, authenticated;
revoke execute on function private.mcp_owns_training_plan(uuid) from public, anon, authenticated;
revoke execute on function private.mcp_owns_plan_week(uuid) from public, anon, authenticated;
revoke execute on function private.mcp_owns_session_plan(uuid) from public, anon, authenticated;
grant execute on function private.mcp_session_live() to mcp_connector;
grant execute on function private.mcp_owns_training_plan(uuid) to mcp_connector;
grant execute on function private.mcp_owns_plan_week(uuid) to mcp_connector;
grant execute on function private.mcp_owns_session_plan(uuid) to mcp_connector;

-- The caller's own health-data consent, for the connector's nutrition tool and
-- the food_log policy below. A no-argument function so it answers only for the
-- token's user; get_my_profile would hand the connector the whole profile.
create or replace function public.has_health_data_consent()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.user_profiles p
     where p.id = auth.uid() and p.health_data_consent_at is not null
  );
$$;

revoke execute on function public.has_health_data_consent() from public, anon;
grant execute on function public.has_health_data_consent() to authenticated, mcp_connector, service_role;

-- The food log gate (issue #1659, decisions § 3038). One switch governs both
-- the food_log policy below and the nutrition tool, so the column grant going
-- live with this migration opens nothing until prod_config.json turns
-- `mcp_food_log` on after its own sign-off. No migration writes the row, so
-- every environment starts closed; seed.sql opens it for local stacks and CI.
-- A missing row is off.
create or replace function private.mcp_food_log_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'mcp_food_log'),
    false
  );
$$;

revoke execute on function private.mcp_food_log_enabled() from public, anon, authenticated;
grant execute on function private.mcp_food_log_enabled() to mcp_connector, service_role;

-- The nutrition tool asks this before it registers list_food_log for a request.
create or replace function public.mcp_food_log_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.mcp_food_log_enabled();
$$;

revoke execute on function public.mcp_food_log_enabled() from public, anon, authenticated;
grant execute on function public.mcp_food_log_enabled() to mcp_connector, service_role;

-- ─────────────────────────── Training preferences ───────────────────────────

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
     and private.mcp_session_live();
$$;

revoke execute on function public.mcp_training_prefs() from public, anon, authenticated;
grant execute on function public.mcp_training_prefs() to mcp_connector, service_role;

-- ─────────────────────────── Follow-along sessions ───────────────────────────

-- The session tools' gym workouts, through a function rather than a grant on
-- `gym_workouts.metadata`: that bag also holds the gym runner's step results
-- and in-flight drafts (`gym_step_results`, `gym_session_draft`), and a column
-- grant cannot narrow it. Only the token's own session-linked workouts, and of
-- the bag only the three session keys. `p_workout_id` serves
-- get_workout_session; the window, plan and limit serve list_workout_sessions.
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
  step_results jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at, g.title, g.duration_s,
         g.metadata ->> 'session_plan_id',
         g.metadata -> 'session_adherence',
         g.metadata -> 'session_step_results'
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and g.metadata ->> 'session_plan_id' is not null
     and (p_workout_id is null or g.id = p_workout_id)
     and (p_from is null or g.started_at >= p_from)
     and (p_to is null or g.started_at < p_to)
     and (p_plan_id is null or g.metadata ->> 'session_plan_id' = p_plan_id)
   order by g.started_at desc
   limit least(greatest(coalesce(p_limit, 30), 1), 100);
$$;

revoke execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  to mcp_connector, service_role;

-- ─────────────────────────── Column grants ───────────────────────────

grant select (id, user_id, started_at, activity_type, distance_m, duration_s, elevation_gain_m, is_dnf, source)
  on public.runs to mcp_connector;

grant select (id, user_id, name, status, is_template, goal_event, goal_distance_m, goal_time_seconds,
              start_date, end_date, days_per_week, trimmed_at)
  on public.training_plans to mcp_connector;

grant select (id, plan_id, week_index, phase)
  on public.plan_weeks to mcp_connector;

grant select (id, week_id, scheduled_date, kind, target_distance_m, target_duration_seconds,
              target_pace_sec_per_km, pace_zone, race_name, race_priority, completed_at, skipped_at)
  on public.plan_workouts to mcp_connector;

grant select (user_id, distance, best_time_s, achieved_at, run_id)
  on public.personal_records to mcp_connector;

-- No `metadata`: the session keys come through mcp_session_workouts().
grant select (id, user_id, started_at, title, duration_s)
  on public.gym_workouts to mcp_connector;

grant select (id, author_id, title, discipline, equipment, est_duration_min, is_public, club_id, updated_at)
  on public.session_plans to mcp_connector;

grant select (id, plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s)
  on public.session_plan_blocks to mcp_connector;

grant select (id, plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue)
  on public.session_plan_items to mcp_connector;

grant select (id, user_id, started_at, meal_slot, item_name, calories, protein_g, carbs_g, fat_g)
  on public.food_log to mcp_connector;

-- ─────────────────────────── Policies ───────────────────────────

create policy "mcp connector reads own runs"
  on public.runs for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));
create policy "mcp connector reads only own runs"
  on public.runs as restrictive for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));

create policy "mcp connector reads own plans"
  on public.training_plans for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));
create policy "mcp connector reads only own plans"
  on public.training_plans as restrictive for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));

create policy "mcp connector reads own plan weeks"
  on public.plan_weeks for select to mcp_connector
  using (private.mcp_owns_training_plan(plan_id) and (select private.mcp_session_live()));
create policy "mcp connector reads only own plan weeks"
  on public.plan_weeks as restrictive for select to mcp_connector
  using (private.mcp_owns_training_plan(plan_id) and (select private.mcp_session_live()));

create policy "mcp connector reads own plan workouts"
  on public.plan_workouts for select to mcp_connector
  using (private.mcp_owns_plan_week(week_id) and (select private.mcp_session_live()));
create policy "mcp connector reads only own plan workouts"
  on public.plan_workouts as restrictive for select to mcp_connector
  using (private.mcp_owns_plan_week(week_id) and (select private.mcp_session_live()));

create policy "mcp connector reads own personal records"
  on public.personal_records for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));
create policy "mcp connector reads only own personal records"
  on public.personal_records as restrictive for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));

create policy "mcp connector reads own gym workouts"
  on public.gym_workouts for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));
create policy "mcp connector reads only own gym workouts"
  on public.gym_workouts as restrictive for select to mcp_connector
  using (user_id = (select auth.uid()) and (select private.mcp_session_live()));

create policy "mcp connector reads own session plans"
  on public.session_plans for select to mcp_connector
  using (author_id = (select auth.uid()) and (select private.mcp_session_live()));
create policy "mcp connector reads only own session plans"
  on public.session_plans as restrictive for select to mcp_connector
  using (author_id = (select auth.uid()) and (select private.mcp_session_live()));

create policy "mcp connector reads own session plan blocks"
  on public.session_plan_blocks for select to mcp_connector
  using (private.mcp_owns_session_plan(plan_id) and (select private.mcp_session_live()));
create policy "mcp connector reads only own session plan blocks"
  on public.session_plan_blocks as restrictive for select to mcp_connector
  using (private.mcp_owns_session_plan(plan_id) and (select private.mcp_session_live()));

create policy "mcp connector reads own session plan items"
  on public.session_plan_items for select to mcp_connector
  using (private.mcp_owns_session_plan(plan_id) and (select private.mcp_session_live()));
create policy "mcp connector reads only own session plan items"
  on public.session_plan_items as restrictive for select to mcp_connector
  using (private.mcp_owns_session_plan(plan_id) and (select private.mcp_session_live()));

create policy "mcp connector reads own food log"
  on public.food_log for select to mcp_connector
  using (
    user_id = (select auth.uid())
    and (select private.mcp_session_live())
    and (select public.has_health_data_consent())
    and (select private.mcp_food_log_enabled())
  );
create policy "mcp connector reads only own food log"
  on public.food_log as restrictive for select to mcp_connector
  using (
    user_id = (select auth.uid())
    and (select private.mcp_session_live())
    and (select public.has_health_data_consent())
    and (select private.mcp_food_log_enabled())
  );

-- ─────────────────────────── What the `to public` policies need ───────────────────────────

-- A select on a read-set table also runs that table's `to public` select
-- policies as mcp_connector, and Postgres checks EXECUTE on every function
-- and SELECT on every column of another table they reference, or the whole
-- read fails. pg_depend records exactly those references for a policy, so
-- this walks them to closure: each referenced table outside the read set gets
-- a restrictive `false` policy for this role (its rows stay out of reach),
-- and its own `to public` policies are walked in turn. A table without row
-- level security, or a view, would be readable in full, so it aborts the
-- migration instead. Functions in pg_catalog and auth keep their own grants.
do $$
declare
  v_read oid[] := array[
    'public.runs'::regclass, 'public.training_plans'::regclass, 'public.plan_weeks'::regclass,
    'public.plan_workouts'::regclass, 'public.personal_records'::regclass,
    'public.gym_workouts'::regclass, 'public.session_plans'::regclass,
    'public.session_plan_blocks'::regclass, 'public.session_plan_items'::regclass,
    'public.food_log'::regclass
  ]::oid[];
  v_queue oid[] := v_read;
  v_seen oid[] := '{}';
  v_rel oid;
  v_role oid := 'mcp_connector'::regrole::oid;
  r record;
begin
  while cardinality(v_queue) > 0 loop
    v_rel := v_queue[1];
    v_queue := v_queue[2:];
    continue when v_rel = any(v_seen);
    v_seen := v_seen || v_rel;

    if not exists (
      select 1 from pg_class c
       where c.oid = v_rel and c.relkind in ('r', 'p') and c.relrowsecurity
    ) then
      raise exception 'mcp_connector: % is reached by a policy but is not a table with row level security',
        v_rel::regclass;
    end if;

    if not (v_rel = any(v_read)) and not exists (
      select 1 from pg_policy
       where polrelid = v_rel and polname = 'mcp connector reads none'
    ) then
      execute format(
        'create policy "mcp connector reads none" on %s as restrictive for select to mcp_connector using (false)',
        v_rel::regclass
      );
    end if;

    for r in
      select distinct d.refclassid, d.refobjid, d.refobjsubid
        from pg_policy p
        join pg_depend d
          on d.classid = 'pg_policy'::regclass and d.objid = p.oid
       where p.polrelid = v_rel
         and p.polcmd in ('r', '*')
         and (0::oid = any(p.polroles) or v_role = any(p.polroles))
    loop
      if r.refclassid = 'pg_proc'::regclass then
        if exists (
          select 1 from pg_proc f
           where f.oid = r.refobjid
             and f.pronamespace not in ('pg_catalog'::regnamespace, 'auth'::regnamespace)
        ) then
          execute format('grant execute on function %s to mcp_connector', r.refobjid::regprocedure);
        end if;
      elsif r.refclassid = 'pg_class'::regclass and r.refobjid <> v_rel then
        if r.refobjsubid > 0 then
          execute format(
            'grant select (%I) on %s to mcp_connector',
            (select a.attname from pg_attribute a where a.attrelid = r.refobjid and a.attnum = r.refobjsubid),
            r.refobjid::regclass
          );
        end if;
        v_queue := v_queue || r.refobjid;
      end if;
    end loop;
  end loop;
end;
$$;

-- ──────────────── SECURITY DEFINER functions open through PUBLIC ────────────────
-- A function nobody revoked from PUBLIC is executable by every role, this one
-- included, and a SECURITY DEFINER one then runs past the role's grants with
-- the connector token's auth.uid(): clip_route_for_viewer would hand the
-- owner's token the route's whole line. Each such function in `public` and in
-- `private` keeps exactly the callers it had in practice (anon, authenticated,
-- service_role: the roles PostgREST and the policies that call them run as)
-- through explicit grants, and PUBLIC loses it. A trigger or event trigger
-- function needs no EXECUTE to fire, so it only loses PUBLIC. Auth calls one
-- private function, the token hook above, through its own explicit grant.
-- mcp_connector_role_test.sql fails when a later migration opens a new one
-- through PUBLIC.
--
-- After this block anon holds an EXPLICIT grant on each of these functions, so
-- a later migration that hardens one must revoke `from public, anon` (and
-- `authenticated` where meant) by name: `revoke … from public` alone no longer
-- withholds anything from anon (check_migration_function_revoke_noop.mjs).
do $$
declare
  f record;
begin
  for f in
    select p.oid::regprocedure as sig,
           p.prorettype in ('trigger'::regtype, 'event_trigger'::regtype) as is_trigger
      from pg_proc p
     where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
       and p.prosecdef
       and p.prokind = 'f'
       and (p.proacl is null or exists (
             select 1 from aclexplode(p.proacl) a
              where a.grantee = 0 and a.privilege_type = 'EXECUTE'))
  loop
    if not f.is_trigger then
      execute format('grant execute on function %s to anon, authenticated, service_role', f.sig);
    end if;
    execute format('revoke execute on function %s from public', f.sig);
  end loop;
end;
$$;
