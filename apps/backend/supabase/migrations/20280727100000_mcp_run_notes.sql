-- A connected app reads the titles and notes of the runner's runs, as a choice
-- the runner makes for each app (issue #1684 P4.1b, decisions § 3550). Behind
-- the `mcp_run_notes` switch, which no migration turns on.
--
--   * private.connector_run_notes holds the choice per runner and OAuth client,
--     beside the approval it was made for. No row means no. The only writer is
--     public.set_connector_run_notes(), in the runner's own session; a token
--     with a `client_id` is refused and mcp_connector may not execute it.
--   * Removing an app clears its row. If Auth renews a grant without a removal,
--     the choice no longer matches the approval and reads as no, so connecting
--     again never turns it on.
--   * While the switch is off nobody can set or list the choice: both raise
--     feature_not_supported (0A000), as the level functions do for theirs
--     (20280426100000). A yes stored before the switch went off again stops
--     counting, because the read asks the switch first.
--   * public.mcp_list_run_notes(p_limit, p_before): the runner's own runs that
--     have a title or a note, newest first. It needs the switch, a consent page
--     that listed 'run_notes' (4, the newest, whose text names it) and the
--     app's choice. Runs from a source the connector never reads are left out
--     (private.mcp_source_hidden). A title or note that mentions heart rate is
--     null with its `_held_back` true (private.mcp_mentions_heart_rate), and
--     `held_back` counts the runs that had one. mcp_connector still holds no
--     SELECT on runs.metadata.
--   * Every refusal is a fixed sentence, so nothing of a title or note is in an
--     error either.
--   * public.export_connected_apps also returns the choice.
--
-- Replaced, each from its latest definition: public.mcp_tool_flags and
-- private.mcp_capability_reads (20280527100000), private.mcp_first_page_listing
-- (20280625100000), private.oauth_consent_app_connected and
-- public.export_connected_apps (20280426100000).
--
-- SQLSTATE: MCPF1 switched off, revoked, not on the approved page or not
-- allowed by the runner.
--
-- Lock: a new table and functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

-- ─────────────────────────── The choice ───────────────────────────

create table private.connector_run_notes (
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id uuid not null,
  allowed boolean not null,
  granted_at timestamptz not null,
  set_at timestamptz not null default now(),
  primary key (user_id, client_id)
);

comment on table private.connector_run_notes is
  'Whether a runner lets each connected app read the titles and notes of their runs. Written only by '
  'public.set_connector_run_notes(); no row means no (decisions § 3550).';

alter table private.connector_run_notes enable row level security;
revoke all on private.connector_run_notes from public, anon, authenticated;

-- ─────────────────────────── Switch and consent page ───────────────────────────

create or replace function private.mcp_run_notes_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_run_notes', auth.uid());
$$;

revoke execute on function private.mcp_run_notes_enabled() from public, anon, authenticated;
grant execute on function private.mcp_run_notes_enabled() to service_role;

-- As 20280527100000, plus run_notes.
create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, private.feature_flag_on_for(n.flag, auth.uid()))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('gear', 'mcp_gear'),
      ('gear_edit', 'mcp_gear_edit'),
      ('goal_write', 'mcp_goal_write'),
      ('gym_log_write', 'mcp_gym_log_write'),
      ('gym_write', 'mcp_gym_write'),
      ('own_data_write', 'mcp_own_data_write'),
      ('plan_upkeep', 'mcp_plan_upkeep'),
      ('plan_write', 'mcp_plan_write'),
      ('race_write', 'mcp_race_write'),
      ('run_notes', 'mcp_run_notes'),
      ('saved_meals', 'mcp_saved_meals'),
      ('saved_routes', 'mcp_saved_routes'),
      ('settings', 'mcp_settings'),
      ('training_load_read', 'mcp_training_load_read'),
      ('training_write', 'mcp_training_write'),
      ('water_write', 'mcp_water_write')
    ) as n(key, flag);
$$;

-- From 20280625100000, plus run_notes. Page 4 is the newest, and its text
-- names the titles and notes of runs.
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
    when 'gear' then 3
    when 'gear_write' then 3
    when 'gear_edit' then 3
    when 'gym_log_write' then 3
    when 'training_load' then 3
    when 'saved_routes' then 3
    when 'plan_upkeep' then 3
    when 'own_data_write' then 3
    when 'race_calendar' then 3
    when 'race_write' then 3
    when 'saved_meals' then 3
    when 'saved_meal_log' then 3
    when 'water_write' then 3
    when 'settings' then 3
    when 'manual_run_undo' then 4
    when 'run_notes' then 4
  end;
$$;

-- From 20280527100000, plus run_notes, so an app the runner made read-only can
-- still be let read them.
create or replace function private.mcp_capability_reads(p_capability text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_capability in (
    'preferences', 'runs', 'run_detail', 'plan', 'plan_detail', 'records', 'sessions', 'goals', 'gym', 'food',
    'training_load', 'saved_routes', 'race_calendar', 'saved_meals', 'gear', 'settings', 'run_notes'
  ), false);
