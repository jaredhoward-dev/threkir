-- Which saves of a gym workout are stored (decisions § 3533).
--
-- A save whose answer was lost may be stored, and another device may have
-- written on top of it. The client then worked out from the sets whether it was
-- (§ 3420), which kept a set twice or let a deleted one stay when another device
-- had changed or logged one like it. Now each save carries a random id, noted in
-- the transaction that stores it, and the client asks for the ids it had no
-- answer to. One that is not in the answer's `landed` was not stored: by the
-- time it is asked for, the workout is either still at the version that save
-- names, so it may yet arrive, or past it, so it will be refused.
--
-- save_gym_workout_edit gains two arguments, both optional, so an app that sends
-- neither saves as before. It is dropped and made again rather than overloaded:
-- a call with five arguments would match both.
--   p_save_id  this save's id
--   p_sent     ids of earlier saves of the same edit with no answer
-- `landed` in a `saved` or `changed` answer lists those of them that are stored.
-- A client reads its absence as a database older than this.
--
-- The ids last as long as the workout, in Recently deleted included, since a
-- phone can stay offline for months and asks after a restore too. A plain
-- foreign key would drop them on the way into Recently deleted. So they go at
-- the end of the transaction that leaves the workout in neither place, and with
-- the account.
--
-- Lock (docs/backend/migration_locks.md): a new empty table, functions, and two
-- triggers, whose brief SHARE ROW EXCLUSIVE locks scan nothing.

create table private.gym_workout_saves (
  user_id uuid not null references auth.users (id) on delete cascade,
  workout_id uuid not null,
  save_id uuid not null,
  primary key (user_id, workout_id, save_id)
);
alter table private.gym_workout_saves enable row level security;
revoke all on private.gym_workout_saves from public, anon, authenticated, service_role;

comment on table private.gym_workout_saves is
  'Ids of the saves stored for a gym workout, so a client whose answer was lost can ask. No grants; erased with the workout or the account (decisions § 3533).';

create function private.note_gym_workout_save(p_workout_id uuid, p_save_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into private.gym_workout_saves (user_id, workout_id, save_id)
  select w.user_id, w.id, p_save_id
    from public.gym_workouts w
   where w.id = p_workout_id and w.user_id = (select auth.uid())
  on conflict do nothing;
$$;

revoke execute on function private.note_gym_workout_save(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function private.note_gym_workout_save(uuid, uuid) to authenticated;

create function private.landed_gym_workout_saves(p_workout_id uuid, p_save_ids uuid[])
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(s.save_id), '[]'::jsonb)
    from private.gym_workout_saves s
   where s.user_id = (select auth.uid()) and s.workout_id = p_workout_id
     and s.save_id = any (p_save_ids);
$$;

revoke execute on function private.landed_gym_workout_saves(uuid, uuid[]) from public, anon, authenticated, service_role;
grant execute on function private.landed_gym_workout_saves(uuid, uuid[]) to authenticated;

create function private.forget_gym_workout_saves()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if tg_table_name = 'gym_workouts' then
    v_id := old.id;
  else
    v_id := old.item_id;
  end if;
  if not exists (select 1 from public.gym_workouts w where w.id = v_id and w.user_id = old.user_id)
     and not exists (
       select 1 from public.deleted_items d
        where d.user_id = old.user_id and d.item_kind = 'gym_workout' and d.item_id = v_id) then
    delete from private.gym_workout_saves s where s.user_id = old.user_id and s.workout_id = v_id;
  end if;
  return null;
end;
$$;

revoke execute on function private.forget_gym_workout_saves() from public, anon, authenticated, service_role;

create constraint trigger gym_workouts_forget_saves
  after delete on public.gym_workouts
  deferrable initially deferred
  for each row execute function private.forget_gym_workout_saves();

create constraint trigger deleted_items_forget_gym_saves
  after delete on public.deleted_items
  deferrable initially deferred
  for each row when (old.item_kind = 'gym_workout')
  execute function private.forget_gym_workout_saves();

drop function public.save_gym_workout_edit(uuid, timestamptz, jsonb, jsonb, jsonb);

create function public.save_gym_workout_edit(
  p_id uuid,
  p_expected_last_modified_at timestamptz,
  p_expected_sets jsonb,
  p_patch jsonb,
  p_sets jsonb,
  p_save_id uuid default null,
  p_sent uuid[] default null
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
    if p_save_id is not null then
      perform private.note_gym_workout_save(p_id, p_save_id);
    end if;
    v_status := 'saved';
  end if;

  select jsonb_build_object(
           'status', v_status,
           'workout', to_jsonb(g),
           'sets', coalesce((
             select jsonb_agg(to_jsonb(s) order by s.set_index, s.id)
               from public.gym_sets s where s.workout_id = g.id), '[]'::jsonb),
           'landed', private.landed_gym_workout_saves(p_id, array_append(p_sent, p_save_id)))
    into v_answer
    from public.gym_workouts g
   where g.id = p_id;
  return v_answer;
end;
$$;

revoke execute on function public.save_gym_workout_edit(uuid, timestamptz, jsonb, jsonb, jsonb, uuid, uuid[]) from public, anon;
grant execute on function public.save_gym_workout_edit(uuid, timestamptz, jsonb, jsonb, jsonb, uuid, uuid[]) to authenticated;

comment on function public.save_gym_workout_edit(uuid, timestamptz, jsonb, jsonb, jsonb, uuid, uuid[]) is
  'Edits one of the caller''s gym workouts, columns and sets together, only over the version named: saved, changed (nothing written) or gone, the first two with the workout and sets as they stand and which of the saves asked about are stored (decisions § 3420, § 3533).';
