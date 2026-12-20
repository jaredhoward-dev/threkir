-- One validator for `plan_workouts.structure`, for every writer (issue #1672
-- M3, decisions § 3111). The column took any JSON: text as a distance, 9,999
-- reps and a plain list were all saved, and the phone's workout screens threw
-- on them. The clients carry the same rules with the same words
-- (`workout_structure` parity pair); fixtures/workout_structure_cases.json
-- holds all three to one set of cases.
--
-- A trigger rather than a NOT VALID check: a check is tested again on every
-- update of the row, so a note edited, a day moved or a workout ticked done
-- on an older row with broken steps would be refused. The trigger only looks
-- when the steps themselves change. It fires for every role, SECURITY
-- DEFINER functions and service_role included, so plan creation, copies,
-- coach assignment, the official catalogue and reviewed AI edits all pass
-- through it.

-- The first problem with one numeric field, or null. An absent or null field
-- is fine here; what a part needs is checked by the caller.
create function private.workout_structure_number_error(
  p_part text, p_bag jsonb, p_key text, p_min numeric, p_max numeric, p_whole boolean
)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v jsonb := p_bag -> p_key;
  n numeric;
begin
  if v is null or v = 'null'::jsonb then
    return null;
  end if;
  if jsonb_typeof(v) = 'number' then
    n := (v #>> '{}')::numeric;
    if n between p_min and p_max and (not p_whole or n = trunc(n)) then
      return null;
    end if;
  end if;
  return format('%s.%s must be a %snumber from %s to %s',
    p_part, p_key, case when p_whole then 'whole ' else '' end, p_min, p_max);
end;
$$;

create function private.workout_structure_error(structure jsonb)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  c_parts constant text[] := array['warmup', 'repeats', 'steady', 'cooldown'];
  c_distance_max constant numeric := 1000000;
  c_duration_max constant numeric := 65535;
  v_fields text[];
  v_part text;
  v_extra text;
  v_error text;
  v_seen boolean := false;
  b jsonb;
begin
  if structure is null or structure = 'null'::jsonb then
    return null;
  end if;
  if jsonb_typeof(structure) <> 'object' then
    return 'workout steps must be an object';
  end if;

  select min(k collate "C") into v_extra
    from jsonb_object_keys(structure) k
   where k <> all (c_parts);
  if v_extra is not null then
    return format('workout steps have an unknown part "%s"', v_extra);
  end if;

  foreach v_part in array c_parts loop
    b := structure -> v_part;
    continue when b is null or b = 'null'::jsonb;
    v_seen := true;

    if jsonb_typeof(b) <> 'object' then
      return format('%s must be an object', v_part);
    end if;

    v_fields := case v_part
      when 'repeats' then array['count', 'distance_m', 'duration_s', 'pace_sec_per_km',
                                'recovery_distance_m', 'recovery_duration_s', 'recovery_pace']
      when 'steady' then array['distance_m', 'duration_s', 'pace_sec_per_km']
      else array['distance_m', 'duration_s', 'pace']
    end;
    select min(k collate "C") into v_extra
      from jsonb_object_keys(b) k
     where k <> all (v_fields);
    if v_extra is not null then
      return format('%s has an unknown field "%s"', v_part, v_extra);
    end if;

    v_error := coalesce(
      private.workout_structure_number_error(v_part, b, 'distance_m', 1, c_distance_max, false),
      private.workout_structure_number_error(v_part, b, 'duration_s', 1, c_duration_max, true));
    if v_error is not null then
      return v_error;
    end if;

    if v_part = 'repeats' then
      if coalesce(b -> 'count', 'null'::jsonb) = 'null'::jsonb then
        return 'repeats needs a count';
      end if;
      v_error := coalesce(
        private.workout_structure_number_error(v_part, b, 'count', 1, 200, true),
        private.workout_structure_number_error(v_part, b, 'recovery_distance_m', 0, c_distance_max, false),
        private.workout_structure_number_error(v_part, b, 'recovery_duration_s', 0, c_duration_max, true));
      if v_error is not null then
        return v_error;
      end if;
      if coalesce(b -> 'recovery_pace', 'null'::jsonb)
         not in ('null'::jsonb, '"easy"'::jsonb, '"jog"'::jsonb, '"walk"'::jsonb) then
        return 'repeats.recovery_pace must be one of easy, jog, walk';
      end if;
    end if;

    if v_part in ('repeats', 'steady') then
      v_error := private.workout_structure_number_error(v_part, b, 'pace_sec_per_km', 120, 5940, false);
      if v_error is not null then
        return v_error;
      end if;
    elsif coalesce(b -> 'pace', 'null'::jsonb) not in ('null'::jsonb, '"easy"'::jsonb) then
      return format('%s.pace must be easy', v_part);
    end if;

    if coalesce(b -> 'distance_m', 'null'::jsonb) = 'null'::jsonb
       and coalesce(b -> 'duration_s', 'null'::jsonb) = 'null'::jsonb then
      return format('%s needs a distance or a duration', v_part);
    end if;
  end loop;

  if not v_seen then
    return 'workout steps are empty';
  end if;
  return null;
end;
$$;

revoke execute on function private.workout_structure_number_error(text, jsonb, text, numeric, numeric, boolean)
  from public, anon, authenticated;
revoke execute on function private.workout_structure_error(jsonb) from public, anon, authenticated;

create function private.check_plan_workout_structure()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v_error text;
begin
  if tg_op = 'UPDATE' and new.structure is not distinct from old.structure then
    return new;
  end if;
  v_error := private.workout_structure_error(new.structure);
  if v_error is not null then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = format('plan_workouts: the steps of the workout on %s can''t be saved: %s',
                       new.scheduled_date, v_error);
  end if;
  return new;
end;
$$;

revoke execute on function private.check_plan_workout_structure() from public, anon, authenticated;

create trigger plan_workouts_check_structure
  before insert or update of structure on public.plan_workouts
  for each row execute function private.check_plan_workout_structure();