$$;

-- ─────────────────────────── The runner's choice ───────────────────────────

create or replace function private.connector_run_notes_caller(p_function text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or private.request_client_id() is not null then
    raise exception '%: only the runner''s own session may do this', p_function using errcode = '42501';
  end if;
  if not private.mcp_run_notes_enabled() then
    raise exception '%: run titles and notes for connected apps are not switched on', p_function
      using errcode = 'feature_not_supported';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.connector_run_notes_caller(text) from public, anon, authenticated;

create or replace function public.list_connector_run_notes()
returns table (client_id uuid, run_notes_allowed boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := private.connector_run_notes_caller('list_connector_run_notes');
begin
  return query
    select g.client_id, coalesce(n.allowed and n.granted_at = g.granted_at, false)
      from auth.oauth_consents g
      left join private.connector_run_notes n
        on n.user_id = g.user_id
       and n.client_id = g.client_id
     where g.user_id = v_uid
       and g.revoked_at is null
     order by g.client_id;
exception when undefined_table or undefined_column then
  return;
end;
$$;

comment on function public.list_connector_run_notes() is
  'The apps the signed-in runner has connected now and whether each may read the titles and notes of their runs; '
  'false when they never chose. Raises feature_not_supported while mcp_run_notes is off; a connected app''s own '
  'token is refused (decisions § 3550).';

revoke execute on function public.list_connector_run_notes() from public, anon;
grant execute on function public.list_connector_run_notes() to authenticated;

create or replace function public.set_connector_run_notes(p_client_id uuid, p_allowed boolean)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.connector_run_notes_caller('set_connector_run_notes');
  v_granted_at timestamptz;
begin
  if p_allowed is null then
    raise exception 'set_connector_run_notes: the choice is true or false' using errcode = '22023';
  end if;

  -- Locked, so a removal at the same moment clears the row this writes.
  select g.granted_at into v_granted_at
    from auth.oauth_consents g
   where g.user_id = v_uid and g.client_id = p_client_id and g.revoked_at is null
     for share;
  if not found then
    raise exception 'set_connector_run_notes: no app of yours with that id is connected' using errcode = '42501';
  end if;

  insert into private.connector_run_notes as n (user_id, client_id, allowed, granted_at, set_at)
  values (v_uid, p_client_id, p_allowed, v_granted_at, now())
  on conflict (user_id, client_id) do update
    set allowed = excluded.allowed,
        granted_at = excluded.granted_at,
        set_at = excluded.set_at;
end;
$$;

comment on function public.set_connector_run_notes(uuid, boolean) is
  'Sets whether one connected app of the signed-in runner may read the titles and notes of their runs. Raises '
  'feature_not_supported while mcp_run_notes is off; a connected app''s own token is refused (decisions § 3550).';

revoke execute on function public.set_connector_run_notes(uuid, boolean) from public, anon;
grant execute on function public.set_connector_run_notes(uuid, boolean) to authenticated;

-- Whether the calling app holds the runner's yes for the approval in force.
-- False when Auth's grants cannot be read.
create or replace function private.mcp_run_notes_allowed()
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return exists (
    select 1
      from private.connector_run_notes n
      join auth.oauth_consents g
        on g.user_id = n.user_id
       and g.client_id = n.client_id
       and g.granted_at = n.granted_at
       and g.revoked_at is null
     where n.user_id = auth.uid()
       and n.client_id::text = private.request_client_id()
       and n.allowed);
exception when undefined_table or undefined_column then
  return false;
end;
$$;

revoke execute on function private.mcp_run_notes_allowed() from public, anon, authenticated;

-- ─────────────────────────── Read ───────────────────────────

create or replace function public.mcp_list_run_notes(p_limit integer default 20, p_before timestamptz default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_body jsonb;
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_run_notes_enabled() then
    raise exception 'Run titles and notes are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('run_notes');
  if not private.mcp_run_notes_allowed() then
    raise exception 'The runner has not allowed this app to read the titles and notes of their runs. Only they can change that, in Threkir under Settings, Integrations, Connected apps.'
      using errcode = 'MCPF1';
  end if;

  -- The next page is asked for by time alone, so a page never ends between
  -- runs that started at the same instant: the rest of them (at most 100) ride
  -- along past p_limit.
  with worded as not materialized (
    select r.id, r.started_at, t.title, t.notes
      from public.runs r
     cross join lateral (
       select nullif(btrim(case when jsonb_typeof(r.metadata -> 'title') = 'string' then r.metadata ->> 'title' end), '') as title,
              nullif(btrim(case when jsonb_typeof(r.metadata -> 'notes') = 'string' then r.metadata ->> 'notes' end), '') as notes) t
     where r.user_id = v_uid
       and not private.mcp_source_hidden(r.source)
       and (t.title is not null or t.notes is not null)
  ), page as (
    select w.id, w.started_at, w.title, w.notes
      from worded w
     where p_before is null or w.started_at < p_before
     order by w.started_at desc, w.id
     limit v_limit
  ), edge as (
    select min(p.started_at) as edge_at from page p having count(*) = v_limit
  ), ties as (
    select w.id, w.started_at, w.title, w.notes
      from worded w
      join edge e on w.started_at = e.edge_at
     where w.id not in (select p.id from page p)
     order by w.id
     limit 100
  ), listed as (
    select * from page
    union all
    select * from ties
  ), numbered as (
    select l.*, row_number() over (order by l.started_at desc, l.id) as n,
           l.title is not null and private.mcp_mentions_heart_rate(l.title) as title_held,
           l.notes is not null and private.mcp_mentions_heart_rate(l.notes) as notes_held
      from listed l
  )
  select jsonb_build_object(
           'runs', coalesce(jsonb_agg(jsonb_build_object(
             'run_id', s.id,
             'started_at', s.started_at,
             'title', case when not s.title_held then left(s.title, 200) end,
             'title_held_back', s.title_held,
             'notes', case when not s.notes_held then left(s.notes, 2000) end,
             'notes_held_back', s.notes_held,
             'notes_cut_short', not s.notes_held and coalesce(char_length(s.notes) > 2000, false))
             order by s.n), '[]'::jsonb),
           'held_back', count(*) filter (where s.title_held or s.notes_held),
           'more', coalesce((select exists (select 1 from worded w where w.started_at < e.edge_at) from edge e), false))
    into v_body
    from numbered s;
  return v_body;
end;
$$;

comment on function public.mcp_list_run_notes(integer, timestamptz) is
  'The titles and notes of the calling runner''s own runs for a connected app the runner allowed to read them, '
  'newest first; runs that started at the same instant as the last one of a page come with it. A title or note that mentions heart rate is null and counted in held_back. Refused while '
  'mcp_run_notes is off (decisions § 3550).';

revoke execute on function public.mcp_list_run_notes(integer, timestamptz) from public, anon, authenticated;
grant execute on function public.mcp_list_run_notes(integer, timestamptz) to mcp_connector, service_role;

-- ─────────────────────────── Removal and export ───────────────────────────

-- From 20280426100000_connector_app_levels.sql, plus clearing the choice about
-- run notes when the app is removed.
create or replace function private.oauth_consent_app_connected()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  begin
    if new.revoked_at is null
       and (tg_op = 'INSERT' or old.revoked_at is not null) then
      perform private.enqueue_app_connected_notice(new.user_id, new.client_id::text, new.granted_at);
    end if;
  exception when others then
    -- SQLSTATE only: the message text can carry row values (PII rule).
    raise warning 'oauth_consent_app_connected failed: %', sqlstate;
  end;
  begin
    if new.revoked_at is not null then
      delete from private.connector_app_levels l
       where l.user_id = new.user_id and l.client_id = new.client_id;
    end if;
  exception when others then
    raise warning 'oauth_consent_app_connected: level not cleared: %', sqlstate;
  end;
  begin
    if new.revoked_at is not null then
      delete from private.connector_run_notes n
       where n.user_id = new.user_id and n.client_id = new.client_id;
    end if;
  exception when others then
    raise warning 'oauth_consent_app_connected: run notes choice not cleared: %', sqlstate;
  end;
  return new;
end;
$$;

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
  consent_page_approved_at timestamptz,
  change_level text,
  change_level_set_at timestamptz,
  run_notes_allowed boolean,
  run_notes_set_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return query
    select oc.id, oc.client_id, nullif(btrim(c.client_name), ''), oc.scopes::text, oc.granted_at, oc.revoked_at,
           p.page_version, p.approved_at, l.level, l.set_at, n.allowed, n.set_at
      from auth.oauth_consents oc
      left join auth.oauth_clients c on c.id = oc.client_id
      left join private.connector_consent_pages p on p.user_id = oc.user_id and p.client_id = oc.client_id
      left join private.connector_app_levels l on l.user_id = oc.user_id and l.client_id = oc.client_id
      left join private.connector_run_notes n on n.user_id = oc.user_id and n.client_id = oc.client_id
     where oc.user_id = p_user_id;
exception when undefined_table or undefined_column then
  return;
end;
$$;

revoke execute on function public.export_connected_apps(uuid) from public, anon, authenticated;
grant execute on function public.export_connected_apps(uuid) to service_role;

comment on function public.export_connected_apps(uuid) is
  'The data export''s connected apps: one row per consent the subject gave an OAuth app in Supabase Auth, removed ones included with revoked_at, the consent page version they approved it on, null when none was recorded, how much they last let it change and whether they last let it read run titles and notes, each null when they never chose. Service role only (issue #1672 N6, #1684 P0.6, P3.2 and P4.1b).';
