-- A connected app asks to correct or delete a food log entry the runner logged,
-- and the runner's answer in Threkir is what does it (issue #1684 "Safety
-- design" 2, P4.7; decisions § 3284).
--
-- It uses public.change_requests as gym workouts, water, saved meals and runs do
-- (20280430100000, 20280507100000, 20280510100000): its limits, 24 hours,
-- fingerprint, undo and purge. Only the private functions there that know about
-- kinds are replaced, plus the reply to the app and the trigger that drops
-- requests.
--
--   * public.mcp_request_food_entry_edit(payload) and
--     public.mcp_request_food_entry_delete(entry, request_id): behind
--     `mcp_own_data_write`, `mcp_food_write`, `mcp_food_log`, the runner's "edit"
--     level for the app and their health-data consent, each read on every call.
--   * The kind is 'food', the trash's own name for an entry, so an approved
--     delete goes through private.put_in_trash and its undo through
--     public.restore_deleted_item unchanged.
--   * An entry the app logged itself is refused here: update_food_entry and
--     delete_food_entry change that one at once (decisions § 3109).
--   * The fingerprint holds every value the app can read and
--     last_modified_at, so an edit on the phone since the app asked makes the
--     request stale and nothing is overwritten.
--   * Withdrawing consent already deletes food_log, the food in the trash and
--     every change request (private.erase_health_records). The edit is written
--     only while consent holds as well, so an answer racing a withdrawal
--     changes nothing.
--
-- Replaced, each from its latest definition (20280603100000, which carries the
-- setting that 20280527100000 added): private.lock_change_item,
-- private.change_item_fingerprint, private.apply_change_edit,
-- private.undo_change_edit, private.change_request_reply and
-- private.drop_change_requests. The CHECK keeps 'setting' for the same reason.
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPN1 no such item, MCPF1 switched
-- off or not allowed, MCPL1 a limit.
--
-- Lock: a CHECK on a table no switch lets anything into in production yet (its
-- scan is of no rows worth the name), functions, and a trigger on food_log,
-- which waits for writes in flight and is a catalogue-only step
-- (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

alter table public.change_requests
  drop constraint change_requests_item_kind_check,
  add constraint change_requests_item_kind_check
    check (item_kind in ('gym_workout', 'water_day', 'saved_meal', 'recipe', 'run', 'setting', 'gym_routine', 'food'));

-- ─────────────────────────── A food log entry ───────────────────────────

create or replace function private.food_entry_fingerprint(p_user_id uuid, p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(
           (private.mcp_food_row(f) || jsonb_build_object('at', extract(epoch from f.last_modified_at)))::text, 'UTF8')), 'hex')
    from public.food_log f
   where f.id = p_id and f.user_id = p_user_id;
$$;

revoke execute on function private.food_entry_fingerprint(uuid, uuid) from public, anon, authenticated, service_role;

