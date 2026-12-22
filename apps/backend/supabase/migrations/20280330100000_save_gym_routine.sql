-- The web editor's save of an existing gym routine, in one transaction and
-- only over the version the editor opened (issue #1684 P4.5a; decisions
-- § 3161). The shape is save_session_plan's (20280306120000).
--
-- SECURITY INVOKER: the tables' own policies still decide. On top of them only
-- the author edits: a club admin may rename or remove a club template
-- (20270109_001) but has no write on its exercises, so for anyone but the
-- author the routine reads as gone, the same as a deleted one.
--
-- `status` is an answer rather than an error, because both refusals are
-- ordinary outcomes the editor offers a way out of:
--   saved     last_modified_at is the new version
--   changed   nothing written; last_modified_at is the version now stored
--   gone      nothing written; last_modified_at is null
--
-- payload: { title, notes,
--            exercises: [{ id, exercise_name, superset_group, superset_order,
--                          modality, progression, progression_params,
--                          sets: [{ id, set_type, target_reps_min,
--                                   target_reps_max, target_weight_kg,
--                                   target_percent_1rm, target_rpe, rest_s,
--                                   target_duration_s, target_distance_m }] }] }
-- Order is the array's. A row whose id is still this routine's keeps it, and
-- with it the columns the editor has no field for (an exercise's notes, a
-- set's tempo); any other is inserted. An exercise renamed into another lift
-- drops its notes, which were written about the old one.
--
-- Logged workouts are not touched and cannot be: gym_workouts and gym_sets
-- hold no key to a routine's exercises or sets, only metadata.routine_id, and
-- a finished session froze its targets in metadata.gym_step_results.
--
-- last_modified_at always moves forward, past a stamp from a device whose
-- clock runs ahead, because the phone keeps the newer of two copies.
--
-- Lock: a function and its grants only (docs/backend/migration_locks.md).

create or replace function public.save_gym_routine(
  p_id uuid,
  p_expected_last_modified_at timestamptz,
  payload jsonb
)
returns table (status text, last_modified_at timestamptz)
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_stored timestamptz;
  v_ex jsonb;
  v_set jsonb;
  v_position integer;
  v_set_index integer;
  v_ex_id uuid;
  v_set_id uuid;
  v_ex_ids uuid[] := '{}';
  v_set_ids uuid[];
begin
  select r.last_modified_at into v_stored
    from public.gym_routines r
   where r.id = p_id and r.author_id = (select auth.uid())
     for update;
  if not found then
    return query select 'gone'::text, null::timestamptz;
    return;
  end if;
  if v_stored is distinct from p_expected_last_modified_at then
    return query select 'changed'::text, v_stored;
    return;
  end if;
  if jsonb_typeof(payload -> 'exercises') is distinct from 'array'
     or jsonb_array_length(payload -> 'exercises') = 0 then
    raise exception 'save_gym_routine: a routine needs at least one exercise'
      using errcode = '22023';
  end if;

  update public.gym_routines r
     set title = btrim(payload ->> 'title'),
         notes = nullif(btrim(payload ->> 'notes'), ''),
         exercise_count = jsonb_array_length(payload -> 'exercises'),
         last_modified_at = greatest(now(), v_stored + interval '1 millisecond')
   where r.id = p_id;

  for v_ex, v_position in
    select e.value, (e.ordinality - 1)::integer
      from jsonb_array_elements(payload -> 'exercises') with ordinality e
     order by e.ordinality
  loop
    v_ex_id := null;
    update public.gym_routine_exercises x
       set exercise_name = btrim(v_ex ->> 'exercise_name'),
           position = v_position,
           superset_group = (v_ex ->> 'superset_group')::integer,
           superset_order = (v_ex ->> 'superset_order')::integer,
           modality = v_ex ->> 'modality',
           progression = v_ex ->> 'progression',
           progression_params = coalesce(v_ex -> 'progression_params', '{}'::jsonb),
           notes = case when x.exercise_key = public.normalise_exercise_name(btrim(v_ex ->> 'exercise_name'))
                        then x.notes end
     where x.id = (v_ex ->> 'id')::uuid and x.routine_id = p_id
       and not (x.id = any(v_ex_ids))
    returning x.id into v_ex_id;
    if v_ex_id is null then
      insert into public.gym_routine_exercises as x (
        routine_id, exercise_name, position, superset_group, superset_order,
        modality, progression, progression_params
      )
      values (
        p_id, btrim(v_ex ->> 'exercise_name'), v_position,
        (v_ex ->> 'superset_group')::integer, (v_ex ->> 'superset_order')::integer,
        v_ex ->> 'modality', v_ex ->> 'progression',
        coalesce(v_ex -> 'progression_params', '{}'::jsonb)
      )
      returning x.id into v_ex_id;
    end if;
    v_ex_ids := v_ex_ids || v_ex_id;

    v_set_ids := '{}';
    for v_set, v_set_index in
      select s.value, (s.ordinality - 1)::integer
        from jsonb_array_elements(v_ex -> 'sets') with ordinality s
       order by s.ordinality
    loop
      v_set_id := null;
      update public.gym_routine_sets t
         set set_index = v_set_index,
             set_type = v_set ->> 'set_type',
             target_reps_min = (v_set ->> 'target_reps_min')::integer,
             target_reps_max = (v_set ->> 'target_reps_max')::integer,
             target_weight_kg = (v_set ->> 'target_weight_kg')::numeric,
             target_percent_1rm = (v_set ->> 'target_percent_1rm')::numeric,
             target_rpe = (v_set ->> 'target_rpe')::numeric,
             rest_s = (v_set ->> 'rest_s')::integer,
             target_duration_s = (v_set ->> 'target_duration_s')::integer,
             target_distance_m = (v_set ->> 'target_distance_m')::numeric
       where t.id = (v_set ->> 'id')::uuid and t.routine_exercise_id = v_ex_id
         and not (t.id = any(v_set_ids))
      returning t.id into v_set_id;
      if v_set_id is null then
        insert into public.gym_routine_sets as t (
          routine_exercise_id, set_index, set_type, target_reps_min, target_reps_max,
          target_weight_kg, target_percent_1rm, target_rpe, rest_s,
          target_duration_s, target_distance_m
        )
        values (
          v_ex_id, v_set_index, v_set ->> 'set_type',
          (v_set ->> 'target_reps_min')::integer, (v_set ->> 'target_reps_max')::integer,
          (v_set ->> 'target_weight_kg')::numeric, (v_set ->> 'target_percent_1rm')::numeric,
          (v_set ->> 'target_rpe')::numeric, (v_set ->> 'rest_s')::integer,
          (v_set ->> 'target_duration_s')::integer, (v_set ->> 'target_distance_m')::numeric
        )
        returning t.id into v_set_id;
      end if;
      v_set_ids := v_set_ids || v_set_id;
    end loop;
    delete from public.gym_routine_sets t
     where t.routine_exercise_id = v_ex_id and not (t.id = any(v_set_ids));
  end loop;

  delete from public.gym_routine_exercises x
   where x.routine_id = p_id and not (x.id = any(v_ex_ids));

  return query select 'saved'::text, r.last_modified_at from public.gym_routines r where r.id = p_id;
end;
$$;

revoke execute on function public.save_gym_routine(uuid, timestamptz, jsonb) from public, anon;
grant execute on function public.save_gym_routine(uuid, timestamptz, jsonb) to authenticated;
