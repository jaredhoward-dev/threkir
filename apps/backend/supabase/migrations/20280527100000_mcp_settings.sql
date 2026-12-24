-- A connected app reads five display settings and asks to change one; the
-- runner's answer in Threkir is what changes it (issue #1684 P5.9, "Safety
-- design" 2 and 3; decisions § 3269). Behind the `mcp_settings` switch, which no
-- migration turns on.
--
--   * private.mcp_setting_choices() is the whole list: the setting, the values
--     it takes and what the app uses when the runner has not chosen. The read,
--     the request and the apply all ask it, so a setting cannot be on the list
--     without its values. Every other key of user_settings.prefs is refused by
--     name, here and not only in the Edge Function.
--   * public.mcp_list_settings(): those five, each with the runner's choice or
--     null. Nothing else of the bag is read.
--   * public.mcp_request_setting_change(payload): one setting a call. It stores
--     a public.change_requests row of kind 'setting' and changes nothing else;
--     the limits, the 24 hours, the undo and the purge are that table's
--     (20280430100000). Needs `mcp_own_data_write`, consent page 3 and the
--     level 'edit' as every such request does, and `mcp_settings` on top. A
--     null value asks to go back to the app's own default, which is also how a
--     first choice is undone.
--   * The item has no row of its own, so its id is made from the runner and the
--     setting, and its fingerprint is that one key: the runner changing the
--     same setting meanwhile makes the request stale, any other key does not.
--   * preferred_unit is read as the app reads it: the bag key, and without one
--     user_profiles.preferred_unit, which a new account gets from its region.
--     An approved change writes both, as the app's own picker does, and moves
--     units_pace_format between min_per_km and min_per_mi with it, leaving kph
--     and mph alone; the request shows that second change before and after.
--     The undo puts back all three exactly, a null column included. null is
--     refused for this one setting: taking the bag key out would leave the
--     column deciding, so there is no default to go back to.
--
-- Replaced, each from its latest definition: public.mcp_tool_flags,
-- private.mcp_first_page_listing and private.mcp_capability_reads
-- (20280429090000); private.lock_change_item, private.change_item_fingerprint,
-- private.apply_change_edit, private.undo_change_edit and
-- private.change_request_reply (20280510100000, which added a run; each keeps
-- it).
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPF1 switched off or not
-- allowed, MCPL1 a limit.
--
-- Lock: a CHECK on a table no switch lets anything into yet, and functions
-- (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

alter table public.change_requests
  drop constraint change_requests_item_kind_check,
  add constraint change_requests_item_kind_check
    check (item_kind in ('gym_workout', 'water_day', 'saved_meal', 'recipe', 'run', 'setting'));

-- ─────────────────────────── Switch and consent page ───────────────────────────

create or replace function private.mcp_settings_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_settings', auth.uid());
$$;

revoke execute on function private.mcp_settings_enabled() from public, anon, authenticated;
grant execute on function private.mcp_settings_enabled() to service_role;

-- As 20280429090000, plus settings.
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
      ('settings', 'mcp_settings'),
      ('training_load_read', 'mcp_training_load_read'),
      ('training_write', 'mcp_training_write'),
      ('water_write', 'mcp_water_write')
    ) as n(key, flag);
$$;

-- From 20280429090000, plus settings, which page 3 was the first to name.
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
  end;
$$;

-- From 20280429090000, plus settings.
create or replace function private.mcp_capability_reads(p_capability text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_capability in (
    'preferences', 'runs', 'run_detail', 'plan', 'plan_detail', 'records', 'sessions', 'goals', 'gym', 'food',
    'training_load', 'saved_routes', 'race_calendar', 'saved_meals', 'gear', 'settings'
  ), false);
$$;

-- ─────────────────────────── The list ───────────────────────────

-- The units, the first day of the week and the default activity, which is what
-- consent page 3 names. Nothing about who sees what, safety, notices to other
-- people, consent, health, money, the account or one device goes here.
create or replace function private.mcp_setting_choices()
returns table (setting text, choices text[], app_default text)
language sql
immutable
set search_path = ''
as $$
  values
    ('default_activity_type', array['run', 'walk', 'hike', 'cycle', 'stroller'], 'run'),
    ('preferred_unit', array['km', 'mi'], 'km'),
    ('units_pace_format', array['min_per_km', 'min_per_mi', 'kph', 'mph'], 'min_per_km'),
    ('week_start_day', array['monday', 'sunday'], 'monday'),
    ('weight_unit', array['kg', 'lbs'], 'kg');
$$;

revoke execute on function private.mcp_setting_choices() from public, anon, authenticated;