-- Writes the values named, leaves the rest, and answers what those held before;
-- null when the entry is gone or health-data consent is.
create or replace function private.write_food_entry_fields(p_user_id uuid, p_id uuid, p_values jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_old public.food_log;
  v_was jsonb;
  v_row jsonb;
begin
  select f.* into v_old from public.food_log f where f.id = p_id and f.user_id = p_user_id for update;
  if not found or not private.health_data_consented(p_user_id) then
    return null;
  end if;
  v_was := private.mcp_food_row(v_old);
  v_row := v_was || p_values;
  update public.food_log f set
    item_name = v_row ->> 'item_name',
    meal_slot = v_row ->> 'meal_slot',
    started_at = (v_row ->> 'started_at')::timestamptz,
    calories = (v_row ->> 'calories')::numeric,
    protein_g = (v_row ->> 'protein_g')::numeric,
    carbs_g = (v_row ->> 'carbs_g')::numeric,
    fat_g = (v_row ->> 'fat_g')::numeric,
    fiber_g = (v_row ->> 'fiber_g')::numeric,
    sugar_g = (v_row ->> 'sugar_g')::numeric,
    sodium_mg = (v_row ->> 'sodium_mg')::numeric,
    saturated_fat_g = (v_row ->> 'saturated_fat_g')::numeric,
    cholesterol_mg = (v_row ->> 'cholesterol_mg')::numeric,
    is_estimate = (v_row ->> 'is_estimate')::boolean,
    last_modified_at = now()
  where f.id = v_old.id and f.user_id = p_user_id;
  return (select coalesce(jsonb_object_agg(k, v_was -> k), '{}'::jsonb) from jsonb_object_keys(p_values) k);
end;
$$;

create or replace function private.apply_food_entry_edit(p_request public.change_requests)
returns jsonb
language sql
volatile
security definer
set search_path = ''
as $$
  select private.write_food_entry_fields(p_request.user_id, p_request.item_id, p_request.after);
$$;

create or replace function private.undo_food_entry_edit(p_request public.change_requests)
returns boolean
language sql
volatile
security definer
set search_path = ''
as $$
  select private.write_food_entry_fields(p_request.user_id, p_request.item_id, p_request.original) is not null;
$$;

revoke execute on function private.write_food_entry_fields(uuid, uuid, jsonb) from public, anon, authenticated, service_role;
revoke execute on function private.apply_food_entry_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_food_entry_edit(public.change_requests) from public, anon, authenticated, service_role;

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
    when 'food' then
      perform 1 from public.food_log f
        where f.id = p_request.item_id and f.user_id = p_request.user_id for update;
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
    when 'food' then private.food_entry_fingerprint(p_request.user_id, p_request.item_id)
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
    when 'food' then private.apply_food_entry_edit(p_request)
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
    when 'food' then return private.undo_food_entry_edit(p_request);
    -- No else: a kind with no undo here raises, and nothing is recorded as undone.
  end case;
  return true;
end;
$$;

-- From 20280603100000, plus a food log entry.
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
              when 'food' then jsonb_build_object('entry_id', c.item_id, 'started_at', c.item_date)
              else jsonb_build_object('saved_meal_id', c.item_id)
            end
    from public.change_requests c
   where c.id = p_id;
$$;

-- From 20280510100000, plus food_log. An entry in the trash is not in
-- public.food_log, so its requests go when it is deleted.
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
                           when 'food_log' then 'food'
                           else 'saved_meal' end
       and not (c.action = 'delete' and c.status = 'applied');
  end if;
  return null;
end;
$$;

create trigger food_log_drop_change_requests
  after delete on public.food_log
  for each row execute function private.drop_change_requests();

-- ─────────────────────────── Asking ───────────────────────────

-- Everything an ask about food needs but consent, which is read after the
-- runner's lock so that a withdrawal it waits for is seen.
create or replace function private.mcp_food_request_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_food_write_enabled() or not private.mcp_food_log_enabled() then
    raise exception 'Changing food from a connected app is not switched on.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('food_write');
  if not private.mcp_page_lists('food') then
    raise exception 'This app cannot see the food log, so it cannot ask to change it.' using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.mcp_food_request_gate() from public, anon, authenticated;

-- The runner's own entry as a connected app may ask about it, locked.
create or replace function private.food_entry_to_change(p_user_id uuid, p_id uuid)
returns public.food_log
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_entry public.food_log;
begin
  if not private.health_data_consented(p_user_id) then
    raise exception 'Turn on health data consent in Threkir to let a connected app ask to change food.' using errcode = 'MCPF1';
  end if;
  select f.* into v_entry from public.food_log f where f.id = p_id and f.user_id = p_user_id for update;
  if not found then
    raise exception 'There is no food log entry with that id. It may have been deleted already; call list_food_log.' using errcode = 'MCPN1';
  end if;
  if v_entry.logged_by_connector then
    raise exception 'change: a connected app logged that entry, so it needs no question: use update_food_entry or delete_food_entry' using errcode = 'MCPV1';
  end if;
  if v_entry.started_at < now() - interval '30 days' then
    raise exception 'That entry is more than 30 days old; the runner can change it in Threkir.' using errcode = 'MCPN1';
  end if;
  return v_entry;
end;
$$;

revoke execute on function private.food_entry_to_change(uuid, uuid) from public, anon, authenticated;

-- payload: { request_id, entry_id, started_at?, item_name?, meal_slot?, calories?,
--            protein_g?, carbs_g?, fat_g?, fiber_g?, sugar_g?, sodium_mg?,
--            saturated_fat_g?, cholesterol_mg?, is_estimate? }
-- A field left out stays as it is. meal_slot and an amount may be null, which
-- clears it.
create or replace function public.mcp_request_food_entry_edit(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_amounts constant text[] := array['calories', 'protein_g', 'carbs_g', 'fat_g'];
  c_fields constant text[] := c_amounts || array['item_name', 'meal_slot', 'fiber_g', 'sugar_g', 'sodium_mg',
                                                 'saturated_fat_g', 'cholesterol_mg', 'is_estimate'];
  v_uid uuid := private.mcp_food_request_gate();
  v_request public.change_requests;
  v_entry public.food_log;
  v_id uuid;
  v_at timestamptz;
  v_changes jsonb;
  v_old jsonb;
  v_new jsonb;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change', array['request_id', 'entry_id', 'started_at'] || c_fields);
  if jsonb_typeof(payload -> 'entry_id') is distinct from 'string'
     or (payload ->> 'entry_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'change: entry_id is not a food log entry id' using errcode = 'MCPV1';
  end if;
  select coalesce(jsonb_object_agg(c.key, c.value), '{}'::jsonb) into v_changes
    from jsonb_each(payload) c where c.key = any(c_fields);
  if v_changes = '{}'::jsonb and not payload ? 'started_at' then
    raise exception 'change: give at least one field to change' using errcode = 'MCPV1';
  end if;
  if payload ? 'started_at' then
    v_at := private.mcp_food_time(payload -> 'started_at');
    perform private.mcp_food_time_in_window(v_at);
  end if;

  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('food' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  v_entry := private.food_entry_to_change(v_uid, (payload ->> 'entry_id')::uuid);

  v_old := private.mcp_food_row(v_entry);
  v_new := private.mcp_food_entry(v_old || v_changes, 'change', null, v_changes ?| c_amounts);
  select coalesce(jsonb_object_agg(k, v_old -> k), '{}'), coalesce(jsonb_object_agg(k, v_new -> k), '{}')
    into v_request.before, v_request.after
    from jsonb_object_keys(v_changes) k
   where v_new -> k is distinct from v_old -> k;
  if v_at is distinct from v_entry.started_at and v_at is not null then
    v_request.before := v_request.before || jsonb_build_object('started_at', v_entry.started_at);
    v_request.after := v_request.after || jsonb_build_object('started_at', v_at);
  end if;
  if v_request.after = '{}'::jsonb then
    raise exception 'change: nothing would change; the entry already holds that' using errcode = 'MCPV1';
  end if;

  v_request.user_id := v_uid;
  v_request.item_kind := 'food';
  v_request.item_id := v_entry.id;
  v_request.item_name := left(v_entry.item_name, 120);
  v_request.item_date := v_entry.started_at;
  v_request.action := 'edit';
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

create or replace function public.mcp_request_food_entry_delete(p_entry_id uuid, p_request_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_food_request_gate();
  v_request public.change_requests;
  v_entry public.food_log;
  v_id uuid;
begin
  v_request.request_id := p_request_id;
  v_request.payload_hash := encode(sha256(convert_to('food-delete' || coalesce(p_entry_id::text, ''), 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  if not private.recently_deleted_enabled() then
    raise exception 'Recently deleted is not switched on for this runner, so a delete could not be undone and a connected app cannot ask for one. The runner can delete the entry in Threkir.'
      using errcode = 'MCPF1';
  end if;
  v_entry := private.food_entry_to_change(v_uid, p_entry_id);

  v_request.user_id := v_uid;
  v_request.item_kind := 'food';
  v_request.item_id := v_entry.id;
  v_request.item_name := left(v_entry.item_name, 120);
  v_request.item_date := v_entry.started_at;
  v_request.action := 'delete';
  v_request.before := jsonb_build_object(
    'started_at', v_entry.started_at, 'meal_slot', v_entry.meal_slot, 'calories', v_entry.calories);
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_food_entry_edit(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_request_food_entry_delete(uuid, text) from public, anon, authenticated;
grant execute on function public.mcp_request_food_entry_edit(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_request_food_entry_delete(uuid, text) to mcp_connector, service_role;
