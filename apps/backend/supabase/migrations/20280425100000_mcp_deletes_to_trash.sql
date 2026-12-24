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
--     It is kept as `links.app_requests`, where 20280422110000 kept only
--     `links.app_request_ids`. No workout or routine trashed in that older shape
--     exists outside test data: `recently_deleted` has never been on in
--     production, only in the local and CI seed. Session plans still use it.
--   * A deleted food entry comes back once, by a restore or by the undo
--     delete_food_entry returned (mcp_log_food with request_id
--     `undo-<entry id without dashes>`). After the undo, restore_deleted_item
--     answers `conflict`; after the restore, mcp_log_food writes nothing and
--     answers the restored entry as repeated. Both take the profile row's lock
--     and then private.lock_food_undo, so sent together they take turns. A
--     withdrawal takes the profile row and never the second lock, so nobody
--     waits in a circle. An undone copy can itself be deleted and undone, so
--     both look at the whole chain of copies (private.food_undo_chain), not
--     only at the entry named.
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

-- Held to commit by whichever of a runner's food restores and undos comes first.
-- One lock a runner, since a chain of copies has no single id both sides know.
-- Take the caller's user_profiles row first.
create or replace function private.lock_food_undo(p_user_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  select pg_advisory_xact_lock(hashtextextended('food_undo:' || p_user_id, 0));
$$;

revoke execute on function private.lock_food_undo(uuid) from public, anon, authenticated, service_role;

-- Every id that is the same meal as this one: what it was an undo of, back to the
-- first, and every copy an undo made of any of those. `union` ends a circle.
create or replace function private.food_undo_chain(p_user_id uuid, p_id uuid)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  with recursive copies as (
    select e.id, substr(split_part(e.external_id, ':', 2), 6)::uuid as undid
      from (select f.id, f.external_id
              from public.food_log f
             where f.user_id = p_user_id and f.logged_by_connector
            union all
            select d.item_id, d.content #>> '{food_log,0,external_id}'
              from public.deleted_items d
             where d.user_id = p_user_id and d.item_kind = 'food') e
     where e.external_id ~ '^mcp:undo-[0-9a-f]{32}:'
  ), chain(id) as (
    select p_id
    union
    select case when c.id = h.id then c.undid else c.id end
      from chain h
      join copies c on c.id = h.id or c.undid = h.id
  )
  select h.id from chain h;
$$;

revoke execute on function private.food_undo_chain(uuid, uuid) from public, anon, authenticated, service_role;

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
  v_same_meal uuid[];
begin
  perform private.require_recently_deleted();
  if v_tables is null or p_id is null then
    raise exception 'restore_deleted_item: a known kind of item and its id are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  perform 1 from public.user_profiles p where p.id = v_uid for share;
  if p_kind = 'food' then
    perform private.lock_food_undo(v_uid);
    -- Read before the entry leaves the trash, which holds what it was an undo of.
    v_same_meal := array(select private.food_undo_chain(v_uid, p_id));
  end if;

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
       where f.user_id = v_uid and f.id = any(v_same_meal) and f.id <> p_id) then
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

-- From 20280327100000_mcp_refusals_any_connected_app.sql, plus the entry an undo
-- would bring back when the runner has restored it already.
create or replace function public.mcp_log_food(payload jsonb)
returns table (entry jsonb, repeated boolean)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_max_entries constant integer := 20;
  c_entries_a_day constant integer := 100;
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_at timestamptz;
  v_slot text;
  v_entries jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_row jsonb;
  v_i integer;
  v_allowed boolean;
  v_retry integer;
  v_ids uuid[] := '{}';
  v_id uuid;
  v_request text;
  v_prefix text;
  v_fingerprint text;
  v_stored text;
  v_undone uuid;
