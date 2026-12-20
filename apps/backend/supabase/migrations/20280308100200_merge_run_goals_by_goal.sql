-- merge_my_settings merges `run_goals` goal by goal (issue #1672, M7 and J7).
--
-- `run_goals` is an object keyed by goal id, so every goal a runner sets on web
-- or the phone lives in one setting. Every other key is replaced whole, which
-- for this one would let a device holding yesterday's goals drop the goal
-- another device added today. A change names only the goals it touches: a goal
-- whose value is JSON null is removed, every other named goal is set, and the
-- rest stay. `"run_goals": null` still removes the whole setting.
--
-- `new_weekly_goal` is never stored. It asks for a weekly distance goal, and
-- the server, not the device's copy of the settings, decides whether one is
-- already set: two devices each believing it unset must not overwrite each
-- other. Shape: { id, distance_m, entry, extras, moved_id, if_taken }.
--   - No weekly figure set: `weekly_mileage_goal_m` takes `distance_m`,
--     `run_goals.weekly` takes `extras` (removed when null), the goal `id` is
--     removed, and a `weekly` entry held without a figure moves to `moved_id`.
--   - One set, `if_taken` 'keep': the goal is stored as `run_goals[id]` =
--     `entry`, a second weekly distance goal.
--   - One set, 'drop' (a phone's old copy of the figure): only `extras` are
--     kept, as `run_goals.weekly`, when no weekly entry is held.
--
-- The clients apply the same rule to their cached bag (`applyPrefsChanges`).
-- Everything else is 20271021000002's body: one INSERT ... ON CONFLICT, whose
-- row lock serialises concurrent merges, SECURITY INVOKER under the owner-only
-- policies. `create or replace` keeps the grants.
set search_path = public, extensions;

create or replace function private.is_new_weekly_goal(p_claim jsonb)
returns boolean
language sql
immutable
set search_path = public, pg_catalog
as $$
  select coalesce(jsonb_typeof(p_claim) = 'object'
     and jsonb_typeof(p_claim -> 'id') = 'string'
     and jsonb_typeof(p_claim -> 'distance_m') = 'number'
     and (p_claim ->> 'distance_m')::numeric > 0
     and jsonb_typeof(p_claim -> 'entry') = 'object', false);
$$;

-- `new_weekly_goal` applied to a bag the row already holds; see the header.
create or replace function private.apply_new_weekly_goal(p_prefs jsonb, p_claim jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_catalog
as $$
declare
  v_goals jsonb := case when jsonb_typeof(p_prefs -> 'run_goals') = 'object'
                        then p_prefs -> 'run_goals' else '{}'::jsonb end;
  v_id text := p_claim ->> 'id';
  v_extras jsonb := case when jsonb_typeof(p_claim -> 'extras') = 'object'
                         then p_claim -> 'extras' end;
  v_held jsonb := v_goals -> 'weekly';
  -- coalesce: a missing figure makes this NULL, and `if not NULL` takes
  -- neither branch, which filed the goal as a second one.
  v_set boolean := coalesce(
    jsonb_typeof(p_prefs -> 'weekly_mileage_goal_m') = 'number'
      and (p_prefs ->> 'weekly_mileage_goal_m')::numeric > 0,
    false);
begin
  if not v_set then
    if jsonb_typeof(v_held) = 'object' and jsonb_typeof(p_claim -> 'moved_id') = 'string' then
      v_goals := v_goals || jsonb_build_object(p_claim ->> 'moved_id', v_held);
    end if;
    v_goals := (v_goals - v_id) - 'weekly';
    if v_extras is not null then
      v_goals := v_goals || jsonb_build_object('weekly', v_extras);
    end if;
    return p_prefs
      || jsonb_build_object(
           'weekly_mileage_goal_m', round((p_claim ->> 'distance_m')::numeric),
           'run_goals', v_goals);
  end if;
  if p_claim ->> 'if_taken' = 'drop' then
    if v_extras is not null and v_held is null then
      return p_prefs || jsonb_build_object('run_goals', v_goals || jsonb_build_object('weekly', v_extras));
    end if;
    return p_prefs;
  end if;
  return p_prefs || jsonb_build_object('run_goals', v_goals || jsonb_build_object(v_id, p_claim -> 'entry'));
end;
$$;

-- merge_my_settings runs as the caller (SECURITY INVOKER), so the caller needs
-- these two pure helpers; they read nothing but their arguments.
revoke execute on function private.is_new_weekly_goal(jsonb) from public, anon;
revoke execute on function private.apply_new_weekly_goal(jsonb, jsonb) from public, anon;
grant execute on function private.is_new_weekly_goal(jsonb) to authenticated, service_role;
grant execute on function private.apply_new_weekly_goal(jsonb, jsonb) to authenticated, service_role;

create or replace function merge_my_settings(p_changes jsonb)
returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_removed text[];
  v_set jsonb;
  v_prefs jsonb;
  v_goals jsonb;
  v_goals_removed text[] := '{}';
  v_claim jsonb;
begin
  if p_changes is null or jsonb_typeof(p_changes) <> 'object' then
    raise exception 'merge_my_settings: p_changes must be a JSON object'
      using errcode = '22023';
  end if;

  select coalesce(array_agg(key), '{}')
    into v_removed
    from jsonb_each(p_changes)
   where jsonb_typeof(value) = 'null';
  v_set := p_changes - v_removed;
  v_claim := v_set -> 'new_weekly_goal';
  v_set := v_set - 'new_weekly_goal';

  if jsonb_typeof(v_set -> 'run_goals') = 'object' then
    select coalesce(array_agg(key), '{}')
      into v_goals_removed
      from jsonb_each(v_set -> 'run_goals')
     where jsonb_typeof(value) = 'null';
    v_goals := (v_set -> 'run_goals') - v_goals_removed;
    v_set := jsonb_set(v_set, '{run_goals}', v_goals);
  end if;

  insert into user_settings (user_id, prefs, updated_at)
  values (auth.uid(), v_set, now())
  on conflict (user_id) do update
    set prefs = (user_settings.prefs - v_removed) || v_set
          || case
               when v_goals is not null
                    and jsonb_typeof(user_settings.prefs -> 'run_goals') = 'object'
               then jsonb_build_object(
                 'run_goals',
                 ((user_settings.prefs -> 'run_goals') - v_goals_removed) || v_goals)
               else '{}'::jsonb
             end,
        updated_at = now()
  returning prefs into v_prefs;

  if private.is_new_weekly_goal(v_claim) then
    v_prefs := private.apply_new_weekly_goal(v_prefs, v_claim);
    update user_settings set prefs = v_prefs where user_id = auth.uid();
  end if;

  return v_prefs;
end;
$$;
