-- A connected app reads and sets the nutrition plan the runner follows, and
-- saves a body-weight entry it can never read back (issue #1684 P5.8,
-- decisions § 3275). Behind the food switches already there: the read needs
-- `mcp_food_log`, the two writes `mcp_food_write` as well, and all three an
-- app approved on consent page 3, the first to list them (asked through the
-- page's `saved_meals` and `water_write` capabilities). Off in production.
--
--   * mcp_nutrition_plan() answers the plan governing the runner's day, by
--     the rule the app's nutrition page uses (the active assignment with the
--     latest start), or that there is none.
--   * mcp_set_nutrition_plan(payload) takes the nine fields of the app's plan
--     form, within the form's bounds (calories from 1200, where the column
--     allows 1000). With no plan governing today it makes one and follows it
--     from today, ending the others as the app's Follow does. With one the
--     runner wrote, it replaces that plan's fields, which needs the "add,
--     edit and delete" level. A plan someone else wrote is refused.
--   * mcp_log_body_weight(payload) appends one body_metrics row and sets the
--     settings mirror, as Settings, Body metrics does, so every target and
--     calorie estimate follows it. No reply, error or stored request holds
--     the value: private.mcp_body_weight_requests keeps only which row a
--     request id made, so a retry saves nothing twice.
--
-- Health-data consent is read on every call with the profile row share-locked,
-- so a withdrawal cannot be overtaken; the body_metrics and user_settings
-- consent triggers hold as well.
--
-- Errors carry the other connector writes' SQLSTATEs: MCPV1 refused as asked,
-- MCPN1 not this runner's to change here, MCPL1 a daily limit, MCPF1 not
-- allowed.
--
-- Lock: one new table, empty, whose foreign key takes a brief SHARE ROW
-- EXCLUSIVE lock on body_metrics (one small row per weigh-in), and functions
-- (docs/backend/migration_locks.md).

create table private.mcp_body_weight_requests (
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id text not null,
  request_id text not null check (request_id ~ '^[A-Za-z0-9_-]{8,64}$'),
  -- Null once the entry is gone (the runner deleted it or withdrew consent).
  body_metric_id uuid references public.body_metrics (id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (user_id, client_id, request_id)
);

create index mcp_body_weight_requests_created_at on private.mcp_body_weight_requests (created_at);
create index mcp_body_weight_requests_body_metric on private.mcp_body_weight_requests (body_metric_id);

comment on table private.mcp_body_weight_requests is
  'Which body_metrics row a connected app''s request id made, never the weight, so a retry saves nothing twice. Purged 30 days after created_at (decisions § 3275).';

create or replace function private.purge_stale_mcp_body_weight_requests()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from private.mcp_body_weight_requests q where q.created_at < now() - interval '30 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_stale_mcp_body_weight_requests() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-stale-mcp-body-weight-requests',
  '43 4 * * *',
  $$select private.purge_stale_mcp_body_weight_requests()$$
);

-- The runner's calendar day, UTC when no usable time zone is set, as
-- mcp_nutrition_targets reads it.
create or replace function private.mcp_nutrition_today(p_user_id uuid)
returns date
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_zone text;
begin
  select s.prefs ->> 'time_zone' into v_zone from public.user_settings s where s.user_id = p_user_id;
  begin
    return (now() at time zone coalesce(v_zone, 'UTC'))::date;
  exception when invalid_parameter_value then
    return (now() at time zone 'UTC')::date;
  end;
end;
$$;

revoke execute on function private.mcp_nutrition_today(uuid) from public, anon, authenticated;

-- The assignment governing a day: the active one with the latest start.
create or replace function private.mcp_governing_nutrition_assignment(p_user_id uuid, p_day date)
returns public.nutrition_plan_assignments
language sql
stable
security definer
set search_path = ''
as $$
  select a.*
    from public.nutrition_plan_assignments a
   where a.client_id = p_user_id
     and a.status = 'active'
     and a.start_date <= p_day
     and (a.end_date is null or a.end_date >= p_day)
   order by a.start_date desc, a.created_at desc
   limit 1;
$$;

revoke execute on function private.mcp_governing_nutrition_assignment(uuid, date) from public, anon, authenticated;

