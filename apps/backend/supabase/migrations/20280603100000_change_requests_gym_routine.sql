-- A connected app asks to change or delete a gym routine the runner made, and
-- the runner's answer in Threkir is what does it (issue #1684 "Safety design"
-- 2 to 4, P4.5c; decisions § 3282).
--
-- It uses public.change_requests as gym workouts, water, saved meals and runs
-- do (20280430100000, 20280507100000, 20280510100000): its limits, 24 hours,
-- fingerprint, undo and purge. Only the private functions there that know
-- about kinds are replaced, plus the reply to the app and the trigger that
-- drops requests.
--
--   * public.mcp_request_gym_routine_edit(payload) and
--     public.mcp_request_gym_routine_delete(id, request_id): behind
--     `mcp_own_data_write` and the runner's "edit" level for the app. They store
--     a request and change nothing else.
--   * Only a personal routine the runner authored. A club's routine reads as
--     gone; one shared in the public library or followed by a club class is
--     refused by name, because other people see it.
--   * The fingerprint is the routine's content hash (20280315100000) with
--     whether it is shared and whether a class follows it, so a routine edited,
--     shared or attached to a class since the app asked makes the request stale.
--   * "exercises" replaces every exercise and set. An exercise that keeps its
--     place and name keeps what a connected app has no field for: its
--     progression rule, a note the app could not read, each set's tempo, and its
--     superset when no exercise moved. An undo puts back the stored rows, ids
--     included.
--   * An approved delete goes through private.put_in_trash, as every kind does.
--   * Logged workouts are not touched and cannot be: gym_workouts and gym_sets
--     hold no key to a routine's exercises or sets (20280330100000).
--
-- Replaced, each from its latest definition: private.lock_change_item,
-- private.change_item_fingerprint, private.apply_change_edit,
-- private.undo_change_edit and private.change_request_reply from 20280527100000,
-- which added a setting and whose branch each keeps, and
-- private.drop_change_requests from 20280510100000. The CHECK keeps 'setting'
-- for the same reason.
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPN1 no such item, MCPF1 switched
-- off or not allowed, MCPL1 a limit, and MCPP1 for a routine other people see.
--
-- Lock: a CHECK on a table no switch lets anything into in production yet (its
-- scan is of no rows worth the name), functions, and a trigger on gym_routines,
-- which waits for writes in flight and is a catalogue-only step
-- (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

alter table public.change_requests
  drop constraint change_requests_item_kind_check,
  add constraint change_requests_item_kind_check
    check (item_kind in ('gym_workout', 'water_day', 'saved_meal', 'recipe', 'run', 'setting', 'gym_routine'));

-- ─────────────────────────── A routine ───────────────────────────

-- [{ name, modality?, notes?, sets: [{ set_type?, reps?, reps_max?, load?,
-- percent_1rm?, rpe?, rest_s?, duration_s?, distance_m? }] }] with loads in
-- p_unit, checked as mcp_create_gym_routine checks them, in the tables' own
-- columns with loads in kg.
create or replace function private.mcp_gym_routine_payload_exercises(p_exercises jsonb, p_unit jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_max_exercises constant integer := 30;
  c_max_sets constant integer := 20;
  c_lb_kg constant numeric := 0.45359237;
  v_unit text := p_unit #>> '{}';
  v_out jsonb := '[]'::jsonb;
  v_sets jsonb;
  v_ex jsonb;
  v_set jsonb;
  v_ei integer := 0;
  v_si integer;
  v_where text;
  v_set_where text;
  v_name text;
  v_modality text;
  v_ex_notes text;
  v_set_type text;
  v_reps integer;
  v_reps_max integer;
  v_load numeric;
  v_pct numeric;
  v_rpe numeric;
  v_rest integer;
  v_duration integer;
  v_distance numeric;
begin
  if jsonb_typeof(p_unit) is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception 'change: unit must be "kg" or "lb", the unit every load in exercises is given in' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(p_exercises) is distinct from 'array'
     or jsonb_array_length(p_exercises) not between 1 and c_max_exercises then
    raise exception 'change: exercises must be a list of 1 to % exercises', c_max_exercises using errcode = 'MCPV1';
  end if;

  for v_ex in select e from jsonb_array_elements(p_exercises) e loop
    v_ei := v_ei + 1;
    v_where := 'exercise ' || v_ei;
    if jsonb_typeof(v_ex) <> 'object' then
      raise exception '%: must be an object', v_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_gym_known_fields(v_ex, v_where, array['name', 'modality', 'notes', 'sets']);
    v_name := private.mcp_plan_text(v_ex -> 'name', v_where, 'name', 120);
    if v_name is null then
      raise exception '%: name is required', v_where using errcode = 'MCPV1';
    end if;
    v_ex_notes := private.mcp_plan_text(v_ex -> 'notes', v_where, 'notes', 500);
    if private.mcp_gym_text_has_load(v_name) or private.mcp_gym_text_has_load(v_ex_notes) then
      raise exception '%: "%" carries a load in its text; name the exercise alone and put the load on each set (load and unit, or percent_1rm), so the runner can log against it',
        v_where, left(v_name, 60) using errcode = 'MCPV1';
    end if;
    v_modality := coalesce(v_ex ->> 'modality', 'weight_reps');
    if (v_ex ? 'modality' and jsonb_typeof(v_ex -> 'modality') not in ('string', 'null'))
       or v_modality not in ('weight_reps', 'bodyweight_reps', 'time', 'distance') then
      raise exception '%: modality must be weight_reps, bodyweight_reps, time or distance', v_where using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(v_ex -> 'sets') is distinct from 'array'
       or jsonb_array_length(v_ex -> 'sets') not between 1 and c_max_sets then
      raise exception '%: sets must be a list of 1 to % sets', v_where, c_max_sets using errcode = 'MCPV1';
    end if;

    v_sets := '[]'::jsonb;
    v_si := 0;
    for v_set in select s from jsonb_array_elements(v_ex -> 'sets') s loop
      v_si := v_si + 1;
      v_set_where := v_where || ', set ' || v_si;
      if jsonb_typeof(v_set) <> 'object' then
        raise exception '%: must be an object', v_set_where using errcode = 'MCPV1';
      end if;
      perform private.mcp_gym_known_fields(v_set, v_set_where,
        array['set_type', 'reps', 'reps_max', 'load', 'percent_1rm', 'rpe', 'rest_s', 'duration_s', 'distance_m']);
      v_set_type := coalesce(v_set ->> 'set_type', 'working');
      if (v_set ? 'set_type' and jsonb_typeof(v_set -> 'set_type') not in ('string', 'null'))
         or v_set_type not in ('warmup', 'working', 'dropset', 'amrap', 'failure', 'backoff') then
        raise exception '%: set_type must be warmup, working, dropset, amrap, failure or backoff', v_set_where
          using errcode = 'MCPV1';
      end if;
      v_reps := private.mcp_gym_number(v_set -> 'reps', v_set_where, 'reps', 1, 100, true);
      v_reps_max := private.mcp_gym_number(v_set -> 'reps_max', v_set_where, 'reps_max', 1, 100, true);
      v_load := private.mcp_gym_number(v_set -> 'load', v_set_where, 'load',
        0, case v_unit when 'lb' then 2200 else 1000 end, false);
      v_pct := private.mcp_gym_number(v_set -> 'percent_1rm', v_set_where, 'percent_1rm', 1, 120, false);
      v_rpe := private.mcp_gym_number(v_set -> 'rpe', v_set_where, 'rpe', 1, 10, false);
      v_rest := private.mcp_gym_number(v_set -> 'rest_s', v_set_where, 'rest_s', 0, 3600, true);
      v_duration := private.mcp_gym_number(v_set -> 'duration_s', v_set_where, 'duration_s', 1, 14400, true);
      v_distance := private.mcp_gym_number(v_set -> 'distance_m', v_set_where, 'distance_m', 1, 100000, false);

      if v_reps_max is not null and (v_reps is null or v_reps_max < v_reps) then
        raise exception '%: reps_max needs reps, and must be at least reps', v_set_where using errcode = 'MCPV1';
      end if;
      if v_load is not null and v_pct is not null then
        raise exception '%: give load or percent_1rm, not both', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality <> 'weight_reps' and (v_load is not null or v_pct is not null) then
        raise exception '%: a % exercise takes no load; use modality weight_reps for a loaded lift', v_set_where, v_modality
          using errcode = 'MCPV1';
      end if;
      if v_modality in ('weight_reps', 'bodyweight_reps') and v_reps is null and v_set_type not in ('amrap', 'failure') then
        raise exception '%: reps is required (or set_type amrap or failure)', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality = 'time' and v_duration is null then
        raise exception '%: a time exercise needs duration_s', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality = 'distance' and v_distance is null then
        raise exception '%: a distance exercise needs distance_m', v_set_where using errcode = 'MCPV1';
      end if;

      v_sets := v_sets || jsonb_build_object(
        'set_type', v_set_type, 'target_reps_min', v_reps, 'target_reps_max', coalesce(v_reps_max, v_reps),
        'target_weight_kg', round(case v_unit when 'lb' then v_load * c_lb_kg else v_load end, 2),
        'target_percent_1rm', v_pct, 'target_rpe', round(v_rpe, 1), 'rest_s', v_rest,
        'target_duration_s', v_duration, 'target_distance_m', round(v_distance, 2));
    end loop;
    v_out := v_out || jsonb_build_object('exercise_name', v_name, 'modality', v_modality, 'notes', v_ex_notes, 'sets', v_sets);
  end loop;
  return v_out;
end;
$$;

-- A routine's exercises in the shape above.
create or replace function private.gym_routine_exercises_of(p_routine_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'exercise_name', e.exercise_name, 'modality', e.modality, 'notes', e.notes,
           'sets', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'set_type', s.set_type, 'target_reps_min', s.target_reps_min, 'target_reps_max', s.target_reps_max,
                      'target_weight_kg', s.target_weight_kg, 'target_percent_1rm', s.target_percent_1rm,
                      'target_rpe', s.target_rpe, 'rest_s', s.rest_s, 'target_duration_s', s.target_duration_s,
                      'target_distance_m', s.target_distance_m) order by s.set_index, s.id)
               from public.gym_routine_sets s where s.routine_exercise_id = e.id), '[]'::jsonb))
           order by e.position, e.superset_order nulls first, e.id), '[]'::jsonb)
    from public.gym_routine_exercises e
   where e.routine_id = p_routine_id;
