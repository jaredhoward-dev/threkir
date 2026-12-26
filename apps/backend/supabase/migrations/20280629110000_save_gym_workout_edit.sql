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
-- Two more functions follow it: one keeps the sets of a workout deleted while
-- its first save was cut short, one lets a backup restore past the mark a
-- delete leaves (decisions § 3408).
--
-- Lock: functions and their grants only (docs/backend/migration_locks.md).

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

-- ─────────────── Sets of a workout deleted before they were saved ───────────────

-- A phone's first save writes the row and then the sets. Cut short between the
-- two, and deleted on another device, the copy in Recently deleted has no sets
-- and only the phone still does. This puts there each set it lacks, after its
-- own, so the delete stands and a restore brings the whole workout back. A set
-- it already has, by what the runner logged, is not added again, so a call
-- whose answer was lost can be repeated.
--
--   kept       the copy holds every set given
--   not_found  no such workout in the caller's Recently deleted
create function public.add_sets_to_trashed_gym_workout(p_id uuid, p_sets jsonb)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_content jsonb;
  v_held jsonb;
  v_added jsonb;
begin
  perform private.require_recently_deleted();
  if p_id is null or jsonb_typeof(p_sets) is distinct from 'array' then
    raise exception 'add_sets_to_trashed_gym_workout: a workout and an array of sets are needed'
      using errcode = '22023';
  end if;
  perform private.lock_gym_workout(p_id);
  select d.content into v_content
    from public.deleted_items d
   where d.user_id = v_uid and d.item_kind = 'gym_workout' and d.item_id = p_id
     and d.deleted_at > now() - private.deleted_item_lifetime()
     for update;
  if not found then
    return 'not_found';
  end if;
  v_held := coalesce(v_content -> 'gym_sets', '[]'::jsonb);

  with held as (
    select btrim(r.exercise_name) as name, r.reps, r.weight_kg, r.rpe, r.duration_s,
           coalesce(r.set_type, 'working') as set_type, count(*) as n
      from jsonb_populate_recordset(null::public.gym_sets, v_held) r
     group by 1, 2, 3, 4, 5, 6
  ), given as (
    select e.ordinality, btrim(r.exercise_name) as name, r.reps, r.weight_kg, r.rpe, r.duration_s,
           coalesce(r.set_type, 'working') as set_type, r.exercise_id,
           row_number() over (
             partition by btrim(r.exercise_name), r.reps, r.weight_kg, r.rpe, r.duration_s, coalesce(r.set_type, 'working')
             order by e.ordinality) as nth
      from jsonb_array_elements(p_sets) with ordinality e
      cross join lateral jsonb_populate_record(null::public.gym_sets, e.value) r
     where btrim(r.exercise_name) <> ''
  ), missing as (
    select g.*, row_number() over (order by g.ordinality) as position
      from given g
      left join held h
        on h.name = g.name and h.set_type = g.set_type
       and h.reps is not distinct from g.reps and h.weight_kg is not distinct from g.weight_kg
       and h.rpe is not distinct from g.rpe and h.duration_s is not distinct from g.duration_s
     where g.nth > coalesce(h.n, 0)
  )
  select jsonb_agg(jsonb_build_object(
           'id', gen_random_uuid(),
           'workout_id', p_id,
           'set_index', m.position - 1 + coalesce(
             (select max((s.value ->> 'set_index')::integer) + 1 from jsonb_array_elements(v_held) s), 0),
           'exercise_name', m.name,
           'exercise_key', public.normalise_exercise_name(m.name),
           'exercise_id', m.exercise_id,
           'reps', m.reps,
           'weight_kg', m.weight_kg,
           'rpe', m.rpe,
           'set_type', m.set_type,
           'duration_s', m.duration_s) order by m.position)
    into v_added
    from missing m;

  if v_added is not null then
    update public.deleted_items d
       set content = jsonb_set(v_content, '{gym_sets}', v_held || v_added)
     where d.user_id = v_uid and d.item_kind = 'gym_workout' and d.item_id = p_id;
  end if;
  return 'kept';
end;
$$;

revoke execute on function public.add_sets_to_trashed_gym_workout(uuid, jsonb) from public, anon;
grant execute on function public.add_sets_to_trashed_gym_workout(uuid, jsonb) to authenticated;

comment on function public.add_sets_to_trashed_gym_workout(uuid, jsonb) is
  'Gives a gym workout in the caller''s Recently deleted the sets a cut-short first save left on the phone: kept, or not_found (decisions § 3420).';

-- ─────────────────── A backup restore past the mark of a delete ───────────────────

-- From 20280628120000_stray_run_files_and_late_deletes.sql, plus the setting
-- restore_gym_workout_row holds for its own insert. It opens the mark only: a
-- workout in Recently deleted is restored from there.
create or replace function private.gym_workouts_skip_trashed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.lock_gym_workout(new.id);
  if (exists (
       select 1 from public.deleted_items d
        where d.user_id = new.user_id and d.item_kind = 'gym_workout' and d.item_id = new.id
          and d.deleted_at > now() - private.deleted_item_lifetime())
      or (current_setting('threkir.gym_workout_restore', true) is distinct from new.id::text
          and exists (
       select 1 from private.unsaved_gym_workout_deletes u
        where u.user_id = new.user_id and u.workout_id = new.id
          and u.deleted_at > now() - interval '1 hour')))
     and private.feature_flag_on_for('recently_deleted', new.user_id)
     and not exists (select 1 from public.gym_workouts w where w.id = new.id) then
    return null;
  end if;
  return new;
end;
$$;

revoke execute on function private.gym_workouts_skip_trashed() from public, anon, authenticated, service_role;

-- The mark stays, so a first save still on its way after the restored workout
-- is deleted for good again is refused as before; while the workout is there,
-- that save finds the id taken. A workout already stored is left as it is.
-- SECURITY INVOKER: the table's own policies decide whose row it may be.
create function public.restore_gym_workout_row(p_row jsonb)
returns boolean
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_row public.gym_workouts;
begin
  if jsonb_typeof(p_row) is distinct from 'object' or p_row ->> 'id' is null or p_row ->> 'started_at' is null then
    raise exception 'restore_gym_workout_row: a workout with its id and start is needed'
      using errcode = '22023';
  end if;
  v_row := jsonb_populate_record(null::public.gym_workouts, p_row);
  perform set_config('threkir.gym_workout_restore', v_row.id::text, true);
  insert into public.gym_workouts (
    id, user_id, title, started_at, duration_s, notes, is_public, external_id, metadata, created_at, last_modified_at
  ) values (
    v_row.id, (select auth.uid()), v_row.title, v_row.started_at, v_row.duration_s, v_row.notes,
    coalesce(v_row.is_public, false), v_row.external_id, coalesce(v_row.metadata, '{}'::jsonb),
    coalesce(v_row.created_at, now()), coalesce(v_row.last_modified_at, now())
  ) on conflict (id) do nothing;
  perform set_config('threkir.gym_workout_restore', '', true);
  return exists (
    select 1 from public.gym_workouts g where g.id = v_row.id and g.user_id = (select auth.uid()));
end;
$$;

revoke execute on function public.restore_gym_workout_row(jsonb) from public, anon;
grant execute on function public.restore_gym_workout_row(jsonb) to authenticated;

comment on function public.restore_gym_workout_row(jsonb) is
  'Puts one gym workout of a backup back for the caller, past the hour a delete holds its id for; false when it is in Recently deleted (decisions § 3420).';
