-- A connected app asks to change a run's title, notes, activity type or
-- did-not-finish, and the runner's answer in Threkir is what changes it
-- (issue #1684 "Safety design" 2, P4.1; decisions § 3248).
--
-- It uses public.change_requests as gym workouts, water and saved meals do
-- (20280430100000, 20280507100000): its limits, 24 hours, fingerprint, undo and
-- purge. Only the private functions there that know about kinds are replaced,
-- plus the reply to the app and the trigger that drops requests.
--
--   * public.mcp_request_run_edit(payload): behind `mcp_own_data_write` and the
--     runner's "edit" level for the app. Nothing else of a run can be asked for,
--     and only of a run the app's reads give it (private.mcp_source_hidden).
--   * The app's own rule for a run changed in two places is a compare-and-swap
--     on runs.updated_at (decisions § 2147), which the server stamps on every
--     write. The fingerprint holds it, with the four fields, so any change to
--     the run since the app asked (an edit on the phone, most of all) makes the
--     request stale and nothing is overwritten.
--   * The app may not read titles or notes (P4.1b is not built). So a title or
--     note it sends is always part of the request, changed or not: refusing
--     "nothing would change" would tell it what the run holds. The reply names
--     the fields and never what they hold.
--   * An undo puts the four fields back, a key the run did not have included.
--
-- Replaced, each from its latest definition (20280507100000):
-- private.lock_change_item, private.change_item_fingerprint,
-- private.apply_change_edit, private.undo_change_edit,
-- private.change_request_reply and private.drop_change_requests.
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPN1 no such item, MCPF1 switched
-- off or not allowed, MCPL1 a limit.
--
-- Lock: a CHECK on a table no switch lets anything into in production yet (its
-- scan is of no rows worth the name), functions, and a trigger on runs, which
-- waits for writes in flight and is a catalogue-only step
-- (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

alter table public.change_requests
  drop constraint change_requests_item_kind_check,
  add constraint change_requests_item_kind_check
    check (item_kind in ('gym_workout', 'water_day', 'saved_meal', 'recipe', 'run'));

-- ─────────────────────────── A run ───────────────────────────

-- updated_at is the clock the app's own edit compares; the fields are there as
-- well so that two writes in one transaction still read as a change.
create or replace function private.run_edit_fingerprint(p_user_id uuid, p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(jsonb_build_array(
           extract(epoch from r.updated_at), r.activity_type, r.is_dnf, r.metadata -> 'title', r.metadata -> 'notes')::text, 'UTF8')), 'hex')
    from public.runs r
   where r.id = p_id and r.user_id = p_user_id;
$$;

revoke execute on function private.run_edit_fingerprint(uuid, uuid) from public, anon, authenticated, service_role;

create or replace function private.apply_run_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_after constant jsonb := p_request.after;
  v_original jsonb;
begin
  select jsonb_build_object(
           'activity_type', r.activity_type, 'is_dnf', r.is_dnf, 'no_metadata', r.metadata is null,
           'text', (select coalesce(jsonb_object_agg(k, r.metadata -> k), '{}'::jsonb)
                      from unnest(array['title', 'notes']) k where r.metadata ? k))
    into v_original
    from public.runs r where r.id = p_request.item_id and r.user_id = p_request.user_id;
  if not found then
    return null;
  end if;
  -- A title or note of null is cleared, which in a run is the key left out.
  update public.runs r
     set metadata = (coalesce(r.metadata, '{}'::jsonb)
                      - array(select k from jsonb_object_keys(v_after) k where k in ('title', 'notes')))
                    || (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(v_after) e
                         where e.key in ('title', 'notes') and jsonb_typeof(e.value) = 'string'),
         activity_type = coalesce(v_after ->> 'activity_type', r.activity_type),
         is_dnf = coalesce((v_after ->> 'is_dnf')::boolean, r.is_dnf)
   where r.id = p_request.item_id and r.user_id = p_request.user_id;
  return v_original;
end;
$$;

create or replace function private.undo_run_edit(p_request public.change_requests)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.runs r
     set metadata = case when (p_request.original ->> 'no_metadata')::boolean then null
                         else (coalesce(r.metadata, '{}'::jsonb) - array['title', 'notes']) || (p_request.original -> 'text') end,
         activity_type = p_request.original ->> 'activity_type',
         is_dnf = (p_request.original ->> 'is_dnf')::boolean
   where r.id = p_request.item_id and r.user_id = p_request.user_id;
$$;

revoke execute on function private.apply_run_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_run_edit(public.change_requests) from public, anon, authenticated, service_role;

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
    -- No else: a kind with no undo here raises, and nothing is recorded as undone.
  end case;
  return true;
end;
$$;

-- From 20280507100000, plus a run.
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
             select coalesce(jsonb_agg(k order by k), '[]') from jsonb_object_keys(c.before) k where k not in ('per_serving', 'day')) end,
           'status', case when c.status = 'waiting' and private.change_request_expires_at(c) <= now() then 'expired' else c.status end,
           'expires_at', private.change_request_expires_at(c),
           'repeated', p_repeated)
         || case c.item_kind
              when 'gym_workout' then jsonb_build_object('workout_id', c.item_id, 'started_at', c.item_date)
              when 'water_day' then jsonb_build_object('date', c.before -> 'day')
              when 'run' then jsonb_build_object('run_id', c.item_id, 'started_at', c.item_date)
              else jsonb_build_object('saved_meal_id', c.item_id)
            end
    from public.change_requests c
   where c.id = p_id;
