-- The first save of a gym workout is noted like every later one, and a session
-- discarded while that save is out stays discarded (decisions § 3627).
--
-- create_gym_workout stores a workout under the id its client chose, with its
-- sets, in one transaction, and notes the id of the save that made it. When the
-- workout is already there it writes nothing and answers with the one stored.
-- save_gym_workout_edit says which first save made it (`landed`), so a client no
-- longer works that out from the sets. The insert it replaces stays allowed: installed apps
-- use it, and a workout made that way has no first save noted.
--
-- discard_gym_session deletes a session and holds its id for an hour whether or
-- not Recently deleted is on. Until now only move_to_trash held it, so with
-- that switch off a first save still on its way came back after the discard.
-- The hold therefore no longer asks for the switch; a workout in Recently
-- deleted is still only refused while it is on.
--
-- Lock (docs/backend/migration_locks.md): functions only, no table touched.

-- SECURITY INVOKER: the table's own policies decide whose row it may be.
create function public.create_gym_workout(
  p_workout jsonb,
  p_sets jsonb,
  p_save_id uuid
)
returns jsonb
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_new public.gym_workouts;
  v_status text := 'changed';
  v_answer jsonb;
begin
  if jsonb_typeof(p_workout) is distinct from 'object'
     or p_workout ->> 'id' is null or p_workout ->> 'started_at' is null
     or jsonb_typeof(p_sets) is distinct from 'array' or p_save_id is null then
    raise exception 'create_gym_workout: a workout with its id and start, its sets and the id of the save are needed'
      using errcode = '22023';
  end if;
  v_new := jsonb_populate_record(null::public.gym_workouts, p_workout);
  insert into public.gym_workouts (
    id, user_id, title, started_at, duration_s, notes, is_public, external_id, metadata, last_modified_at
  ) values (
    v_new.id, (select auth.uid()), v_new.title, v_new.started_at, v_new.duration_s, v_new.notes,
    coalesce(v_new.is_public, false), v_new.external_id, coalesce(v_new.metadata, '{}'::jsonb),
    coalesce(v_new.last_modified_at, now())
  ) on conflict (id) do nothing;
  if found then
    insert into public.gym_sets (
      workout_id, set_index, exercise_name, reps, weight_kg, rpe, set_type, duration_s, exercise_id
    )
    select v_new.id, (e.ordinality - 1)::integer, btrim(r.exercise_name), r.reps, r.weight_kg, r.rpe,
           coalesce(r.set_type, 'working'), r.duration_s, r.exercise_id
      from jsonb_array_elements(p_sets) with ordinality e
      cross join lateral jsonb_populate_record(null::public.gym_sets, e.value) r
     order by e.ordinality;
    perform private.note_gym_workout_save(v_new.id, p_save_id);
    v_status := 'saved';
  end if;

  select jsonb_build_object('status', v_status, 'workout', to_jsonb(g))
    into v_answer
    from public.gym_workouts g
   where g.id = v_new.id and g.user_id = (select auth.uid());
  return coalesce(v_answer, jsonb_build_object('status', 'gone'));
end;
$$;

revoke execute on function public.create_gym_workout(jsonb, jsonb, uuid) from public, anon;
grant execute on function public.create_gym_workout(jsonb, jsonb, uuid) to authenticated;

comment on function public.create_gym_workout(jsonb, jsonb, uuid) is
  'Stores the caller''s new gym workout with its sets under the id it names: saved, changed (the id is already theirs, nothing written) or gone (it was deleted, or the id is not theirs). The first two carry the workout as it stands (decisions § 3627).';

create function public.discard_gym_session(p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_deleted boolean;
begin
  if v_uid is null then
    raise exception 'discard_gym_session: sign in first' using errcode = '42501';
  end if;
  if p_id is null then
    raise exception 'discard_gym_session: a workout id is needed' using errcode = '22023';
  end if;
  perform private.lock_gym_workout(p_id);
  delete from public.gym_workouts g where g.id = p_id and g.user_id = v_uid;
  v_deleted := found;
  perform private.note_unsaved_gym_workout_delete(v_uid, p_id);
  return case when v_deleted then 'deleted' else 'not_found' end;
end;
$$;

revoke execute on function public.discard_gym_session(uuid) from public, anon;
grant execute on function public.discard_gym_session(uuid) to authenticated;

comment on function public.discard_gym_session(uuid) is
  'Deletes the caller''s gym session with no way back and refuses its first save for an hour, should it still be on its way: deleted, or not_found (decisions § 3627).';

-- From 20280629110000_save_gym_workout_edit.sql; only the switch moved.
create or replace function private.gym_workouts_skip_trashed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.lock_gym_workout(new.id);
  if ((private.feature_flag_on_for('recently_deleted', new.user_id)
       and exists (
       select 1 from public.deleted_items d
        where d.user_id = new.user_id and d.item_kind = 'gym_workout' and d.item_id = new.id
          and d.deleted_at > now() - private.deleted_item_lifetime()))
      or (current_setting('threkir.gym_workout_restore', true) is distinct from new.id::text
          and exists (
       select 1 from private.unsaved_gym_workout_deletes u
        where u.user_id = new.user_id and u.workout_id = new.id
          and u.deleted_at > now() - interval '1 hour')))
     and not exists (select 1 from public.gym_workouts w where w.id = new.id) then
    return null;
  end if;
  return new;
end;
$$;

revoke execute on function private.gym_workouts_skip_trashed() from public, anon, authenticated, service_role;
