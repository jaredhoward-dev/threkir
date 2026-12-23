-- What a connected app deletes goes to the runner's trash (issue #1684, "Deletes
-- go to a trash"; decisions § 3215).
--
-- While `recently_deleted` is on for the runner, mcp_undo_gym_workout,
-- mcp_delete_gym_routine, mcp_delete_session_plan and mcp_delete_food_entry put
-- the item in public.deleted_items instead of deleting it, in the same
-- transaction and after the same refusals. Off, they delete as before.
--
--   * private.put_in_trash holds the work move_to_trash did, for a user id its
--     caller has already checked. No role may run it, so the connector role
--     still reaches neither the table nor list, restore or delete for good.
--   * Each of the four also answers `restorable_until`, when the item leaves
--     the trash, or null when it is gone for good. A repeated food delete
--     answers what the first one did, without looking in the trash.
--   * All four take the profile row's lock before the item's, as move_to_trash
--     does, so a consent withdrawal and a delete take turns and cannot
--     deadlock.
--   * The trash keeps the whole record of the request that made a workout or a
--     routine, not only its id: the next log clears such a record 30 days after
--     it was made once its item is gone, and an app could then no longer undo a
--     restored item it had logged.
--   * A food entry logged again with the undo delete_food_entry returned is not
--     restored beside that copy: restore_deleted_item answers `conflict`.
--   * Deleting a food entry for good also removes the day's copy kept for a
--     repeated connector delete.
--
-- Lock: functions only (docs/backend/migration_locks.md).

-- From 20280422110000_deleted_items.sql, where it was public.move_to_trash. The
-- caller has checked the switch and that p_user_id is who is asking. Returns
-- when the item can no longer be restored, or null when that runner has no such
-- item (nothing changed).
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

revoke execute on function private.put_in_trash(uuid, text, uuid) from public, anon, authenticated, service_role;