create or replace function private.mcp_nutrition_plan_json(p_plan public.nutrition_plans)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'title', p_plan.title,
    'notes', p_plan.notes,
    'goal_phase', p_plan.goal_phase,
    'target_calories', p_plan.target_calories,
    'target_protein_g', p_plan.target_protein_g,
    'target_carbs_g', p_plan.target_carbs_g,
    'target_fat_g', p_plan.target_fat_g,
    'training_calories', p_plan.training_calories,
    'training_carbs_g', p_plan.training_carbs_g);
$$;

revoke execute on function private.mcp_nutrition_plan_json(public.nutrition_plans) from public, anon, authenticated;

create or replace function public.mcp_nutrition_plan()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date;
  v_assignment public.nutrition_plan_assignments;
  v_plan public.nutrition_plans;
begin
  if v_uid is null or not private.mcp_session_live() or not private.mcp_food_log_enabled()
     or not private.mcp_page_lists('saved_meals')
     or not private.health_data_consented(v_uid) then
    return null;
  end if;
  v_today := private.mcp_nutrition_today(v_uid);
  v_assignment := private.mcp_governing_nutrition_assignment(v_uid, v_today);
  if v_assignment.id is not null then
    select n.* into v_plan from public.nutrition_plans n where n.id = v_assignment.plan_id;
  end if;
  if v_plan.id is null then
    return jsonb_build_object('date', v_today, 'following', false, 'plan', null, 'following_since', null, 'written_by_runner', null);
  end if;
  return jsonb_build_object(
    'date', v_today,
    'following', true,
    'plan', private.mcp_nutrition_plan_json(v_plan),
    'following_since', v_assignment.start_date,
    'written_by_runner', v_plan.author_id = v_uid);
end;
$$;

create or replace function private.mcp_nutrition_plan_write_gate()
returns uuid
language plpgsql
volatile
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
  if not private.mcp_food_write_enabled() or not private.mcp_food_log_enabled() then
    raise exception 'Changing the nutrition plan or saving a weight entry from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  -- Page 3's line for adding water is the one that names the nutrition plan,
  -- and the same page first lists a body weight; no capability of their own is
  -- registered, to leave private.mcp_first_page_listing as it is.
  perform private.mcp_require_page('water_write');
  perform private.mcp_require_level('add');
  -- A consent withdrawal updates this row, so what it erases cannot be written
  -- again by a call it overtook.
  perform 1 from public.user_profiles p where p.id = v_uid for share;
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to change the nutrition plan or save a weight entry from a connected app.'
      using errcode = 'MCPF1';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('mcp_nutrition_plan:' || v_uid, 0));
  return v_uid;
end;
$$;

revoke execute on function private.mcp_nutrition_plan_write_gate() from public, anon, authenticated;

-- One number of the plan form, rounded to the column's one decimal. The
-- message names the field and its bounds, never what was sent.
create or replace function private.mcp_nutrition_plan_number(payload jsonb, p_key text, p_min numeric, p_max numeric)
returns numeric
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_value numeric;
begin
  if payload -> p_key is null or jsonb_typeof(payload -> p_key) = 'null' then
    return null;
  end if;
  if jsonb_typeof(payload -> p_key) = 'number' then
    v_value := round((payload ->> p_key)::numeric, 1);
  end if;
  if v_value is null or v_value < p_min or v_value > p_max then
    raise exception '% must be a number from % to %.', p_key, p_min, p_max using errcode = 'MCPV1';
  end if;
  return v_value;
end;
$$;

revoke execute on function private.mcp_nutrition_plan_number(jsonb, text, numeric, numeric) from public, anon, authenticated;

