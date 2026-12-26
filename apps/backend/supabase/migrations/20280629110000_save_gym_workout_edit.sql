-- An edit to a logged gym workout, only over the version it was made on
-- (decisions § 3420). The shape is save_gym_routine's (20280330100000).
--
-- Web and the phone wrote a workout's row and then deleted and re-inserted its
-- sets, by id alone, so an edit made on one device took the sets logged on the
-- other with it, and a reader between the two statements saw a workout with no
-- sets.
--
-- SECURITY INVOKER: the tables' own policies still decide. The author check is
-- on top of them because gym_workouts is also readable when public.
--
--   saved     the edit is stored
--   changed   nothing written: the workout is not the version named
--   gone      nothing written: there is no such workout of the caller's
-- `saved` and `changed` carry the workout and its sets as they now stand, read
-- under the row's lock, so a client that merges does it over one version and
-- not over a row and a set list read apart.
--
-- p_expected_last_modified_at null always answers `changed`: a client with no
-- record of the version its edit was made on reads first.
-- p_expected_sets is the set list that version had. Older app versions stamp
-- the row before they replace its sets, so the stamp alone does not say that
-- the sets are the ones read. Each is compared as the columns store it. Null
-- skips the comparison, for an edit that leaves the sets alone.
-- p_patch holds the columns to change: title, duration_s, notes, is_public,
-- metadata. A key that is absent is left alone; any other is ignored.
-- p_sets replaces the whole set list; null leaves it.
--
-- last_modified_at always moves forward, past a stamp from a device whose
-- clock runs ahead, because the phone keeps the newer of two copies.
--
-- gym_workouts_keep_finished (20280601100100) still refuses a draft over a
-- finished workout.
--
-- Lock: a function and its grants only (docs/backend/migration_locks.md).

create function public.save_gym_workout_edit(
  p_id uuid,
  p_expected_last_modified_at timestamptz,
  p_expected_sets jsonb,
  p_patch jsonb,
  p_sets jsonb
)
returns jsonb
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_stored timestamptz;
  v_status text := 'changed';
  v_same_sets boolean := true;
  v_answer jsonb;
begin
  select g.last_modified_at into v_stored
    from public.gym_workouts g
   where g.id = p_id and g.user_id = (select auth.uid())
     for update;
  if not found then
    return jsonb_build_object('status', 'gone');
  end if;
  if (p_expected_sets is not null and jsonb_typeof(p_expected_sets) <> 'array')
     or (p_sets is not null and jsonb_typeof(p_sets) <> 'array')
     or jsonb_typeof(coalesce(p_patch, '{}'::jsonb)) <> 'object' then
    raise exception 'save_gym_workout_edit: sets are arrays and the patch an object'
      using errcode = '22023';
  end if;

  if p_expected_sets is not null then
    select not exists (
      select 1
        from (
          select (e.ordinality - 1) as position, r.*
            from jsonb_array_elements(p_expected_sets) with ordinality e
            cross join lateral jsonb_populate_record(null::public.gym_sets, e.value) r
        ) w
        full join (
          select row_number() over (order by s.set_index, s.id) - 1 as position, s.*
            from public.gym_sets s
           where s.workout_id = p_id
        ) h on h.position = w.position
       where h.id is null
          or w.position is null
          or btrim(h.exercise_name) is distinct from btrim(w.exercise_name)
          or h.reps is distinct from w.reps
          or h.weight_kg is distinct from w.weight_kg
          or h.rpe is distinct from w.rpe
          or h.duration_s is distinct from w.duration_s
          or h.set_type is distinct from coalesce(w.set_type, 'working')
    ) into v_same_sets;
  end if;

  if v_stored = p_expected_last_modified_at and v_same_sets then
    update public.gym_workouts g
       set title = case when p_patch ? 'title' then p_patch ->> 'title' else g.title end,
           duration_s = case when p_patch ? 'duration_s' then (p_patch ->> 'duration_s')::integer else g.duration_s end,
           notes = case when p_patch ? 'notes' then p_patch ->> 'notes' else g.notes end,
           is_public = case when p_patch ? 'is_public' then (p_patch ->> 'is_public')::boolean else g.is_public end,
           metadata = case when jsonb_typeof(p_patch -> 'metadata') = 'object' then p_patch -> 'metadata' else g.metadata end,
           last_modified_at = greatest(now(), v_stored + interval '1 millisecond')
     where g.id = p_id;
    if p_sets is not null then
      delete from public.gym_sets s where s.workout_id = p_id;
      insert into public.gym_sets (
        workout_id, set_index, exercise_name, reps, weight_kg, rpe, set_type, duration_s, exercise_id
      )
      select p_id, (e.ordinality - 1)::integer, btrim(r.exercise_name), r.reps, r.weight_kg, r.rpe,
             coalesce(r.set_type, 'working'), r.duration_s, r.exercise_id
        from jsonb_array_elements(p_sets) with ordinality e
        cross join lateral jsonb_populate_record(null::public.gym_sets, e.value) r
       order by e.ordinality;
    end if;
    v_status := 'saved';
  end if;

  select jsonb_build_object(
           'status', v_status,
           'workout', to_jsonb(g),
           'sets', coalesce((
             select jsonb_agg(to_jsonb(s) order by s.set_index, s.id)
               from public.gym_sets s where s.workout_id = g.id), '[]'::jsonb))
    into v_answer
    from public.gym_workouts g
   where g.id = p_id;
  return v_answer;
end;
$$;

revoke execute on function public.save_gym_workout_edit(uuid, timestamptz, jsonb, jsonb, jsonb) from public, anon;
grant execute on function public.save_gym_workout_edit(uuid, timestamptz, jsonb, jsonb, jsonb) to authenticated;

comment on function public.save_gym_workout_edit(uuid, timestamptz, jsonb, jsonb, jsonb) is
  'Edits one of the caller''s gym workouts, columns and sets together, only over the version named: saved, changed (nothing written) or gone, the first two with the workout and sets as they stand (decisions § 3420).';
