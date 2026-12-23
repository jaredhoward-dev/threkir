-- A connected app lists the runner's shoes and bikes, adds one, retires one
-- and tags one of the runner's own runs with one (issue #1684 P5.4, decisions
-- § 3198).
--
-- The `mcp_connector` role holds no grant on `gear` or `run_gear`, so each
-- direction is one SECURITY DEFINER function that reads `auth.uid()` and
-- touches only that runner's rows:
--
--   * public.mcp_list_gear() returns every item the runner owns with a
--     distance and a run count. The sum is `gear_with_distance`'s, the tagged
--     runs' `distance_m`, less the runs a connected app may not read: an
--     activity from Strava, Garmin or a health platform is never counted
--     (decisions § 3035), and `some_runs_not_included` says, without a count
--     or a distance, that the item carries such runs. With none of those
--     tagged the figure is the app's own. The free-text notes stay out, and a
--     name, brand or model that mentions heart rate is withheld, as plan names
--     are.
--
--   * public.mcp_add_gear(payload) inserts one `gear` row: kind, name, brand,
--     model, purchased_at, target_distance_m. Never the default flag, which
--     tags every later run by trigger, and never notes. A repeated request_id
--     answers the first reply for one day; rows stay in
--     private.mcp_gear_writes until that runner's next add.
--
--   * public.mcp_retire_gear(payload) sets or clears `retired_at`, the one
--     column the app's Retire and Un-retire buttons write. Retiring uses the
--     runner's local day, as the app does. Nothing is deleted: the item keeps
--     its runs and its distance.
--
--   * public.mcp_tag_run_gear(payload) inserts or deletes one `run_gear` row.
--     The run must be the runner's own and one a connected app can read; the
--     item must be the runner's own, and a retired item is not put on a run.
--     Taking a retired item off a run therefore answers no undo, and says how
--     to put it back.
--
-- Two switches, both fail-closed (no migration writes either row: every
-- environment starts closed, seed.sql opens them locally and in CI,
-- prod_config.json keeps them off). `mcp_gear` gates the list and the add.
-- `mcp_gear_edit` gates retire and tag, which change what the runner entered:
-- the published wording allows those only for an app the runner gave the
-- editing level, and the per-app levels (issue #1684 P3.2) are not built, so
-- this switch stays off for everyone until that check is in
-- private.mcp_gear_edit_caller(). Both writes need `mcp_gear` too.
--
-- Every function checks a user and a live grant session, then its switch, then
-- that the consent page the app was approved on listed it (decisions § 3189):
-- page 3 was the first to name shoes and bikes. The three writes also check the
-- fields by name, `runner_agreed` true, and 30 changes a UTC day on the shared
-- rate_limits counter. A refusal raises and rolls its count back. Retire and
-- tag set a state, so a repeat changes nothing, and each reply carries the call
-- that puts the old state back when there is one.
--
-- SQLSTATEs as 20280221110000: MCPV1 invalid, MCPF1 off or the session gone,
-- MCPL1 the daily cap.
--
-- Lock: one new private table (no rows, no other table touched) and function
-- DDL (docs/backend/migration_locks.md).

-- ─────────────────────────── Switch ───────────────────────────

create or replace function private.mcp_gear_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_gear', auth.uid());
$$;

revoke execute on function private.mcp_gear_enabled() from public, anon, authenticated;
grant execute on function private.mcp_gear_enabled() to service_role;

create or replace function private.mcp_gear_edit_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_gear_edit', auth.uid());
$$;

revoke execute on function private.mcp_gear_edit_enabled() from public, anon, authenticated;
grant execute on function private.mcp_gear_edit_enabled() to service_role;

-- From 20280328100000_feature_flag_testers.sql, with `gear` and `gear_edit`.
create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, private.feature_flag_on_for(n.flag, auth.uid()))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('gear', 'mcp_gear'),
      ('gear_edit', 'mcp_gear_edit'),
      ('goal_write', 'mcp_goal_write'),
      ('gym_write', 'mcp_gym_write'),
      ('plan_write', 'mcp_plan_write'),
      ('training_write', 'mcp_training_write')
    ) as n(key, flag);
