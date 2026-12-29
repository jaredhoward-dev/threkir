-- Recently deleted takes saved meals and recipes (issue #1684, decisions
-- § 3555; the kind § 3235 said the trash needed first).
--
--   * Two new kinds, named as public.change_requests names them: 'saved_meal'
--     (meal_templates and its items) and 'recipe' (recipes and its
--     ingredients). Nothing else points at either: a logged entry is a copy.
--   * public.move_to_trash, restore_deleted_item, list_deleted_items and
--     delete_for_good are unchanged; they ask private.deleted_item_tables for
--     the kind. A restore puts the rows back under their ids, and answers
--     'conflict' when a meal with the same external_id was saved since.
--   * The 28 days, the daily purge, the export and the account's deletion
--     cover the new kinds with no change: each reads the table whole.
--   * A saved meal is a plan and not intake, so it needs no health-data
--     consent and a withdrawal leaves it alone, in the trash as on its table.
--   * A request a connected app left waiting for the meal goes when the meal
--     is deleted and when it leaves the trash, as for the other kinds
--     (private.drop_change_requests, 20280605100000).
--
-- Lock (docs/backend/migration_locks.md): the CHECK is dropped and added NOT
-- VALID here, a brief ACCESS EXCLUSIVE with no scan; 20280727200100 validates
-- it in its own transaction. Functions otherwise.

set local lock_timeout = '5s';

alter table public.deleted_items drop constraint deleted_items_item_kind_check;
alter table public.deleted_items add constraint deleted_items_item_kind_check
  check (item_kind in ('food', 'gym_workout', 'gym_routine', 'session_plan', 'run', 'saved_meal', 'recipe'))
  not valid;