create or replace function public.mcp_set_nutrition_plan(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_saves_a_day constant integer := 10;
  v_uid uuid := private.mcp_nutrition_plan_write_gate();
  v_today date := private.mcp_nutrition_today(v_uid);
  v_title text;
  v_notes text;
  v_phase text;
  v_calories numeric;
  v_protein numeric;
  v_carbs numeric;
  v_fat numeric;
  v_training_calories numeric;
  v_training_carbs numeric;
  v_assignment public.nutrition_plan_assignments;
  v_plan public.nutrition_plans;
  v_previous jsonb;
  v_new jsonb;
  v_allowed boolean;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_object_keys(payload) k
              where k not in ('title', 'notes', 'goal_phase', 'target_calories', 'target_protein_g', 'target_carbs_g',
                              'target_fat_g', 'training_calories', 'training_carbs_g')) then
    raise exception 'A nutrition plan takes only title, notes, goal_phase, target_calories, target_protein_g, target_carbs_g, target_fat_g, training_calories and training_carbs_g.'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'title') is distinct from 'string' then
    raise exception 'title must be text.' using errcode = 'MCPV1';
  end if;
  v_title := btrim(payload ->> 'title');
  if length(v_title) not between 1 and 120 then
    raise exception 'title must be 1 to 120 characters.' using errcode = 'MCPV1';
  end if;
  if payload -> 'notes' is not null and jsonb_typeof(payload -> 'notes') not in ('string', 'null') then
    raise exception 'notes must be text.' using errcode = 'MCPV1';
  end if;
  v_notes := nullif(btrim(payload ->> 'notes'), '');
  if length(v_notes) > 1000 then
    raise exception 'notes can be at most 1000 characters.' using errcode = 'MCPV1';
  end if;
  v_phase := coalesce(payload ->> 'goal_phase', 'maintain');
  if jsonb_typeof(coalesce(payload -> 'goal_phase', '"maintain"'::jsonb)) <> 'string'
     or v_phase not in ('cut', 'maintain', 'build', 'recomp') then
    raise exception 'goal_phase must be cut, maintain, build or recomp.' using errcode = 'MCPV1';
  end if;
  v_calories := private.mcp_nutrition_plan_number(payload, 'target_calories', 1200, 12000);
  if v_calories is null then
    raise exception 'target_calories is needed: a number from 1200 to 12000.' using errcode = 'MCPV1';
  end if;
  v_protein := private.mcp_nutrition_plan_number(payload, 'target_protein_g', 0, 2000);
  v_carbs := private.mcp_nutrition_plan_number(payload, 'target_carbs_g', 0, 2000);
  v_fat := private.mcp_nutrition_plan_number(payload, 'target_fat_g', 0, 2000);
  v_training_calories := private.mcp_nutrition_plan_number(payload, 'training_calories', 1200, 12000);
  v_training_carbs := private.mcp_nutrition_plan_number(payload, 'training_carbs_g', 0, 2000);

  v_assignment := private.mcp_governing_nutrition_assignment(v_uid, v_today);
  if v_assignment.id is not null then
    select n.* into v_plan from public.nutrition_plans n where n.id = v_assignment.plan_id for update;
    if v_plan.author_id is distinct from v_uid then
      raise exception 'The plan the runner follows was written by someone else, so a connected app cannot change it. The runner can follow another plan in Threkir.'
        using errcode = 'MCPN1';
    end if;
    perform private.mcp_require_level('edit');
    v_previous := private.mcp_nutrition_plan_json(v_plan);
  end if;

  v_new := jsonb_build_object(
    'title', v_title, 'notes', v_notes, 'goal_phase', v_phase, 'target_calories', v_calories,
    'target_protein_g', v_protein, 'target_carbs_g', v_carbs, 'target_fat_g', v_fat,
    'training_calories', v_training_calories, 'training_carbs_g', v_training_carbs);
  if v_previous is not null and v_previous = v_new then
    return jsonb_build_object('created', false, 'changed', false, 'plan', v_previous, 'previous', null);
  end if;

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_nutrition_plan_day', c_saves_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can change the nutrition plan at most % times a day; nothing was changed. The runner can change it in Threkir.', c_saves_a_day
      using errcode = 'MCPL1';
  end if;

  if v_previous is not null then
    update public.nutrition_plans n
       set title = v_title, notes = v_notes, goal_phase = v_phase, target_calories = v_calories,
           target_protein_g = v_protein, target_carbs_g = v_carbs, target_fat_g = v_fat,
           training_calories = v_training_calories, training_carbs_g = v_training_carbs,
           last_modified_at = now()
     where n.id = v_plan.id
    returning n.* into v_plan;
    return jsonb_build_object('created', false, 'changed', true,
                              'plan', private.mcp_nutrition_plan_json(v_plan), 'previous', v_previous);
  end if;

  insert into public.nutrition_plans (author_id, title, notes, goal_phase, target_calories, target_protein_g,
                                      target_carbs_g, target_fat_g, training_calories, training_carbs_g, last_modified_at)
  values (v_uid, v_title, v_notes, v_phase, v_calories, v_protein, v_carbs, v_fat, v_training_calories,
          v_training_carbs, now())
  returning * into v_plan;
  -- The app's Follow: an assignment starting today or later goes, an earlier
  -- one ends yesterday.
  delete from public.nutrition_plan_assignments a
   where a.client_id = v_uid and a.status = 'active' and a.start_date >= v_today
     and (a.end_date is null or a.end_date >= v_today);
  update public.nutrition_plan_assignments a
     set status = 'ended', end_date = v_today - 1, last_modified_at = now()
   where a.client_id = v_uid and a.status = 'active' and a.start_date < v_today
     and (a.end_date is null or a.end_date >= v_today);
  insert into public.nutrition_plan_assignments (plan_id, client_id, assigned_by, start_date, status, last_modified_at)
  values (v_plan.id, v_uid, v_uid, v_today, 'active', now());
  return jsonb_build_object('created', true, 'changed', true,
                            'plan', private.mcp_nutrition_plan_json(v_plan), 'previous', null);