-- From 20280422110000_deleted_items.sql; the answers are as they were.
create or replace function public.move_to_trash(p_kind text, p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.require_recently_deleted();
  if private.deleted_item_tables(p_kind) is null or p_id is null then
    raise exception 'move_to_trash: a known kind of item and its id are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  return case when private.put_in_trash(auth.uid(), p_kind, p_id) is null then 'not_found' else 'moved' end;
end;
$$;

-- From 20280422110000_deleted_items.sql, plus the undone food entry and the
-- whole request records.
create or replace function public.restore_deleted_item(p_kind text, p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_tables text[] := private.deleted_item_tables(p_kind);
  v_item public.deleted_items;
  v_table text;
  v_club uuid;
  v_events uuid[];
begin
  perform private.require_recently_deleted();
  if v_tables is null or p_id is null then
    raise exception 'restore_deleted_item: a known kind of item and its id are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  perform 1 from public.user_profiles p where p.id = v_uid for share;

  begin
    delete from public.deleted_items d
     where d.user_id = v_uid and d.item_kind = p_kind and d.item_id = p_id
       and d.deleted_at > now() - private.deleted_item_lifetime()
    returning d.* into v_item;
    if not found then
      return case when private.owns_live_item(v_uid, p_kind, p_id) then 'already_restored' else 'not_found' end;
    end if;

    -- The undo delete_food_entry returns logs the entry again under this
    -- request_id; a restore on top would count the meal twice.
    if p_kind = 'food' and exists (
      select 1 from public.food_log f
       where f.user_id = v_uid and f.logged_by_connector
         and starts_with(f.external_id, 'mcp:undo-' || replace(p_id::text, '-', '') || ':')) then
      raise unique_violation;
    end if;

    v_club := (v_item.content #>> array[v_tables[1], '0', 'club_id'])::uuid;
    if v_club is not null and not private.is_club_admin(v_club) then
      v_item.content := jsonb_set(v_item.content, array[v_tables[1], '0', 'club_id'], 'null'::jsonb);
    end if;
    if p_kind = 'gym_routine' and private.organiser_dispute_hidden('gym_routine', p_id) then
      v_item.content := jsonb_set(v_item.content, '{gym_routines,0,is_public_template}', 'false'::jsonb);
    end if;

    -- An exercise the runner has deleted since leaves the sets their name, as
    -- its `on delete set null` does for a live set.
    if p_kind = 'gym_workout' then
      v_item.content := jsonb_set(v_item.content, '{gym_sets}', coalesce((
        select jsonb_agg(case
                 when exists (select 1 from public.exercises e where e.id = (s.value ->> 'exercise_id')::uuid) then s.value
                 else s.value || '{"exercise_id":null}'
               end order by s.ordinality)
          from jsonb_array_elements(v_item.content -> 'gym_sets') with ordinality s), '[]'::jsonb));
    end if;

    foreach v_table in array v_tables loop
      perform private.insert_saved_rows(v_table, v_item.content -> v_table);
    end loop;
  exception when unique_violation then
    return 'conflict';
  end;

  if p_kind in ('gym_routine', 'session_plan') then
    select array_agg(l.id::uuid) into v_events
      from jsonb_array_elements_text(v_item.links -> 'event_ids') l(id);
  end if;
  if p_kind = 'gym_workout' then
    insert into private.mcp_gym_workout_requests as q (user_id, request_id, payload_hash, workout_id, content_hash, created_at)
    select v_uid, a.request_id, a.payload_hash, p_id, a.content_hash, a.created_at
      from jsonb_to_recordset(v_item.links -> 'app_requests')
        as a(request_id text, payload_hash text, content_hash text, created_at timestamptz)
    on conflict (user_id, request_id) do update
      set workout_id = excluded.workout_id
      where q.workout_id is null and q.payload_hash = excluded.payload_hash;
  elsif p_kind = 'gym_routine' then
    update public.events e
       set gym_routine_id = p_id
      from public.gym_routines r
     where e.id = any(v_events)
       and r.id = p_id
       and (r.is_public_template or r.club_id = e.club_id)
       and e.gym_routine_id is null and e.session_plan_id is null
       and private.is_event_organiser(e.club_id);
    insert into private.mcp_gym_routine_requests as q (user_id, request_id, payload_hash, routine_id, content_hash, created_at)
    select v_uid, a.request_id, a.payload_hash, p_id, a.content_hash, a.created_at
      from jsonb_to_recordset(v_item.links -> 'app_requests')
        as a(request_id text, payload_hash text, content_hash text, created_at timestamptz)
    on conflict (user_id, request_id) do update
      set routine_id = excluded.routine_id
      where q.routine_id is null and q.payload_hash = excluded.payload_hash;
  elsif p_kind = 'session_plan' then
    update public.events e
       set session_plan_id = p_id
     where e.id = any(v_events)
       and e.gym_routine_id is null and e.session_plan_id is null
       and private.is_event_organiser(e.club_id);
    update private.mcp_session_plan_requests q
       set plan_id = p_id
     where q.user_id = v_uid and q.plan_id is null
       and v_item.links -> 'app_request_ids' ? q.request_id;
  end if;
  return 'restored';
end;
$$;

-- From 20280422110000_deleted_items.sql, plus the copy a connected app's delete
-- keeps for a day.
create or replace function public.delete_for_good(p_kind text, p_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  perform private.require_recently_deleted();
  delete from public.deleted_items d
   where d.user_id = v_uid and d.item_kind = p_kind and d.item_id = p_id;
  if not found then
    return false;
  end if;
  if p_kind = 'food' then
    delete from private.mcp_food_deletions d where d.entry_id = p_id and d.user_id = v_uid;
  end if;
  return true;
end;
$$;

-- ─────────────────────────── The four deletes ───────────────────────────

-- Dropped first: a new return column cannot be added in place.
drop function public.mcp_undo_gym_workout(uuid);

-- From 20280422105000_mcp_gym_log.sql, plus the trash.
create or replace function public.mcp_undo_gym_workout(p_id uuid)
returns table (id uuid, started_at timestamptz, restorable_until timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gym_log_write_gate();
  v_trash boolean := private.recently_deleted_enabled();
  v_until timestamptz;
  v_started timestamptz;
  v_public boolean;
  v_logged_hash text;
begin
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  select g.started_at, g.is_public, q.content_hash
    into v_started, v_public, v_logged_hash
    from public.gym_workouts g
    join private.mcp_gym_workout_requests q on q.workout_id = g.id and q.user_id = v_uid
   where g.id = p_id and g.user_id = v_uid
     for update of g;
  if not found then
    raise exception 'No gym workout a connected app logged for you has that id; it may be removed already. Connected apps can remove only workouts they logged; the runner deletes others in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_public then
    raise exception 'The runner has shared this workout, so a connected app cannot remove it; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if v_logged_hash is distinct from private.gym_workout_content_hash(p_id) then
    raise exception 'This workout was edited since a connected app logged it, so removing it would lose the runner''s changes; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;

  if v_trash then
    v_until := private.put_in_trash(v_uid, 'gym_workout', p_id);
    if v_until is null then
      raise exception 'gym_workout % was not put in the trash', p_id;
    end if;
  else
    delete from public.gym_workouts g where g.id = p_id;
  end if;

  return query select p_id, v_started, v_until;
end;
$$;

revoke execute on function public.mcp_undo_gym_workout(uuid) from public, anon, authenticated;
grant execute on function public.mcp_undo_gym_workout(uuid) to mcp_connector, service_role;

drop function public.mcp_delete_gym_routine(uuid);

-- From 20280327100000_mcp_refusals_any_connected_app.sql, plus the trash.
create or replace function public.mcp_delete_gym_routine(p_id uuid)
returns table (id uuid, title text, workouts_kept integer, restorable_until timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gym_write_gate();
  v_trash boolean := private.recently_deleted_enabled();
  v_until timestamptz;
  v_title text;
  v_public boolean;
  v_kept integer;
  v_made_hash text;
begin
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  select r.title, r.is_public_template into v_title, v_public
    from public.gym_routines r
   where r.id = p_id and r.author_id = v_uid and r.club_id is null
     and exists (select 1 from private.mcp_gym_routine_requests q
                  where q.user_id = v_uid and q.routine_id = r.id)
     for update;
  if not found then
    raise exception 'No gym routine a connected app made for you has that id. A connected app can delete only routines it created; the runner deletes others in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_public then
    raise exception 'This routine is shared in the public library now; the runner can unshare or delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.events e where e.gym_routine_id = p_id) then
    raise exception 'A club class follows this routine, so deleting it would take it from the class; the runner can change that in Threkir.'
      using errcode = 'MCPP1';
  end if;

  select q.content_hash into v_made_hash
    from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.routine_id = p_id;
  if v_made_hash is distinct from private.gym_routine_content_hash(p_id) then
    raise exception 'This routine was edited since a connected app made it, so deleting it would lose the runner''s changes; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;

  select count(*)::integer into v_kept
    from public.gym_workouts g
   where g.user_id = v_uid and g.metadata ->> 'routine_id' = p_id::text;

  if v_trash then
    v_until := private.put_in_trash(v_uid, 'gym_routine', p_id);
    if v_until is null then
      raise exception 'gym_routine % was not put in the trash', p_id;
    end if;
  else
    delete from public.gym_routines r where r.id = p_id;
  end if;

  return query select p_id, v_title, v_kept, v_until;
end;
$$;

revoke execute on function public.mcp_delete_gym_routine(uuid) from public, anon, authenticated;
grant execute on function public.mcp_delete_gym_routine(uuid) to mcp_connector, service_role;

drop function public.mcp_delete_session_plan(uuid);

-- From 20280220110000_mcp_session_plan_writes.sql, plus the trash.
create or replace function public.mcp_delete_session_plan(p_id uuid)
returns table (id uuid, title text, sessions_kept integer, restorable_until timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_plan_write_gate();
  v_trash boolean := private.recently_deleted_enabled();
  v_until timestamptz;
  v_title text;
  v_is_public boolean;
  v_kept integer;
begin
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  select p.title, p.is_public into v_title, v_is_public
    from public.session_plans p
   where p.id = p_id and p.author_id = v_uid and p.club_id is null
     for update;
  if not found then
    raise exception 'No session plan of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform private.mcp_plan_write_protected(p_id, v_is_public);

  select count(*)::integer into v_kept
    from public.gym_workouts g
   where g.user_id = v_uid and g.metadata ->> 'session_plan_id' = p_id::text;

  if v_trash then
    v_until := private.put_in_trash(v_uid, 'session_plan', p_id);
    if v_until is null then
      raise exception 'session_plan % was not put in the trash', p_id;
    end if;
  else
    delete from public.session_plans p where p.id = p_id;
  end if;

  return query select p_id, v_title, v_kept, v_until;
end;
$$;

revoke execute on function public.mcp_delete_session_plan(uuid) from public, anon, authenticated;
grant execute on function public.mcp_delete_session_plan(uuid) to mcp_connector, service_role;

-- From 20280305100000_mcp_food_corrections.sql, plus the trash.
create or replace function public.mcp_delete_food_entry(p_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_trash boolean := private.recently_deleted_enabled();
  v_until timestamptz;
  v_old public.food_log;
  v_gone jsonb;
begin
  -- Before the gate, so that a consent withdrawal this waits for is seen there.
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  perform private.mcp_food_write_gate();
  if not exists (select 1 from public.food_log f where f.id = p_id and f.user_id = auth.uid()) then
    select d.entry into v_gone from private.mcp_food_deletions d
     where d.entry_id = p_id and d.user_id = auth.uid()
       and d.deleted_at >= now() - interval '1 day';
    if found then
      return v_gone || '{"repeated": true}'::jsonb;
    end if;
  end if;
  v_old := private.mcp_food_own_entry(p_id);
  if v_trash then
    v_until := private.put_in_trash(v_uid, 'food', p_id);
    if v_until is null then
      raise exception 'food % was not put in the trash', p_id;
    end if;
  else
    delete from public.food_log f where f.id = v_old.id and f.user_id = auth.uid();
  end if;
  v_gone := private.mcp_food_row(v_old) || jsonb_build_object('restorable_until', v_until);
  insert into private.mcp_food_deletions (entry_id, user_id, entry)
  values (v_old.id, v_old.user_id, v_gone)
  on conflict (entry_id) do update set entry = excluded.entry, deleted_at = now();
  return v_gone || '{"repeated": false}'::jsonb;
end;
$$;