-- The runner's choice for a setting on the list, or null: for none, and for a
-- stored value the list does not hold. The distance unit falls back to the
-- profile's column, as the app does.
create or replace function private.mcp_setting_chosen(p_user_id uuid, p_setting text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select s.prefs ->> c.setting
       from public.user_settings s
      where s.user_id = p_user_id
        and jsonb_typeof(s.prefs -> c.setting) = 'string'
        and s.prefs ->> c.setting = any (c.choices)),
    case when c.setting = 'preferred_unit' then
      (select p.preferred_unit from public.user_profiles p
        where p.id = p_user_id and p.preferred_unit = any (c.choices)) end)
    from private.mcp_setting_choices() c
   where c.setting = p_setting;
$$;

revoke execute on function private.mcp_setting_chosen(uuid, text) from public, anon, authenticated;

-- The pace format the app's unit picker would leave behind: minutes per
-- kilometre or mile follow the unit, a speed is a choice of its own and stays.
create or replace function private.setting_pace_for_unit(p_user_id uuid, p_unit text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case when coalesce(private.mcp_setting_chosen(p_user_id, 'units_pace_format'), 'min_per_km') in ('kph', 'mph')
              then private.mcp_setting_chosen(p_user_id, 'units_pace_format')
              when p_unit = 'mi' then 'min_per_mi'
              else 'min_per_km' end;
$$;

revoke execute on function private.setting_pace_for_unit(uuid, text) from public, anon, authenticated, service_role;

create or replace function private.setting_item_id(p_user_id uuid, p_setting text)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select md5('setting:' || p_user_id || ':' || p_setting)::uuid;
$$;

revoke execute on function private.setting_item_id(uuid, text) from public, anon, authenticated, service_role;

-- ─────────────────────────── Read ───────────────────────────

create or replace function public.mcp_list_settings()
returns jsonb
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
  if not private.mcp_settings_enabled() then
    raise exception 'Settings are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('settings');
  return jsonb_build_object('settings', (
    select jsonb_agg(jsonb_build_object(
             'setting', c.setting,
             'value', private.mcp_setting_chosen(v_uid, c.setting),
             'choices', to_jsonb(c.choices),
             'app_default', c.app_default) order by c.setting)
      from private.mcp_setting_choices() c));
end;
$$;

revoke execute on function public.mcp_list_settings() from public, anon, authenticated;
grant execute on function public.mcp_list_settings() to mcp_connector, service_role;

-- ─────────────────────────── Apply and undo ───────────────────────────

-- Null, which the caller reads as stale, when the setting or the value has left
-- the list since the app asked.
create or replace function private.apply_setting_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_setting text := p_request.before ->> 'setting';
  v_value text := p_request.after ->> 'value';
  v_original jsonb;
  v_set jsonb;
begin
  if not exists (select 1 from private.mcp_setting_choices() c
                  where c.setting = v_setting and (v_value is null or v_value = any (c.choices)))
     or (v_setting = 'preferred_unit' and v_value is null) then
    return null;
  end if;
  v_original := jsonb_build_object(
    'setting', v_setting,
    'had', coalesce((select s.prefs ? v_setting from public.user_settings s where s.user_id = p_request.user_id), false),
    'value', (select s.prefs -> v_setting from public.user_settings s where s.user_id = p_request.user_id));
  v_set := case when v_value is null then '{}'::jsonb else jsonb_build_object(v_setting, v_value) end;

  if v_setting = 'preferred_unit' then
    v_original := v_original || jsonb_build_object(
      'profile_unit', (select p.preferred_unit from public.user_profiles p where p.id = p_request.user_id),
      'pace_had', coalesce((select s.prefs ? 'units_pace_format' from public.user_settings s where s.user_id = p_request.user_id), false),
      'pace_value', (select s.prefs -> 'units_pace_format' from public.user_settings s where s.user_id = p_request.user_id));
    v_set := v_set || jsonb_build_object('units_pace_format', private.setting_pace_for_unit(p_request.user_id, v_value));
    update public.user_profiles p set preferred_unit = v_value
     where p.id = p_request.user_id and p.preferred_unit is distinct from v_value;
  end if;

  insert into public.user_settings as s (user_id, prefs)
  values (p_request.user_id, v_set)
  on conflict (user_id) do update
    set prefs = case when v_value is null then s.prefs - v_setting else s.prefs || v_set end,
        updated_at = now();
  return v_original;
end;
$$;

create or replace function private.undo_setting_edit(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_setting text := p_request.original ->> 'setting';
  v_prefs jsonb;
begin
  if not exists (select 1 from private.mcp_setting_choices() c where c.setting = v_setting) then
    raise exception 'undo_setting_edit: % is not a setting a connected app can change', v_setting;
  end if;
  select s.prefs into v_prefs from public.user_settings s where s.user_id = p_request.user_id;
  v_prefs := case when (p_request.original ->> 'had')::boolean
                  then v_prefs || jsonb_build_object(v_setting, p_request.original -> 'value')
                  else v_prefs - v_setting end;
  if p_request.original ? 'pace_had' then
    v_prefs := case when (p_request.original ->> 'pace_had')::boolean
                    then v_prefs || jsonb_build_object('units_pace_format', p_request.original -> 'pace_value')
                    else v_prefs - 'units_pace_format' end;
  end if;
  update public.user_settings s set prefs = v_prefs, updated_at = now() where s.user_id = p_request.user_id;
  if p_request.original ? 'profile_unit' then
    update public.user_profiles p set preferred_unit = p_request.original ->> 'profile_unit'
     where p.id = p_request.user_id and p.preferred_unit is distinct from p_request.original ->> 'profile_unit';
  end if;
end;
$$;

revoke execute on function private.apply_setting_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_setting_edit(public.change_requests) from public, anon, authenticated, service_role;

-- ─────────────────────────── What differs between kinds of item ───────────────────────────

-- Each of the five below is 20280510100000's, which added a run, plus a
-- setting. A setting's fingerprint is its one key, and for the distance unit
-- the profile's copy and the pace format that moves with it; a setting nobody
-- chose is an item like any other. Its one field is its value, so `fields`
-- leaves the name out.

create or replace function private.lock_change_item(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  case p_request.item_kind
    when 'gym_workout' then
      perform 1 from public.gym_workouts g
        where g.id = p_request.item_id and g.user_id = p_request.user_id for update;
    when 'water_day' then
      perform 1 from public.water_intake w
        where w.user_id = p_request.user_id and w.day = (p_request.before ->> 'day')::date for update;
    when 'saved_meal' then
      perform 1 from public.meal_templates t
        where t.id = p_request.item_id and t.user_id = p_request.user_id for update;
    when 'recipe' then
      perform 1 from public.recipes r
        where r.id = p_request.item_id and r.user_id = p_request.user_id for update;
    when 'run' then
      -- The owner's lock every write to runs takes before its row
      -- (20270918000002), taken in that order so the two cannot deadlock.
      perform pg_advisory_xact_lock(hashtext('achievements:' || p_request.user_id::text));
      perform 1 from public.runs r
        where r.id = p_request.item_id and r.user_id = p_request.user_id for update;
    when 'setting' then
      perform 1 from public.user_settings s where s.user_id = p_request.user_id for update;
    else null;
  end case;
end;
$$;

create or replace function private.change_item_fingerprint(p_request public.change_requests)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind
    when 'gym_workout' then private.gym_workout_content_hash(p_request.item_id)
    when 'water_day' then coalesce(
      (select concat_ws('/', w.ml, w.app_ml, extract(epoch from w.updated_at)) from public.water_intake w
        where w.user_id = p_request.user_id and w.day = (p_request.before ->> 'day')::date), 'none')
    when 'saved_meal' then private.saved_meal_content_hash('saved_meal', p_request.item_id)
    when 'recipe' then private.saved_meal_content_hash('recipe', p_request.item_id)
    when 'run' then private.run_edit_fingerprint(p_request.user_id, p_request.item_id)
    when 'setting' then md5(concat_ws('/',
      coalesce((select (s.prefs -> (p_request.before ->> 'setting'))::text from public.user_settings s
                 where s.user_id = p_request.user_id), 'none'),
      case when p_request.before ->> 'setting' = 'preferred_unit' then concat_ws('/',
        coalesce((select p.preferred_unit from public.user_profiles p where p.id = p_request.user_id), 'none'),
        coalesce((select (s.prefs -> 'units_pace_format')::text from public.user_settings s
                   where s.user_id = p_request.user_id), 'none')) end))
  end;
end;
$$;

create or replace function private.apply_change_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind
    when 'gym_workout' then private.apply_gym_workout_edit(p_request)
    when 'water_day' then private.apply_water_day_edit(p_request)
    when 'saved_meal' then private.apply_saved_meal_edit(p_request)
    when 'recipe' then private.apply_saved_meal_edit(p_request)
    when 'run' then private.apply_run_edit(p_request)
    when 'setting' then private.apply_setting_edit(p_request)
  end;
end;
$$;

create or replace function private.undo_change_edit(p_request public.change_requests)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  case p_request.item_kind
    when 'gym_workout' then return private.undo_gym_workout_edit(p_request);
    when 'water_day' then perform private.undo_water_day_edit(p_request);
    when 'saved_meal', 'recipe' then perform private.undo_saved_meal_edit(p_request);
    when 'run' then perform private.undo_run_edit(p_request);
    when 'setting' then perform private.undo_setting_edit(p_request);
    -- No else: a kind with no undo here raises, and nothing is recorded as undone.
  end case;
  return true;
end;
$$;

create or replace function private.change_request_reply(p_id uuid, p_repeated boolean)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'change_id', c.id,
           'kind', c.item_kind,
           'action', c.action,
           'fields', case when c.action = 'edit' then (
             select coalesce(jsonb_agg(k order by k), '[]') from jsonb_object_keys(c.before) k
              where k not in ('per_serving', 'day', 'setting')) end,
           'status', case when c.status = 'waiting' and private.change_request_expires_at(c) <= now() then 'expired' else c.status end,
           'expires_at', private.change_request_expires_at(c),
           'repeated', p_repeated)
         || case c.item_kind
              when 'gym_workout' then jsonb_build_object('workout_id', c.item_id, 'started_at', c.item_date)
              when 'water_day' then jsonb_build_object('date', c.before -> 'day')
              when 'run' then jsonb_build_object('run_id', c.item_id, 'started_at', c.item_date)
              when 'setting' then jsonb_build_object('setting', c.before -> 'setting')
              else jsonb_build_object('saved_meal_id', c.item_id)
            end
    from public.change_requests c
   where c.id = p_id;
$$;

-- ─────────────────────────── Asking ───────────────────────────

-- payload: { request_id, setting, value }. value is one of the setting's
-- choices, or null for the app's own default; preferred_unit takes no null.
create or replace function public.mcp_request_setting_change(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_id uuid;
  v_setting text;
  v_choices text[];
  v_value text;
  v_was text;
  v_pace text;
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_settings_enabled() then
    raise exception 'Settings are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('settings');
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change', array['request_id', 'setting', 'value']);

  if jsonb_typeof(payload -> 'setting') is distinct from 'string' then
    raise exception 'change: setting must be one of %', (
      select string_agg(c.setting, ', ' order by c.setting) from private.mcp_setting_choices() c)
      using errcode = 'MCPV1';
  end if;
  v_setting := payload ->> 'setting';
  select c.choices into v_choices from private.mcp_setting_choices() c where c.setting = v_setting;
  if not found then
    raise exception 'change: a connected app cannot change %; only the runner can, in Threkir under Settings. It can ask to change only %',
      case when v_setting ~ '^[a-z][a-z0-9_]{0,63}$' then 'the setting "' || v_setting || '"' else 'that setting' end,
      (select string_agg(c.setting, ', ' order by c.setting) from private.mcp_setting_choices() c)
      using errcode = 'MCPV1';
  end if;
  if not payload ? 'value'
     or jsonb_typeof(payload -> 'value') not in ('string', 'null')
     or (jsonb_typeof(payload -> 'value') = 'string' and not (payload ->> 'value' = any (v_choices))) then
    raise exception 'change: value for % must be one of %, or null for the app''s own default',
      v_setting, array_to_string(v_choices, ', ') using errcode = 'MCPV1';
  end if;
  v_value := payload ->> 'value';
  if v_setting = 'preferred_unit' and v_value is null then
    raise exception 'change: preferred_unit has no default to go back to; ask for km or mi' using errcode = 'MCPV1';
  end if;

  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('setting' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;

  perform 1 from public.user_settings s where s.user_id = v_uid for update;
  v_was := private.mcp_setting_chosen(v_uid, v_setting);
  if v_was is not distinct from v_value
     and (v_value is not null
          or not coalesce((select s.prefs ? v_setting from public.user_settings s where s.user_id = v_uid), false)) then
    raise exception 'change: nothing would change; % is already that', v_setting using errcode = 'MCPV1';
  end if;

  v_request.user_id := v_uid;
  v_request.item_kind := 'setting';
  v_request.item_id := private.setting_item_id(v_uid, v_setting);
  v_request.action := 'edit';
  v_request.before := jsonb_build_object('setting', v_setting, 'value', v_was);
  v_request.after := jsonb_build_object('setting', v_setting, 'value', v_value);
  -- The pace format the unit takes with it, when that shows as a change too.
  if v_setting = 'preferred_unit' then
    v_pace := private.mcp_setting_chosen(v_uid, 'units_pace_format');
    if coalesce(v_pace, 'min_per_km') <> private.setting_pace_for_unit(v_uid, v_value) then
      v_request.before := v_request.before || jsonb_build_object('units_pace_format', v_pace);
      v_request.after := v_request.after
        || jsonb_build_object('units_pace_format', private.setting_pace_for_unit(v_uid, v_value));
    end if;
  end if;
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_setting_change(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_request_setting_change(jsonb) to mcp_connector, service_role;