begin
  perform private.mcp_food_write_gate();

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;

  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID for this meal, and the same one only to retry this call' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';

  if payload ? 'started_at' and jsonb_typeof(payload -> 'started_at') <> 'null' then
    v_at := private.mcp_food_time(payload -> 'started_at');
  end if;

  v_slot := private.mcp_food_slot(payload -> 'meal_slot', 'the meal');

  v_entries := payload -> 'entries';
  if v_entries is null or jsonb_typeof(v_entries) <> 'array' or jsonb_array_length(v_entries) = 0 then
    raise exception 'entries must list at least one food' using errcode = 'MCPV1';
  end if;
  if jsonb_array_length(v_entries) > c_max_entries then
    raise exception 'at most % entries a call; log the rest in another call', c_max_entries using errcode = 'MCPV1';
  end if;

  -- Every entry is checked before any is written, so a bad fifth entry
  -- leaves no partial meal behind for Claude to retry on top of.
  for v_i in 0 .. jsonb_array_length(v_entries) - 1 loop
    v_rows := v_rows || jsonb_build_array(private.mcp_food_entry(v_entries -> v_i, 'entry ' || (v_i + 1), v_slot, true));
  end loop;

  -- The undo of a delete, when that meal is back already, restored or undone:
  -- nothing is written. The profile row's lock comes first, as in
  -- restore_deleted_item, and the gate again after it, for a consent withdrawal
  -- this waited for.
  if v_request ~ '^undo-[0-9a-f]{32}$' then
    v_undone := substr(v_request, 6)::uuid;
    perform 1 from public.user_profiles p where p.id = v_uid for share;
    perform private.mcp_food_write_gate();
    perform private.lock_food_undo(v_uid);
    return query
      select private.mcp_food_row(f), true
        from public.food_log f
       where f.user_id = v_uid and f.id in (select private.food_undo_chain(v_uid, v_undone));
    if found then
      return;
    end if;
  end if;

  v_fingerprint := md5(jsonb_build_object('at', extract(epoch from v_at), 'entries', v_rows)::text);
  v_prefix := 'mcp:' || v_request || ':';
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_food:' || v_uid || ':' || v_request, 0));
  select split_part(f.external_id, ':', 3) into v_stored
    from public.food_log f
   where f.user_id = v_uid and f.logged_by_connector and left(f.external_id, length(v_prefix)) = v_prefix
   limit 1;
  if v_stored is not null and v_stored <> v_fingerprint then
    raise exception 'this request_id already logged a different meal, which is still in the food log. Send a new request_id to log this one as well, or correct that meal with update_food_entry'
      using errcode = 'MCPV1';
  end if;
  if v_stored is null and exists (
    select 1 from public.deleted_items d
     where d.user_id = v_uid and d.item_kind = 'food'
       and left(d.content #>> '{food_log,0,external_id}', length(v_prefix)) = v_prefix) then
    raise exception 'this request_id already logged a meal, which was deleted since. Send a new request_id only if the runner wants it logged again'
      using errcode = 'MCPV1';
  end if;
  v_prefix := v_prefix || v_fingerprint || ':';
  if v_stored is not null then
    return query
      select private.mcp_food_row(f), true
        from public.food_log f
       where f.user_id = v_uid and f.logged_by_connector and left(f.external_id, length(v_prefix)) = v_prefix
       order by length(f.external_id), f.external_id;
    return;
  end if;

  perform private.mcp_food_time_in_window(coalesce(v_at, v_now));

  for v_i in 1 .. jsonb_array_length(v_rows) loop
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(v_uid, 'mcp_food_log_create_day', c_entries_a_day, 86400) c;
    if not v_allowed then
      v_retry := greatest(coalesce(v_retry, 0), 60);
      raise exception 'Connected apps can log at most % food entries a day; nothing was logged. Try again in %, or log it in Threkir.',
        c_entries_a_day,
        case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
             else ceil(v_retry / 60.0)::integer || ' minute(s)' end
        using errcode = 'MCPL1';
    end if;
  end loop;

  for v_i in 0 .. jsonb_array_length(v_rows) - 1 loop
    v_row := v_rows -> v_i;
    insert into public.food_log as f (
      user_id, item_name, meal_slot, started_at,
      calories, protein_g, carbs_g, fat_g,
      fiber_g, sugar_g, sodium_mg, saturated_fat_g, cholesterol_mg,
      is_estimate, logged_by_connector, is_public, external_id, last_modified_at
    ) values (
      v_uid, v_row ->> 'item_name', v_row ->> 'meal_slot', coalesce(v_at, v_now),
      (v_row ->> 'calories')::numeric, (v_row ->> 'protein_g')::numeric,
      (v_row ->> 'carbs_g')::numeric, (v_row ->> 'fat_g')::numeric,
      (v_row ->> 'fiber_g')::numeric, (v_row ->> 'sugar_g')::numeric,
      (v_row ->> 'sodium_mg')::numeric, (v_row ->> 'saturated_fat_g')::numeric,
      (v_row ->> 'cholesterol_mg')::numeric,
      (v_row ->> 'is_estimate')::boolean, true, false,
      v_prefix || (v_i + 1),
      v_now
    )
    returning f.id into v_id;
    v_ids := v_ids || v_id;
  end loop;

  return query
    select private.mcp_food_row(f), false
      from public.food_log f
      join unnest(v_ids) with ordinality as k(id, n) on k.id = f.id
     order by k.n;
end;
$$;
