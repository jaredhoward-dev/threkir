-- How much each connected app may change, as the runner sets it
-- (issue #1684 P3.2, decisions § 3216).
--
--   read  look only: every write and every undo is refused
--   add   add new things and undo what it added. No row means this, what the
--         consent pages described before there was a choice.
--   edit  also edit and delete. Only for an app approved on a page that
--         offered it, and only while Auth holds that same grant.
--
--   * private.connector_app_levels holds the choice per runner and OAuth
--     client, beside the consent page version. The only writer is
--     public.set_connector_level(), in the runner's own session; a token with a
--     `client_id` is refused and mcp_connector may not execute it.
--   * Removing an app clears its row. If Auth renews a grant without a removal,
--     'edit' falls back to 'add' and 'read' stays, so nothing is ever raised by
--     connecting again.
--   * private.mcp_require_page() asks the level for every capability that is
--     not a read. Every write gate and public.mcp_set_goals() already call it,
--     so none of them is redefined. mcp_app_levels_test.sql calls every
--     volatile function the role can execute as a read-only app and fails for
--     one that does not refuse.
--   * While `connected_app_levels` is off nobody can set a level, so no row
--     exists and every app reads as 'add', as before. If it is switched off
--     again, 'edit' stops counting and 'read' still holds.
--
-- Functions replaced, each from its latest definition: private.mcp_app_level and
-- private.mcp_require_level (20280422190000), private.mcp_require_page and
-- public.export_connected_apps (20280410100000),
-- private.oauth_consent_app_connected (20280319100000).
--
-- Lock: a new table and functions only.

set local lock_timeout = '5s';

create table private.connector_app_levels (
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id uuid not null,
  level text not null check (level in ('read', 'add', 'edit')),
  granted_at timestamptz not null,
  set_at timestamptz not null default now(),
  primary key (user_id, client_id)
);

comment on table private.connector_app_levels is
  'How much a runner lets each connected app change: read, add or edit. Written only by '
  'public.set_connector_level(); no row means add (decisions § 3216).';

alter table private.connector_app_levels enable row level security;
revoke all on private.connector_app_levels from public, anon, authenticated;

create or replace function private.connected_app_levels_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('connected_app_levels', auth.uid());
$$;

revoke execute on function private.connected_app_levels_enabled() from public, anon, authenticated;

-- The first consent page that offered 'edit'.
create or replace function private.connector_edit_page()
returns integer
language sql
immutable
set search_path = ''
as $$
  select 3;
$$;

revoke execute on function private.connector_edit_page() from public, anon, authenticated;

-- One row per app the signed-in runner has connected now: the page it was approved on,
-- 1 when none is on record (§ 3189), and the level in force.
create or replace function private.connector_grants()
returns table (client_id uuid, page_version integer, level text)
language sql
stable
security definer
set search_path = ''
as $$
  select g.client_id, v.page,
         case
           when l.level = 'read' then 'read'
           when l.level = 'edit'
                and l.granted_at = g.granted_at
                and v.page >= private.connector_edit_page()
                and private.connected_app_levels_enabled() then 'edit'
           else 'add'
         end
    from auth.oauth_consents g
    left join private.connector_consent_pages c
      on c.user_id = g.user_id
     and c.client_id = g.client_id
     and c.granted_at = g.granted_at
     and c.page_version <= private.mcp_newest_consent_page()
    left join private.connector_app_levels l
      on l.user_id = g.user_id
     and l.client_id = g.client_id
   cross join lateral (select coalesce(c.page_version, 1) as page) v
   where g.user_id = auth.uid()
     and g.revoked_at is null;
$$;

revoke execute on function private.connector_grants() from public, anon, authenticated;

create or replace function private.mcp_app_level()
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_level text;
begin
  select g.level into v_level
    from private.connector_grants() g
   where g.client_id::text = private.request_client_id();
  return coalesce(v_level, 'add');
exception when undefined_table or undefined_column then
  -- Auth's grants cannot be read, but what the runner set to read-only still holds.
  return coalesce((
    select 'read' from private.connector_app_levels l
     where l.user_id = auth.uid() and l.client_id::text = private.request_client_id() and l.level = 'read'), 'add');
end;
$$;

create or replace function private.mcp_require_level(p_level text)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if coalesce(array_position(array['read', 'add', 'edit'], private.mcp_app_level())
              < array_position(array['read', 'add', 'edit'], p_level), true) then
    raise exception 'The runner has not allowed this app to make this kind of change. Only they can change that, in Threkir under Settings, Integrations, Connected apps.'
      using errcode = 'MCPF1';
  end if;
end;
$$;

-- The capabilities that only read. Anything else counts as a write, so one
-- registered later and not named here is refused to a read-only app.
create or replace function private.mcp_capability_reads(p_capability text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_capability in (
    'preferences', 'runs', 'run_detail', 'plan', 'plan_detail', 'records', 'sessions', 'goals', 'gym', 'food',
    'training_load', 'saved_routes'
  ), false);
$$;

revoke execute on function private.mcp_capability_reads(text) from public, anon, authenticated;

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
  if not private.mcp_capability_reads(p_capability) then
    perform private.mcp_require_level('add');
  end if;
end;
$$;

-- ─────────────────────────── The runner's choice ───────────────────────────

create or replace function private.connector_levels_caller(p_function text)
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
  if not private.connected_app_levels_enabled() then
    raise exception '%: levels for connected apps are not switched on', p_function
      using errcode = 'feature_not_supported';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.connector_levels_caller(text) from public, anon, authenticated;

create or replace function public.list_connector_levels()
returns table (client_id uuid, level text, page_version integer, page_is_current boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  perform private.connector_levels_caller('list_connector_levels');
  return query
    select g.client_id, g.level, g.page_version, g.page_version = private.mcp_newest_consent_page()
      from private.connector_grants() g
     order by g.client_id;
end;
$$;

comment on function public.list_connector_levels() is
  'The apps the signed-in runner has connected now, how much each may change (read, add or edit) and the consent '
  'page each was approved on. Raises feature_not_supported while connected_app_levels is off (decisions § 3216).';

revoke execute on function public.list_connector_levels() from public, anon;
grant execute on function public.list_connector_levels() to authenticated;

create or replace function public.set_connector_level(p_client_id uuid, p_level text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_granted_at timestamptz;
  v_page integer;
begin
  perform private.connector_levels_caller('set_connector_level');
  if p_level is null or p_level not in ('read', 'add', 'edit') then
    raise exception 'set_connector_level: the level is read, add or edit' using errcode = '22023';
  end if;

  -- Locked, so a removal at the same moment clears the row this writes.
  select g.granted_at into v_granted_at
    from auth.oauth_consents g
   where g.user_id = v_uid and g.client_id = p_client_id and g.revoked_at is null
     for share;
  if not found then
    raise exception 'set_connector_level: no app of yours with that id is connected' using errcode = '42501';
  end if;

  if p_level = 'edit' then
    select g.page_version into v_page from private.connector_grants() g where g.client_id = p_client_id;
    if v_page is null or v_page < private.connector_edit_page() then
      raise exception 'set_connector_level: connect the app again first; the page it was approved on did not offer editing and deleting'
        using errcode = '55000';
    end if;
  end if;

  insert into private.connector_app_levels as l (user_id, client_id, level, granted_at, set_at)
  values (v_uid, p_client_id, p_level, v_granted_at, now())
  on conflict (user_id, client_id) do update
    set level = excluded.level,
        granted_at = excluded.granted_at,
        set_at = excluded.set_at;
  return (select g.level from private.connector_grants() g where g.client_id = p_client_id);
end;
$$;

comment on function public.set_connector_level(uuid, text) is
  'Sets how much one connected app of the signed-in runner may change and returns the level now in force. A '
  'connected app''s own token is refused (decisions § 3216).';

revoke execute on function public.set_connector_level(uuid, text) from public, anon;
grant execute on function public.set_connector_level(uuid, text) to authenticated;

-- ─────────────────────────── Removal and export ───────────────────────────

-- From 20280319100000_app_connected_notice.sql, plus clearing the level when
-- the app is removed.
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
  change_level_set_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return query
    select oc.id, oc.client_id, nullif(btrim(c.client_name), ''), oc.scopes::text, oc.granted_at, oc.revoked_at,
           p.page_version, p.approved_at, l.level, l.set_at
      from auth.oauth_consents oc
      left join auth.oauth_clients c on c.id = oc.client_id
      left join private.connector_consent_pages p on p.user_id = oc.user_id and p.client_id = oc.client_id
      left join private.connector_app_levels l on l.user_id = oc.user_id and l.client_id = oc.client_id
     where oc.user_id = p_user_id;
exception when undefined_table or undefined_column then
  return;
end;
$$;

revoke execute on function public.export_connected_apps(uuid) from public, anon, authenticated;
grant execute on function public.export_connected_apps(uuid) to service_role;

comment on function public.export_connected_apps(uuid) is
  'The data export''s connected apps: one row per consent the subject gave an OAuth app in Supabase Auth, removed ones included with revoked_at, the consent page version they approved it on, null when none was recorded, and how much they last let it change, null when they never chose. Service role only (issue #1672 N6, #1684 P0.6 and P3.2).';