-- From 20280501100000_deleted_runs.sql, plus saved meals and recipes.
create or replace function private.deleted_item_tables(p_kind text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case p_kind
    when 'food' then array['food_log']
    when 'gym_workout' then array['gym_workouts', 'gym_sets']
    when 'gym_routine' then array['gym_routines', 'gym_routine_exercises', 'gym_routine_sets']
    when 'session_plan' then array['session_plans', 'session_plan_blocks', 'session_plan_items']
    when 'saved_meal' then array['meal_templates', 'meal_template_items']
    when 'recipe' then array['recipes', 'recipe_ingredients']
    when 'run' then array['runs'] || array(
      select r.rel from private.run_references() r where r.treatment = 'keep' order by r.ord)
  end;
$$;

-- From 20280501100000_deleted_runs.sql, plus saved meals and recipes.
create or replace function private.owns_live_item(p_user_id uuid, p_kind text, p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case p_kind
    when 'food' then exists (select 1 from public.food_log f where f.id = p_id and f.user_id = p_user_id)
    when 'gym_workout' then exists (select 1 from public.gym_workouts w where w.id = p_id and w.user_id = p_user_id)
    when 'gym_routine' then exists (select 1 from public.gym_routines r where r.id = p_id and r.author_id = p_user_id)
    when 'session_plan' then exists (select 1 from public.session_plans p where p.id = p_id and p.author_id = p_user_id)
    when 'saved_meal' then exists (select 1 from public.meal_templates t where t.id = p_id and t.user_id = p_user_id)
    when 'recipe' then exists (select 1 from public.recipes r where r.id = p_id and r.user_id = p_user_id)
    when 'run' then exists (select 1 from public.runs r where r.id = p_id and r.user_id = p_user_id)
    else false
  end;
$$;

-- From 20280501100000_deleted_runs.sql, plus saved meals and recipes.
create or replace function private.put_in_trash(p_user_id uuid, p_kind text, p_id uuid)
returns timestamptz
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_name text;
  v_date timestamptz;
  v_content jsonb;
  v_links jsonb := '{}'::jsonb;
begin
  -- A consent withdrawal updates this row, so the two take turns and a health
  -- value cannot reach the trash after the withdrawal has emptied it.
  perform 1 from public.user_profiles p where p.id = p_user_id for share;

  if p_kind = 'food' then
    if not private.health_data_consented(p_user_id) then
      return null;
    end if;
    select f.item_name, f.started_at, jsonb_build_object('food_log', jsonb_build_array(to_jsonb(f)))
      into v_name, v_date, v_content
      from public.food_log f
     where f.id = p_id and f.user_id = p_user_id
       for update;
    if not found then
      return null;
    end if;
    delete from public.food_log f where f.id = p_id;

  elsif p_kind = 'gym_workout' then
    perform 1 from public.gym_workouts w where w.id = p_id and w.user_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.gym_sets s where s.workout_id = p_id for update;
    select w.title, w.started_at, jsonb_build_object(
             'gym_workouts', jsonb_build_array(to_jsonb(w)),
             'gym_sets', coalesce((
               select jsonb_agg(to_jsonb(s) order by s.set_index, s.id)
                 from public.gym_sets s where s.workout_id = p_id), '[]'::jsonb))
      into v_name, v_date, v_content
      from public.gym_workouts w
     where w.id = p_id;
    v_links := jsonb_build_object('app_requests', coalesce((
      select jsonb_agg(to_jsonb(q) - 'user_id' - 'workout_id') from private.mcp_gym_workout_requests q
       where q.user_id = p_user_id and q.workout_id = p_id), '[]'::jsonb));
    delete from public.gym_workouts w where w.id = p_id;

  elsif p_kind = 'gym_routine' then
    perform 1 from public.gym_routines r where r.id = p_id and r.author_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.gym_routine_exercises e where e.routine_id = p_id for update;
    perform 1
       from public.gym_routine_sets s
       join public.gym_routine_exercises e on e.id = s.routine_exercise_id
      where e.routine_id = p_id
        for update of s;
    select r.title, jsonb_build_object(
             'gym_routines', jsonb_build_array(to_jsonb(r)),
             'gym_routine_exercises', coalesce((
               select jsonb_agg(to_jsonb(e) order by e.position, e.id)
                 from public.gym_routine_exercises e where e.routine_id = p_id), '[]'::jsonb),
             'gym_routine_sets', coalesce((
               select jsonb_agg(to_jsonb(s) order by e.position, e.id, s.set_index, s.id)
                 from public.gym_routine_sets s
                 join public.gym_routine_exercises e on e.id = s.routine_exercise_id
                where e.routine_id = p_id), '[]'::jsonb))
      into v_name, v_content
      from public.gym_routines r
     where r.id = p_id;
    v_links := jsonb_build_object(
      'event_ids', coalesce((select jsonb_agg(e.id) from public.events e where e.gym_routine_id = p_id), '[]'::jsonb),
      'app_requests', coalesce((
        select jsonb_agg(to_jsonb(q) - 'user_id' - 'routine_id') from private.mcp_gym_routine_requests q
         where q.user_id = p_user_id and q.routine_id = p_id), '[]'::jsonb));
    delete from public.gym_routines r where r.id = p_id;

  elsif p_kind = 'saved_meal' then
    perform 1 from public.meal_templates t where t.id = p_id and t.user_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.meal_template_items i where i.template_id = p_id for update;
    select t.name, jsonb_build_object(
             'meal_templates', jsonb_build_array(to_jsonb(t)),
             'meal_template_items', coalesce((
               select jsonb_agg(to_jsonb(i) order by i.position, i.id)
                 from public.meal_template_items i where i.template_id = p_id), '[]'::jsonb))
      into v_name, v_content
      from public.meal_templates t
     where t.id = p_id;
    delete from public.meal_templates t where t.id = p_id;

  elsif p_kind = 'recipe' then
    perform 1 from public.recipes r where r.id = p_id and r.user_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.recipe_ingredients i where i.recipe_id = p_id for update;
    select r.name, jsonb_build_object(
             'recipes', jsonb_build_array(to_jsonb(r)),
             'recipe_ingredients', coalesce((
               select jsonb_agg(to_jsonb(i) order by i.position, i.id)
                 from public.recipe_ingredients i where i.recipe_id = p_id), '[]'::jsonb))
      into v_name, v_content
      from public.recipes r
     where r.id = p_id;
    delete from public.recipes r where r.id = p_id;

  elsif p_kind = 'run' then
    if not private.put_run_in_trash(p_user_id, p_id) then
      return null;
    end if;
    return now() + private.deleted_item_lifetime();

  else
    perform 1 from public.session_plans p where p.id = p_id and p.author_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.session_plan_blocks b where b.plan_id = p_id for update;
    perform 1 from public.session_plan_items i where i.plan_id = p_id for update;
    select p.title, jsonb_build_object(
             'session_plans', jsonb_build_array(to_jsonb(p)),
             'session_plan_blocks', coalesce((
               select jsonb_agg(to_jsonb(b) order by b.position, b.id)
                 from public.session_plan_blocks b where b.plan_id = p_id), '[]'::jsonb),
             'session_plan_items', coalesce((
               select jsonb_agg(to_jsonb(i) order by i.position, i.id)
                 from public.session_plan_items i where i.plan_id = p_id), '[]'::jsonb))
      into v_name, v_content
      from public.session_plans p
     where p.id = p_id;
    v_links := jsonb_build_object(
      'event_ids', coalesce((select jsonb_agg(e.id) from public.events e where e.session_plan_id = p_id), '[]'::jsonb),
      'app_request_ids', coalesce((
        select jsonb_agg(q.request_id) from private.mcp_session_plan_requests q
         where q.user_id = p_user_id and q.plan_id = p_id), '[]'::jsonb));
    delete from public.session_plans p where p.id = p_id;
  end if;

  -- An id already in the trash is an item a phone saved again after it was
  -- deleted. The copy deleted last is the one to keep.
  insert into public.deleted_items (user_id, item_kind, item_id, name, item_date, content, links)
  values (p_user_id, p_kind, p_id, v_name, v_date, v_content, v_links)
  on conflict (user_id, item_kind, item_id) do update
    set name = excluded.name, item_date = excluded.item_date, content = excluded.content,
        links = excluded.links, deleted_at = excluded.deleted_at;
  return now() + private.deleted_item_lifetime();
end;
$$;

comment on table public.deleted_items is
  'Items the runner deleted, kept 28 days so they can be restored, and for nothing else: never read for totals, coaching or analytics. No client grants; reached through move_to_trash, restore_deleted_item, list_deleted_items and delete_for_good (decisions § 3202; saved meals and recipes § 3555).';
