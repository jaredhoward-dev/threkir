-- The switches and consent page capabilities behind changes to the runner's own
-- data, races, saved meals and water from a connected app (issue #1684 P3.3,
-- P5.3, P5.6, P5.7, decisions § 3189).
--
-- Consent page 3 lists all of them, so an app approved on an older page is
-- refused them until the runner approves it again. The four new switches have
-- no row here: a missing private.feature_flags row reads as off.
--
-- Lock: functions only.

-- From 20280422190000, plus the last six.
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
  end;
$$;

create or replace function private.mcp_own_data_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_own_data_write', auth.uid());
$$;

revoke execute on function private.mcp_own_data_write_enabled() from public, anon, authenticated;

create or replace function private.mcp_race_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_race_write', auth.uid());
$$;

revoke execute on function private.mcp_race_write_enabled() from public, anon, authenticated;

create or replace function private.mcp_saved_meals_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_saved_meals', auth.uid());
$$;

revoke execute on function private.mcp_saved_meals_enabled() from public, anon, authenticated;

create or replace function private.mcp_water_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_water_write', auth.uid());
$$;

revoke execute on function private.mcp_water_write_enabled() from public, anon, authenticated;

-- As 20280422190000, plus own_data_write, race_write, saved_meals and water_write.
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
      ('saved_meals', 'mcp_saved_meals'),
      ('saved_routes', 'mcp_saved_routes'),
      ('training_load_read', 'mcp_training_load_read'),
      ('training_write', 'mcp_training_write'),
      ('water_write', 'mcp_water_write')
    ) as n(key, flag);
$$;

-- From 20280426100000, plus the race calendar and saved meals.
create or replace function private.mcp_capability_reads(p_capability text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_capability in (
    'preferences', 'runs', 'run_detail', 'plan', 'plan_detail', 'records', 'sessions', 'goals', 'gym', 'food',
    'training_load', 'saved_routes', 'race_calendar', 'saved_meals', 'gear'
  ), false);
$$;
