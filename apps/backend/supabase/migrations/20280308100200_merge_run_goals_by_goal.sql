-- merge_my_settings merges `run_goals` goal by goal (issue #1672, M7 and J7).
--
-- `run_goals` is an object keyed by goal id, so every goal a runner sets on web
-- or the phone lives in one setting. Every other key is replaced whole, which
-- for this one would let a device holding yesterday's goals drop the goal
-- another device added today. A change names only the goals it touches: a goal
-- whose value is JSON null is removed, every other named goal is set, and the
-- rest stay. `"run_goals": null` still removes the whole setting.
--
-- The clients apply the same rule to their cached bag (`applyPrefsChanges`).
-- Everything else is 20271021000002's body: one INSERT ... ON CONFLICT, whose
-- row lock serialises concurrent merges, SECURITY INVOKER under the owner-only
-- policies. `create or replace` keeps the grants.
set search_path = public, extensions;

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

  return v_prefs;
end;
$$;