$$;

-- ─────────────────────────── Consent page ───────────────────────────

-- From 20280410100000_connector_consent_page.sql, with the three gear
-- capabilities, which page 3 was the first to name (decisions § 3189).
-- TOOL_PAGES in functions/mcp/consent_page.ts says the same per tool.
create or replace function private.mcp_first_page_listing(p_capability text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case p_capability
    when 'preferences' then 1
    when 'runs' then 1
    when 'plan' then 1
    when 'records' then 1
    when 'sessions' then 1
    when 'session_plan_write' then 1
    when 'run_detail' then 2
    when 'plan_detail' then 2
    when 'goals' then 2
    when 'gym' then 2
    when 'food' then 2
    when 'training_write' then 2
    when 'goal_write' then 2
    when 'gym_write' then 2
    when 'food_write' then 2
    when 'gear' then 3
    when 'gear_write' then 3
    when 'gear_edit' then 3
  end;
$$;

-- ─────────────────────────── Shared checks ───────────────────────────

-- The caller, once a user, a live session and the switch are there.
create or replace function private.mcp_gear_caller()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_gear_enabled() then
    raise exception 'Shoes and bikes are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.mcp_gear_caller() from public, anon, authenticated;

-- The caller of a retire or a tag. The per-app level check (issue #1684 P3.2)
-- belongs here, before `mcp_gear_edit` is switched on for anyone.
create or replace function private.mcp_gear_edit_caller()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gear_caller();
begin
  if not private.mcp_gear_edit_enabled() then
    raise exception 'Retiring a shoe or a bike, and setting which one a run used, are not switched on for connected apps.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.mcp_gear_edit_caller() from public, anon, authenticated;

-- A write's payload: an object, only the fields named, and the runner's yes.
create or replace function private.mcp_gear_check_payload(payload jsonb, p_fields text[])
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_key text;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'The change must be an object.' using errcode = 'MCPV1';
  end if;
  for v_key in select jsonb_object_keys(payload) loop
    if v_key <> 'runner_agreed' and not (v_key = any (p_fields)) then
      raise exception 'This change has no field "%".', left(v_key, 80) using errcode = 'MCPV1';
    end if;
  end loop;
  if (payload -> 'runner_agreed') is distinct from 'true'::jsonb then
    raise exception 'Show the runner the change and ask first; send runner_agreed: true only after they say yes.'
      using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.mcp_gear_check_payload(jsonb, text[]) from public, anon, authenticated;

create or replace function private.mcp_gear_uuid(payload jsonb, p_field text)
returns uuid
language plpgsql
immutable
set search_path = ''
as $$
begin
  if jsonb_typeof(payload -> p_field) is distinct from 'string'
     or (payload ->> p_field) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception '% is required: the id as list_gear or the run tools returned it.', p_field using errcode = 'MCPV1';
  end if;
  return (payload ->> p_field)::uuid;
end;
$$;

revoke execute on function private.mcp_gear_uuid(jsonb, text) from public, anon, authenticated;

create or replace function private.mcp_gear_spend(p_uid uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_changes_a_day constant integer := 30;
  v_allowed boolean;
  v_retry integer;
begin
  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(p_uid, 'mcp_gear_write_day', c_changes_a_day, 86400) c;
  if not coalesce(v_allowed, false) then
    raise exception 'Shoes and bikes can be changed from a connected app % times a day; try again in % minutes.',
      c_changes_a_day, greatest(1, ceil(coalesce(v_retry, 60) / 60.0))
      using errcode = 'MCPL1';
  end if;
end;
$$;

revoke execute on function private.mcp_gear_spend(uuid) from public, anon, authenticated;

-- One item as every reply shows it. The rollup is the app's, less the runs a
-- connected app may not read, which it never counts and never numbers.
create or replace function private.mcp_gear_item(p_gear_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'gear_id', g.id,
           'kind', g.kind,
           'name', case when not private.mcp_mentions_heart_rate(g.name) then g.name end,
           'brand', case when not private.mcp_mentions_heart_rate(g.brand) then g.brand end,
           'model', case when not private.mcp_mentions_heart_rate(g.model) then g.model end,
           'purchased_at', g.purchased_at,
           'retired', g.retired_at is not null,
           'retired_at', g.retired_at,
           'is_default', g.is_default and g.retired_at is null,
           'target_distance_m', g.target_distance_m,
           'total_distance_m',
             coalesce(sum(r.distance_m) filter (where not private.mcp_source_hidden(r.source)), 0)::bigint,
           'run_count', count(r.id) filter (where not private.mcp_source_hidden(r.source)),
           'some_runs_not_included', coalesce(bool_or(private.mcp_source_hidden(r.source)), false))
    from public.gear g
    left join public.run_gear rg on rg.gear_id = g.id
    left join public.runs r on r.id = rg.run_id
   where g.id = p_gear_id
   group by g.id;
$$;

revoke execute on function private.mcp_gear_item(uuid) from public, anon, authenticated;

-- ─────────────────────────── Read ───────────────────────────

create or replace function public.mcp_list_gear()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gear_caller();
begin
  perform private.mcp_require_page('gear');
  return coalesce((
    select jsonb_agg(private.mcp_gear_item(g.id)
                     order by (g.retired_at is not null), g.kind, g.created_at, g.id)
      from public.gear g
     where g.owner_id = v_uid), '[]'::jsonb);
end;
$$;

revoke execute on function public.mcp_list_gear() from public, anon, authenticated;
grant execute on function public.mcp_list_gear() to mcp_connector, service_role;

-- ─────────────────────────── Add ───────────────────────────

create table private.mcp_gear_writes (
  user_id uuid not null references auth.users (id) on delete cascade,
  request_id text not null,
  payload_md5 text not null,
  reply jsonb not null,
  created_at timestamptz not null default now(),
  primary key (user_id, request_id)
);

revoke all on table private.mcp_gear_writes from public, anon, authenticated;

create or replace function public.mcp_add_gear(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_items_held constant integer := 100;
  c_max_target_m constant bigint := 100000000;
  v_uid uuid := private.mcp_gear_caller();
  v_key text;
  v_request text;
  v_md5 text;
  v_prev_md5 text;
  v_done jsonb;
  v_purchased date;
  v_target bigint;
  v_id uuid;
  v_reply jsonb;
begin
  perform private.mcp_require_page('gear_write');
  perform private.mcp_gear_check_payload(
    payload, array['request_id', 'kind', 'name', 'brand', 'model', 'purchased_at', 'target_distance_m']);

  if jsonb_typeof(payload -> 'request_id') is distinct from 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id is required: 8 to 64 letters, digits, - or _, such as a UUID.' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_md5 := md5((payload - 'request_id')::text);
  perform pg_advisory_xact_lock(hashtextextended('mcp_add_gear:' || v_uid || ':' || v_request, 0));
  select w.payload_md5, w.reply into v_prev_md5, v_done
    from private.mcp_gear_writes w
   where w.user_id = v_uid and w.request_id = v_request;
  if v_done is not null then
    if v_prev_md5 <> v_md5 then
      raise exception 'request_id % was already used for a different item; use a new one.', v_request
        using errcode = 'MCPV1';
    end if;
    return v_done || jsonb_build_object('repeated', true);
  end if;

  if jsonb_typeof(payload -> 'kind') is distinct from 'string' or (payload ->> 'kind') not in ('shoe', 'bike') then
    raise exception 'kind is "shoe" or "bike".' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'name') is distinct from 'string'
     or length(btrim(payload ->> 'name')) = 0 or length(payload ->> 'name') > 80 then
    raise exception 'name is required: 1 to 80 characters.' using errcode = 'MCPV1';
  end if;
  foreach v_key in array array['brand', 'model'] loop
    if payload ? v_key and (jsonb_typeof(payload -> v_key) <> 'string'
                            or length(btrim(payload ->> v_key)) = 0 or length(payload ->> v_key) > 60) then
      raise exception '% is 1 to 60 characters, or left out.', v_key using errcode = 'MCPV1';
    end if;
  end loop;
  if payload ? 'purchased_at' then
    if jsonb_typeof(payload -> 'purchased_at') <> 'string'
       or (payload ->> 'purchased_at') !~ '^\d{4}-\d{2}-\d{2}$' then
      raise exception 'purchased_at is a date, YYYY-MM-DD.' using errcode = 'MCPV1';
    end if;
    begin
      v_purchased := (payload ->> 'purchased_at')::date;
    exception when others then
      raise exception 'purchased_at is not a real date.' using errcode = 'MCPV1';
    end;
    if v_purchased > (now() at time zone 'utc')::date + 1 or v_purchased < date '1970-01-01' then
      raise exception 'purchased_at is a past date.' using errcode = 'MCPV1';
    end if;
  end if;
  if payload ? 'target_distance_m' then
    if jsonb_typeof(payload -> 'target_distance_m') <> 'number'
       or (payload ->> 'target_distance_m')::numeric < 1000
       or (payload ->> 'target_distance_m')::numeric > c_max_target_m then
      raise exception 'target_distance_m is metres, from 1000 to %.', c_max_target_m using errcode = 'MCPV1';
    end if;
    v_target := round((payload ->> 'target_distance_m')::numeric);
  end if;

  perform private.mcp_gear_spend(v_uid);

  perform pg_advisory_xact_lock(hashtextextended('mcp_gear_held:' || v_uid, 0));
  if (select count(*) from public.gear g where g.owner_id = v_uid) >= c_items_held then
    raise exception 'A runner can hold at most % shoes and bikes; they can delete one in Threkir first.', c_items_held
      using errcode = 'MCPV1';
  end if;

  insert into public.gear (owner_id, kind, name, brand, model, purchased_at, target_distance_m)
  values (v_uid, payload ->> 'kind', btrim(payload ->> 'name'), btrim(payload ->> 'brand'), btrim(payload ->> 'model'),
          v_purchased, v_target)
  returning id into v_id;

  v_reply := jsonb_build_object('gear', private.mcp_gear_item(v_id), 'repeated', false);

  delete from private.mcp_gear_writes w where w.user_id = v_uid and w.created_at < now() - interval '1 day';
  insert into private.mcp_gear_writes (user_id, request_id, payload_md5, reply)
  values (v_uid, v_request, v_md5, v_reply);

  return v_reply;
end;
$$;

revoke execute on function public.mcp_add_gear(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_add_gear(jsonb) to mcp_connector, service_role;

-- ─────────────────────────── Retire ───────────────────────────

create or replace function public.mcp_retire_gear(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gear_edit_caller();
  v_gear uuid;
  v_retire boolean := true;
  v_held date;
  v_found boolean;
  v_zone text;
  v_today date;
begin
  perform private.mcp_require_page('gear_edit');
  perform private.mcp_gear_check_payload(payload, array['gear_id', 'retired']);
  v_gear := private.mcp_gear_uuid(payload, 'gear_id');
  if payload ? 'retired' then
    if jsonb_typeof(payload -> 'retired') <> 'boolean' then
      raise exception 'retired is true to retire the item, false to bring it back.' using errcode = 'MCPV1';
    end if;
    v_retire := (payload ->> 'retired')::boolean;
  end if;

  perform private.mcp_gear_spend(v_uid);

  select true, g.retired_at into v_found, v_held
    from public.gear g
   where g.id = v_gear and g.owner_id = v_uid
     for update;
  if v_found is not true then
    raise exception 'No shoe or bike of the runner''s has that id; call list_gear.' using errcode = 'MCPV1';
  end if;

  if v_retire and v_held is null then
    select s.prefs ->> 'time_zone' into v_zone from public.user_settings s where s.user_id = v_uid;
    begin
      v_today := (now() at time zone coalesce(nullif(v_zone, ''), 'UTC'))::date;
    exception when others then
      v_today := (now() at time zone 'UTC')::date;
    end;
    update public.gear g set retired_at = v_today where g.id = v_gear and g.owner_id = v_uid;
  elsif not v_retire and v_held is not null then
    update public.gear g set retired_at = null where g.id = v_gear and g.owner_id = v_uid;
  end if;

  return jsonb_build_object(
    'changed', v_retire is distinct from (v_held is not null),
    'gear', private.mcp_gear_item(v_gear),
    'undo', case when v_retire is distinct from (v_held is not null)
                 then jsonb_build_object('gear_id', v_gear, 'retired', not v_retire) end);
end;
$$;

revoke execute on function public.mcp_retire_gear(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_retire_gear(jsonb) to mcp_connector, service_role;

-- ─────────────────────────── Tag a run ───────────────────────────

create or replace function public.mcp_tag_run_gear(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_items_a_run constant integer := 10;
  v_uid uuid := private.mcp_gear_edit_caller();
  v_run uuid;
  v_gear uuid;
  v_tag boolean := true;
  v_found boolean;
  v_retired date;
  v_had boolean;
begin
  perform private.mcp_require_page('gear_edit');
  perform private.mcp_gear_check_payload(payload, array['run_id', 'gear_id', 'tagged']);
  v_run := private.mcp_gear_uuid(payload, 'run_id');
  v_gear := private.mcp_gear_uuid(payload, 'gear_id');
  if payload ? 'tagged' then
    if jsonb_typeof(payload -> 'tagged') <> 'boolean' then
      raise exception 'tagged is true to put the item on the run, false to take it off.' using errcode = 'MCPV1';
    end if;
    v_tag := (payload ->> 'tagged')::boolean;
  end if;

  perform private.mcp_gear_spend(v_uid);

  perform 1
     from public.runs r
    where r.id = v_run and r.user_id = v_uid and not private.mcp_source_hidden(r.source)
      for key share;
  if not found then
    raise exception 'No run of the runner''s that a connected app can read has that id.' using errcode = 'MCPV1';
  end if;
  select true, g.retired_at into v_found, v_retired
    from public.gear g
   where g.id = v_gear and g.owner_id = v_uid
     for share;
  if v_found is not true then
    raise exception 'No shoe or bike of the runner''s has that id; call list_gear.' using errcode = 'MCPV1';
  end if;

  v_had := exists (select 1 from public.run_gear rg where rg.run_id = v_run and rg.gear_id = v_gear);

  if v_tag and not v_had then
    if v_retired is not null then
      raise exception 'That item is retired; bring it back with retire_gear first if the runner wants it on a run.'
        using errcode = 'MCPV1';
    end if;
    if (select count(*) from public.run_gear rg where rg.run_id = v_run) >= c_items_a_run then
      raise exception 'A run carries at most % shoes and bikes.', c_items_a_run using errcode = 'MCPV1';
    end if;
    insert into public.run_gear (run_id, gear_id) values (v_run, v_gear)
    on conflict (run_id, gear_id) do nothing;
  elsif not v_tag and v_had then
    delete from public.run_gear rg where rg.run_id = v_run and rg.gear_id = v_gear;
  end if;

  return jsonb_build_object(
    'changed', v_tag is distinct from v_had,
    'run_id', v_run,
    'tagged', v_tag,
    'gear', private.mcp_gear_item(v_gear),
    'run_gear_ids', coalesce((select jsonb_agg(rg.gear_id order by rg.created_at, rg.gear_id)
                                from public.run_gear rg where rg.run_id = v_run), '[]'::jsonb),
    'undo', case when v_tag is distinct from v_had and (v_tag or v_retired is null)
                 then jsonb_build_object('run_id', v_run, 'gear_id', v_gear, 'tagged', not v_tag) end,
    'undo_note', case when v_tag is distinct from v_had and not v_tag and v_retired is not null
                      then 'The item is retired, so it cannot go straight back on the run: bring it back with retire_gear (retired false), then tag the run again.' end);
end;
$$;

revoke execute on function public.mcp_tag_run_gear(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_tag_run_gear(jsonb) to mcp_connector, service_role;
