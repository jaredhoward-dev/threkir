-- The switches and consent page capabilities behind logging gym workouts,
-- reading training load, saved routes and plan upkeep from a connected app
-- (issue #1684 P2.1, P5.1, P5.2, P5.5, decisions § 3189).
--
-- Consent page 3 lists all four, so an app approved on an older page is
-- refused them until the runner approves it again. The two new switches have no
-- row here: a missing private.feature_flags row reads as off.
--
-- Lock: functions only.

-- From 20280410100000_connector_consent_page.sql, plus the last four.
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
    when 'gym_log_write' then 3
    when 'training_load' then 3
    when 'saved_routes' then 3
    when 'plan_upkeep' then 3
  end;
$$;

create or replace function private.mcp_saved_routes_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_saved_routes', auth.uid());
$$;

revoke execute on function private.mcp_saved_routes_enabled() from public, anon, authenticated;

create or replace function private.mcp_plan_upkeep_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_plan_upkeep', auth.uid());
$$;

revoke execute on function private.mcp_plan_upkeep_enabled() from public, anon, authenticated;

-- As 20280422130000, plus plan_upkeep and saved_routes.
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
      ('goal_write', 'mcp_goal_write'),
      ('gym_log_write', 'mcp_gym_log_write'),
      ('gym_write', 'mcp_gym_write'),
      ('plan_upkeep', 'mcp_plan_upkeep'),
      ('plan_write', 'mcp_plan_write'),
      ('saved_routes', 'mcp_saved_routes'),
      ('training_load_read', 'mcp_training_load_read'),
      ('training_write', 'mcp_training_write')
    ) as n(key, flag);
$$;

-- How much a connected app may change: 'read', 'add', or 'edit' (add, edit and
-- delete). Every app reads as 'add', what the consent pages so far describe,
-- until the runner can choose (issue #1684 P3.2), so 'edit' is always refused.
create or replace function private.mcp_app_level()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select 'add'::text;
$$;

revoke execute on function private.mcp_app_level() from public, anon, authenticated;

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
    raise exception 'The runner has not allowed this app to make this kind of change.'
      using errcode = 'MCPF1';
  end if;
end;
$$;

revoke execute on function private.mcp_require_level(text) from public, anon, authenticated;