$$;

-- Null when the routine is gone, no longer the runner's, or a club's.
create or replace function private.gym_routine_change_fingerprint(p_user_id uuid, p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select concat_ws('/', private.gym_routine_content_hash(r.id), r.is_public_template,
                   exists (select 1 from public.events e where e.gym_routine_id = r.id))
    from public.gym_routines r
   where r.id = p_id and r.author_id = p_user_id and r.club_id is null;
$$;

-- The runner's own personal routine, locked. One other people see is refused.
create or replace function private.gym_routine_to_change(p_user_id uuid, p_id uuid)
returns public.gym_routines
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_routine public.gym_routines;
begin
  select r.* into v_routine
    from public.gym_routines r
   where r.id = p_id and r.author_id = p_user_id and r.club_id is null
     for update;
  if not found then
    raise exception 'The runner has no gym routine of their own with that id; take it from list_gym_routines. A club''s routine cannot be changed by a connected app.'
      using errcode = 'MCPN1';
  end if;
  if v_routine.is_public_template then
    raise exception 'This routine is shared in the public library, so other people see it; the runner can change, unshare or delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.events e where e.gym_routine_id = p_id) then
    raise exception 'A club class follows this routine, so a change would reach the class; the runner can change that in Threkir.'
      using errcode = 'MCPP1';
  end if;
  return v_routine;
end;
$$;

create or replace function private.apply_gym_routine_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_after constant jsonb := p_request.after;
  v_routine public.gym_routines;
  v_original jsonb;
  v_same_order boolean;
  v_ex jsonb;
  v_old jsonb;
  v_position integer;
  v_ex_id uuid;
begin
  select r.* into v_routine
    from public.gym_routines r
   where r.id = p_request.item_id and r.author_id = p_request.user_id and r.club_id is null;
  if not found then
    return null;
  end if;
  v_original := jsonb_build_object('title', v_routine.title, 'notes', v_routine.notes);

  if v_after ? 'exercises' then
    v_original := v_original || jsonb_build_object(
      'gym_routine_exercises', (
        select coalesce(jsonb_agg(to_jsonb(e) order by e.position, e.id), '[]'::jsonb)
          from public.gym_routine_exercises e where e.routine_id = v_routine.id),
      'gym_routine_sets', (
        select coalesce(jsonb_agg(to_jsonb(s) order by e.position, s.set_index, s.id), '[]'::jsonb)
          from public.gym_routine_sets s
          join public.gym_routine_exercises e on e.id = s.routine_exercise_id
         where e.routine_id = v_routine.id));
    select coalesce(array_agg(o.value ->> 'exercise_key' order by (o.value ->> 'position')::integer), '{}')
           = coalesce((select array_agg(public.normalise_exercise_name(n.value ->> 'exercise_name') order by n.ordinality)
                         from jsonb_array_elements(v_after -> 'exercises') with ordinality n), '{}')
      into v_same_order
      from jsonb_array_elements(v_original -> 'gym_routine_exercises') o;

    delete from public.gym_routine_exercises e where e.routine_id = v_routine.id;
    for v_ex, v_position in
      select n.value, (n.ordinality - 1)::integer
        from jsonb_array_elements(v_after -> 'exercises') with ordinality n
       order by n.ordinality
    loop
      select o.value into v_old
        from jsonb_array_elements(v_original -> 'gym_routine_exercises') o
       where (o.value ->> 'position')::integer = v_position
         and o.value ->> 'exercise_key' = public.normalise_exercise_name(v_ex ->> 'exercise_name')
       limit 1;
      if not found then
        v_old := null;
      end if;
      insert into public.gym_routine_exercises as x (routine_id, exercise_name, exercise_key, position, modality, notes)
      values (
        v_routine.id, v_ex ->> 'exercise_name', public.normalise_exercise_name(v_ex ->> 'exercise_name'), v_position,
        v_ex ->> 'modality',
        case when v_ex ->> 'notes' is null and private.mcp_mentions_heart_rate(v_old ->> 'notes')
             then v_old ->> 'notes' else v_ex ->> 'notes' end)
      returning x.id into v_ex_id;
      if v_old is not null then
        update public.gym_routine_exercises x
           set progression = v_old ->> 'progression',
               progression_params = coalesce(v_old -> 'progression_params', '{}'::jsonb),
               superset_group = case when v_same_order then (v_old ->> 'superset_group')::integer end,
               superset_order = case when v_same_order then (v_old ->> 'superset_order')::integer end
         where x.id = v_ex_id;
      end if;
      insert into public.gym_routine_sets (
        routine_exercise_id, set_index, set_type, target_reps_min, target_reps_max, target_weight_kg,
        target_percent_1rm, target_rpe, rest_s, target_duration_s, target_distance_m, tempo)
      select v_ex_id, (s.ordinality - 1)::integer, s.value ->> 'set_type',
             (s.value ->> 'target_reps_min')::integer, (s.value ->> 'target_reps_max')::integer,
             (s.value ->> 'target_weight_kg')::numeric, (s.value ->> 'target_percent_1rm')::numeric,
             (s.value ->> 'target_rpe')::numeric, (s.value ->> 'rest_s')::integer,
             (s.value ->> 'target_duration_s')::integer, (s.value ->> 'target_distance_m')::numeric,
             (select t.value ->> 'tempo' from jsonb_array_elements(v_original -> 'gym_routine_sets') t
               where t.value ->> 'routine_exercise_id' = v_old ->> 'id'
                 and (t.value ->> 'set_index')::integer = (s.ordinality - 1)::integer
               limit 1)
        from jsonb_array_elements(v_ex -> 'sets') with ordinality s;
    end loop;
  end if;

  -- last_modified_at moves on, as the app's own save moves it, so that a phone
  -- holding the older copy takes this one.
  update public.gym_routines r
     set title = case when v_after ? 'title' then v_after ->> 'title' else r.title end,
         notes = case when v_after ? 'notes' then v_after ->> 'notes' else r.notes end,
         exercise_count = case when v_after ? 'exercises' then jsonb_array_length(v_after -> 'exercises') else r.exercise_count end,
         last_modified_at = greatest(now(), r.last_modified_at + interval '1 millisecond')
   where r.id = v_routine.id;
  return v_original;
end;
$$;

create or replace function private.undo_gym_routine_edit(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_original constant jsonb := p_request.original;
begin
  if v_original ? 'gym_routine_exercises' then
    delete from public.gym_routine_exercises e where e.routine_id = p_request.item_id;
    perform private.insert_saved_rows('gym_routine_exercises', v_original -> 'gym_routine_exercises');
    perform private.insert_saved_rows('gym_routine_sets', v_original -> 'gym_routine_sets');
  end if;
  update public.gym_routines r
     set title = v_original ->> 'title',
         notes = v_original ->> 'notes',
         exercise_count = case when v_original ? 'gym_routine_exercises'
                               then jsonb_array_length(v_original -> 'gym_routine_exercises') else r.exercise_count end,
         last_modified_at = greatest(now(), r.last_modified_at + interval '1 millisecond')
   where r.id = p_request.item_id and r.author_id = p_request.user_id;
end;
$$;

revoke execute on function private.mcp_gym_routine_payload_exercises(jsonb, jsonb) from public, anon, authenticated, service_role;
revoke execute on function private.gym_routine_exercises_of(uuid) from public, anon, authenticated, service_role;
revoke execute on function private.gym_routine_change_fingerprint(uuid, uuid) from public, anon, authenticated, service_role;
revoke execute on function private.gym_routine_to_change(uuid, uuid) from public, anon, authenticated, service_role;
revoke execute on function private.apply_gym_routine_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_gym_routine_edit(public.change_requests) from public, anon, authenticated, service_role;

-- ─────────────────────────── What differs between kinds of item ───────────────────────────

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
    when 'gym_routine' then
      perform 1 from public.gym_routines r
        where r.id = p_request.item_id and r.author_id = p_request.user_id for update;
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
    when 'gym_routine' then private.gym_routine_change_fingerprint(p_request.user_id, p_request.item_id)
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
    when 'gym_routine' then private.apply_gym_routine_edit(p_request)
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
    when 'gym_routine' then perform private.undo_gym_routine_edit(p_request);
    -- No else: a kind with no undo here raises, and nothing is recorded as undone.
  end case;
  return true;
end;
$$;

-- From 20280527100000, plus a routine.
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
              when 'gym_routine' then jsonb_build_object('routine_id', c.item_id)
              else jsonb_build_object('saved_meal_id', c.item_id)
            end
    from public.change_requests c
   where c.id = p_id;
$$;

-- From 20280510100000, plus routines.
create or replace function private.drop_change_requests()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'deleted_items' then
    delete from public.change_requests c
     where c.item_id = old.item_id and c.user_id = old.user_id and c.item_kind = old.item_kind;
  else
    delete from public.change_requests c
     where c.item_id = old.id
       and c.item_kind = case tg_table_name
                           when 'gym_workouts' then 'gym_workout' when 'recipes' then 'recipe' when 'runs' then 'run'
                           when 'gym_routines' then 'gym_routine'
                           else 'saved_meal' end
       and not (c.action = 'delete' and c.status = 'applied');
  end if;
  return null;
end;
$$;

create trigger gym_routines_drop_change_requests
  after delete on public.gym_routines
  for each row execute function private.drop_change_requests();

-- ─────────────────────────── Asking ───────────────────────────

-- payload: { request_id, routine_id, title?, notes?,
--            exercises? and unit: every exercise the routine is to have, as in
--            mcp_create_gym_routine }
-- A field left out stays as it is. notes may be null, which clears them.
create or replace function public.mcp_request_gym_routine_edit(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_routine public.gym_routines;
  v_id uuid;
  v_field text;
  v_text text;
  v_old jsonb;
  v_new jsonb := '{}'::jsonb;
begin
  perform private.mcp_require_level('edit');
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change', array['request_id', 'routine_id', 'title', 'notes', 'unit', 'exercises']);
  if jsonb_typeof(payload -> 'routine_id') is distinct from 'string'
     or (payload ->> 'routine_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'change: routine_id is not a routine id' using errcode = 'MCPV1';
  end if;

  foreach v_field in array array['title', 'notes'] loop
    if payload ? v_field then
      v_text := private.mcp_plan_text(payload -> v_field, 'change', v_field, case v_field when 'title' then 120 else 1000 end);
      if v_field = 'title' and v_text is null then
        raise exception 'change: a routine needs a title; leave title out to keep the one it has' using errcode = 'MCPV1';
      end if;
      if private.mcp_mentions_heart_rate(v_text) then
        raise exception 'change: a connected app cannot write heart rate into the %; leave it out', v_field using errcode = 'MCPV1';
      end if;
      if private.mcp_gym_text_has_load(v_text) then
        raise exception 'change: the title and notes must not carry a load; put each load on its set (load and unit, or percent_1rm)'
          using errcode = 'MCPV1';
      end if;
      v_new := v_new || jsonb_build_object(v_field, v_text);
    end if;
  end loop;
  if payload ? 'exercises' then
    v_new := v_new || jsonb_build_object(
      'exercises', private.mcp_gym_routine_payload_exercises(payload -> 'exercises', payload -> 'unit'));
  elsif payload ? 'unit' then
    raise exception 'change: unit goes with exercises; leave it out when the exercises stay' using errcode = 'MCPV1';
  end if;
  if v_new = '{}'::jsonb then
    raise exception 'change: give at least one of title, notes and exercises' using errcode = 'MCPV1';
  end if;

  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('gym_routine' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;

  v_routine := private.gym_routine_to_change(v_uid, (payload ->> 'routine_id')::uuid);

  -- What the app sent stays in the request whether or not it differs: a title
  -- or note that mentions heart rate is held back from it, and a refusal must
  -- not tell it what the routine holds.
  v_old := jsonb_build_object(
    'title', v_routine.title, 'notes', v_routine.notes, 'exercises', private.gym_routine_exercises_of(v_routine.id));
  select jsonb_object_agg(n.key, v_old -> n.key), jsonb_object_agg(n.key, n.value)
    into v_request.before, v_request.after
    from jsonb_each(v_new) n;

  v_request.user_id := v_uid;
  v_request.item_kind := 'gym_routine';
  v_request.item_id := v_routine.id;
  v_request.item_name := left(v_routine.title, 120);
  v_request.action := 'edit';
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

create or replace function public.mcp_request_gym_routine_delete(p_routine_id uuid, p_request_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_routine public.gym_routines;
  v_id uuid;
begin
  perform private.mcp_require_level('edit');
  v_request.request_id := p_request_id;
  v_request.payload_hash := encode(sha256(convert_to('delete gym_routine' || coalesce(p_routine_id::text, ''), 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  if not private.recently_deleted_enabled() then
    raise exception 'Recently deleted is not switched on for this runner, so a delete could not be undone and a connected app cannot ask for one. The runner can delete the routine in Threkir.'
      using errcode = 'MCPF1';
  end if;
  v_routine := private.gym_routine_to_change(v_uid, p_routine_id);

  v_request.user_id := v_uid;
  v_request.item_kind := 'gym_routine';
  v_request.item_id := v_routine.id;
  v_request.item_name := left(v_routine.title, 120);
  v_request.action := 'delete';
  v_request.before := jsonb_build_object(
    'title', v_routine.title, 'exercise_count', v_routine.exercise_count,
    'workouts_kept', (select count(*) from public.gym_workouts g
                       where g.user_id = v_uid and g.metadata ->> 'routine_id' = v_routine.id::text));
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_gym_routine_edit(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_request_gym_routine_delete(uuid, text) from public, anon, authenticated;
grant execute on function public.mcp_request_gym_routine_edit(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_request_gym_routine_delete(uuid, text) to mcp_connector, service_role;