$$;

-- From 20280507100000, plus runs. A run in the trash is not in public.runs, so
-- its requests go when it is deleted.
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
                           else 'saved_meal' end
       and not (c.action = 'delete' and c.status = 'applied');
  end if;
  return null;
end;
$$;

create trigger runs_drop_change_requests
  after delete on public.runs
  for each row execute function private.drop_change_requests();

-- ─────────────────────────── Asking ───────────────────────────

-- payload: { request_id, run_id, title?, notes?, activity_type?, is_dnf? }
-- A field left out stays as it is. title and notes may be null, which clears them.
create or replace function public.mcp_request_run_edit(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_activity_types constant text[] := array['run', 'walk', 'hike', 'cycle', 'stroller'];
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_run public.runs;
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
  perform private.mcp_gym_known_fields(payload, 'change', array['request_id', 'run_id', 'title', 'notes', 'activity_type', 'is_dnf']);
  if jsonb_typeof(payload -> 'run_id') is distinct from 'string'
     or (payload ->> 'run_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'change: run_id is not a run id' using errcode = 'MCPV1';
  end if;

  foreach v_field in array array['title', 'notes'] loop
    if payload ? v_field then
      v_text := private.mcp_plan_text(payload -> v_field, 'change', v_field, case v_field when 'title' then 120 else 2000 end);
      if private.mcp_mentions_heart_rate(v_text) then
        raise exception 'change: a connected app cannot write heart rate into the %; leave it out', v_field using errcode = 'MCPV1';
      end if;
      v_new := v_new || jsonb_build_object(v_field, v_text);
    end if;
  end loop;
  if payload ? 'activity_type' then
    if jsonb_typeof(payload -> 'activity_type') is distinct from 'string'
       or not (payload ->> 'activity_type') = any (c_activity_types) then
      raise exception 'change: activity_type must be one of %', array_to_string(c_activity_types, ', ') using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('activity_type', payload -> 'activity_type');
  end if;
  if payload ? 'is_dnf' then
    if jsonb_typeof(payload -> 'is_dnf') is distinct from 'boolean' then
      raise exception 'change: is_dnf must be true or false' using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('is_dnf', payload -> 'is_dnf');
  end if;
  if v_new = '{}'::jsonb then
    raise exception 'change: give at least one of title, notes, activity_type and is_dnf' using errcode = 'MCPV1';
  end if;

  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('run' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;

  perform pg_advisory_xact_lock(hashtext('achievements:' || v_uid::text));
  -- The runs the app's reads give it: not an activity from Apple Health, Health
  -- Connect, Strava or Garmin, and not one still being recorded.
  select r.* into v_run
    from public.runs r
   where r.id = (payload ->> 'run_id')::uuid and r.user_id = v_uid
     and not private.mcp_source_hidden(r.source)
     and (r.metadata -> 'in_progress') is distinct from 'true'::jsonb
     for update;
  if not found then
    raise exception 'The runner has no finished run of their own that a connected app can read with that id; a deleted run cannot be changed.' using errcode = 'MCPN1';
  end if;

  -- A title or note the app sent stays in the request whether or not it
  -- differs: the app may not learn what the run holds from a refusal.
  v_old := jsonb_build_object(
    'title', v_run.metadata -> 'title', 'notes', v_run.metadata -> 'notes',
    'activity_type', v_run.activity_type, 'is_dnf', v_run.is_dnf);
  select coalesce(jsonb_object_agg(n.key, v_old -> n.key), '{}'), coalesce(jsonb_object_agg(n.key, n.value), '{}')
    into v_request.before, v_request.after
    from jsonb_each(v_new) n
   where n.key in ('title', 'notes') or n.value is distinct from v_old -> n.key;
  if v_request.after = '{}'::jsonb then
    raise exception 'change: nothing would change; the run already has that activity type and did-not-finish' using errcode = 'MCPV1';
  end if;

  v_request.user_id := v_uid;
  v_request.item_kind := 'run';
  v_request.item_id := v_run.id;
  v_request.item_name := left(nullif(btrim(v_run.metadata ->> 'title'), ''), 120);
  v_request.item_date := v_run.started_at;
  v_request.action := 'edit';
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_run_edit(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_request_run_edit(jsonb) to mcp_connector, service_role;