end;
$$;

create or replace function public.mcp_log_body_weight(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_entries_a_day constant integer := 5;
  v_uid uuid := private.mcp_nutrition_plan_write_gate();
  v_client text := coalesce(private.request_client_id(), '');
  v_request text;
  v_unit text;
  v_kg numeric;
  v_prior private.mcp_body_weight_requests;
  v_metric uuid;
  v_allowed boolean;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_object_keys(payload) k where k not in ('request_id', 'amount', 'unit')) then
    raise exception 'A weight entry takes only request_id, amount and unit.' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  if jsonb_typeof(payload -> 'request_id') is distinct from 'string' or v_request !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID: a new one for each entry, and the same one only to retry this call.'
      using errcode = 'MCPV1';
  end if;
  v_unit := payload ->> 'unit';
  if jsonb_typeof(payload -> 'unit') is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception 'unit must be kg or lb.' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'amount') = 'number' then
    v_kg := round((payload ->> 'amount')::numeric * case v_unit when 'lb' then 0.45359237 else 1 end, 2);
  end if;
  -- The bounds of the app's own weight field.
  if v_kg is null or v_kg < 20 or v_kg > 250 then
    raise exception 'amount must be a number within what Threkir keeps as a body weight: 20 to 250 kg, or 44.1 to 551 lb.'
      using errcode = 'MCPV1';
  end if;

  select q.* into v_prior from private.mcp_body_weight_requests q
   where q.user_id = v_uid and q.client_id = v_client and q.request_id = v_request;
  if found then
    if exists (select 1 from public.body_metrics b where b.id = v_prior.body_metric_id and b.weight_kg <> v_kg) then
      raise exception 'This request_id already saved a weight entry with another amount. Send a new request_id to save this as a new entry.'
        using errcode = 'MCPV1';
    end if;
    return jsonb_build_object('saved', true, 'repeated', true, 'date', private.mcp_nutrition_today(v_uid));
  end if;

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_body_weight_day', c_entries_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can save a weight entry at most % times a day; nothing was saved. The runner can save it in Threkir.', c_entries_a_day
      using errcode = 'MCPL1';
  end if;

  -- The clock, not the transaction's start: the newest entry is the one targets read.
  insert into public.body_metrics (user_id, recorded_at, weight_kg) values (v_uid, clock_timestamp(), v_kg)
  returning id into v_metric;
  insert into private.mcp_body_weight_requests (user_id, client_id, request_id, body_metric_id)
  values (v_uid, v_client, v_request, v_metric);
  -- The mirror every calorie estimate reads (decisions § 1811).
  insert into public.user_settings as s (user_id, prefs, updated_at)
  values (v_uid, jsonb_build_object('body_weight_kg', v_kg), now())
  on conflict (user_id) do update
    set prefs = s.prefs || excluded.prefs, updated_at = now();
  return jsonb_build_object('saved', true, 'repeated', false, 'date', private.mcp_nutrition_today(v_uid));
end;
$$;

revoke execute on function public.mcp_nutrition_plan() from public, anon, authenticated;
revoke execute on function public.mcp_set_nutrition_plan(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_log_body_weight(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_nutrition_plan() to mcp_connector, service_role;
grant execute on function public.mcp_set_nutrition_plan(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_log_body_weight(jsonb) to mcp_connector, service_role;
