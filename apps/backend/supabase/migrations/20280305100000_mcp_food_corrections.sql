-- The Claude connector's food log tools, corrected (issue #1672, decisions
-- § 3109): estimates are marked, impossible calories are refused, an entry
-- Claude logged can be changed or deleted, the extended nutrients go both
-- ways, a reused request_id with other content is refused, and the day's
-- nutrition targets can be read.
--
--   * food_log.is_estimate: the amounts are a guess, not a label or a figure
--     the runner gave. The web and phone diaries mark such an entry.
--   * food_log.logged_by_connector: the row came from public.mcp_log_food.
--     It, not external_id, decides what the connector may change: a saved meal
--     copies its items' external_id, so the runner's own later entry can carry
--     an 'mcp:' id, and an entry logged without a request_id carries none.
--   * mcp_log_food keeps its name and argument and returns more columns, so it
--     is dropped and created again. With a request_id, entry n is stored as
--     'mcp:<request_id>:<md5 of the meal as checked>:<n>'. A repeat compares
--     the fingerprint, not the rows, because the rows may have been corrected
--     since. The lookup reads only connector rows under the advisory lock and
--     relies on no unique index on external_id.
--   * mcp_update_food_entry / mcp_delete_food_entry act on the token user's
--     own connector rows from the last 30 days, the window mcp_log_food
--     accepts, so a deleted entry can always be logged again. Both return the
--     row as it was.
--   * mcp_nutrition_inputs returns what the app's nutrition page reads to work
--     out a day's targets, and the function computes them with copies of the
--     page's own helpers (functions/mcp/nutrition_targets.ts). Runs from the
--     sources the connector never shows are counted, never measured.
--
-- Calories against macros (private.mcp_food_energy_check), with E the energy
-- of the macros sent at 4/4/9 kcal a gram:
--   too many:  more than 1.25 E + 800, plus 4000 while any macro is unknown.
--              The 800 is alcohol, which is in no macro (a bottle of wine is
--              about 600 kcal), and fibre a label leaves out of its carbs.
--   too few:   less than 70 % of protein and fat's energy, minus 50. Carbs are
--              left out: fibre and sweeteners carry little or no energy.
-- With no macro sent there is nothing to compare.
--
-- Every function checks the live grant session, the flags and health-data
-- consent first. Errors reuse the connector's SQLSTATEs (20280220110000):
-- MCPV1 invalid, MCPF1 closed, MCPL1 daily limit, MCPN1 not an entry the
-- connector can change.
--
-- Lock: two columns with a constant default, a catalogue-only ACCESS EXCLUSIVE
-- on food_log (docs/backend/migration_locks.md); the rest is functions and
-- grants.

alter table public.food_log
  add column is_estimate boolean not null default false,
  add column logged_by_connector boolean not null default false;

comment on column public.food_log.is_estimate is
  'The amounts are an estimate, not a label or a figure the runner gave.';
comment on column public.food_log.logged_by_connector is
  'Logged through public.mcp_log_food (the Claude connector); the connector may change or delete only these.';

grant select (fiber_g, sugar_g, sodium_mg, saturated_fat_g, cholesterol_mg, is_estimate, logged_by_connector)
  on public.food_log to mcp_connector;

-- ─────────────────────────── Shared checks ───────────────────────────

create or replace function private.mcp_food_write_gate()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_food_write_enabled() or not private.mcp_food_log_enabled() then
    raise exception 'Logging food from Claude is not switched on.'
      using errcode = 'MCPF1';
  end if;
  if not private.health_data_consented(auth.uid()) then
    raise exception 'Turn on health data consent in Threkir to log food from Claude.'
      using errcode = 'MCPF1';
  end if;
end;
$$;

revoke execute on function private.mcp_food_write_gate() from public, anon, authenticated;

create or replace function private.mcp_food_time(p_value jsonb)
returns timestamptz
language plpgsql
stable
set search_path = ''
as $$
declare
  v_at timestamptz;
begin
  if jsonb_typeof(p_value) <> 'string' then
    raise exception 'started_at must be a date and time' using errcode = 'MCPV1';
  end if;
  begin
    v_at := (p_value #>> '{}')::timestamptz;
  exception when others then
    raise exception 'started_at must be a date and time, e.g. 2026-12-18T12:30:00Z' using errcode = 'MCPV1';
  end;
  if (p_value #>> '{}') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?\s*(Z|z|[+-]\d{2}(:?\d{2})?)$' then
    raise exception 'started_at must be a date and time with its offset, e.g. 2026-12-18T12:30:00-05:00' using errcode = 'MCPV1';
  end if;
  return v_at;
end;
$$;

revoke execute on function private.mcp_food_time(jsonb) from public, anon, authenticated;

create or replace function private.mcp_food_time_in_window(p_at timestamptz)
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_at > now() + interval '1 day' then
    raise exception 'started_at is more than a day ahead' using errcode = 'MCPV1';
  end if;
  if p_at < now() - interval '30 days' then
    raise exception 'started_at is more than 30 days ago; log older meals in Threkir' using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.mcp_food_time_in_window(timestamptz) from public, anon, authenticated;

create or replace function private.mcp_food_energy_check(
  p_where text, p_calories numeric, p_protein numeric, p_carbs numeric, p_fat numeric
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_energy numeric := 4 * coalesce(p_protein, 0) + 4 * coalesce(p_carbs, 0) + 9 * coalesce(p_fat, 0);
  v_floor numeric := 0.7 * (4 * coalesce(p_protein, 0) + 9 * coalesce(p_fat, 0)) - 50;
  v_ceiling numeric := 1.25 * v_energy + 800
    + case when p_protein is null or p_carbs is null or p_fat is null then 4000 else 0 end;
begin
  if p_calories is null or (p_protein is null and p_carbs is null and p_fat is null) then
    return;
  end if;
  if p_calories > v_ceiling then
    raise exception '%: % kcal is too many for the macros sent, which hold about % kcal. Check for kJ sent as kcal, a misplaced decimal or a macro left out, then send corrected amounts',
      p_where, p_calories::float8, round(v_energy) using errcode = 'MCPV1';
  end if;
  if p_calories < v_floor then
    raise exception '%: % kcal is too few for the macros sent, which hold about % kcal. Check that calories and macros are for the same portion, then send corrected amounts',
      p_where, p_calories::float8, round(v_energy) using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.mcp_food_energy_check(text, numeric, numeric, numeric, numeric) from public, anon, authenticated;

-- One entry, checked and normalised: exactly food_log's content columns.
create or replace function private.mcp_food_entry(p_entry jsonb, p_where text, p_slot text, p_check_energy boolean)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_name text;
  v_calories numeric;
  v_protein numeric;
  v_carbs numeric;
  v_fat numeric;
  v_estimate jsonb;
begin
  if jsonb_typeof(p_entry) <> 'object' then
    raise exception '%: must be an object', p_where using errcode = 'MCPV1';
  end if;
  v_name := private.mcp_plan_text(p_entry -> 'item_name', p_where, 'item_name', 200);
  if v_name is null then
    raise exception '%: needs item_name', p_where using errcode = 'MCPV1';
  end if;
  v_calories := private.mcp_food_amount(p_entry -> 'calories', p_where, 'calories', 10000);
  v_protein := private.mcp_food_amount(p_entry -> 'protein_g', p_where, 'protein_g', 1000);
  v_carbs := private.mcp_food_amount(p_entry -> 'carbs_g', p_where, 'carbs_g', 1000);
  v_fat := private.mcp_food_amount(p_entry -> 'fat_g', p_where, 'fat_g', 1000);
  if p_check_energy then
    perform private.mcp_food_energy_check(p_where, v_calories, v_protein, v_carbs, v_fat);
  end if;
  v_estimate := coalesce(p_entry -> 'is_estimate', 'null'::jsonb);
  if jsonb_typeof(v_estimate) not in ('boolean', 'null') then
    raise exception '%: is_estimate must be true or false', p_where using errcode = 'MCPV1';
  end if;
  return jsonb_build_object(
    'item_name', v_name,
    'meal_slot', coalesce(private.mcp_food_slot(p_entry -> 'meal_slot', p_where), p_slot),
    'calories', v_calories,
    'protein_g', v_protein,
    'carbs_g', v_carbs,
    'fat_g', v_fat,
    'fiber_g', private.mcp_food_amount(p_entry -> 'fiber_g', p_where, 'fiber_g', 1000),
    'sugar_g', private.mcp_food_amount(p_entry -> 'sugar_g', p_where, 'sugar_g', 1000),
    'sodium_mg', private.mcp_food_amount(p_entry -> 'sodium_mg', p_where, 'sodium_mg', 100000),
    'saturated_fat_g', private.mcp_food_amount(p_entry -> 'saturated_fat_g', p_where, 'saturated_fat_g', 1000),
    'cholesterol_mg', private.mcp_food_amount(p_entry -> 'cholesterol_mg', p_where, 'cholesterol_mg', 10000),
    'is_estimate', v_estimate = 'true'::jsonb
  );
end;
$$;

revoke execute on function private.mcp_food_entry(jsonb, text, text, boolean) from public, anon, authenticated;

-- A row as the connector returns it: no user_id, is_public or external_id.
create or replace function private.mcp_food_row(f public.food_log)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', f.id,
    'started_at', f.started_at,
    'item_name', f.item_name,
    'meal_slot', f.meal_slot,
    'calories', f.calories,
    'protein_g', f.protein_g,
    'carbs_g', f.carbs_g,
    'fat_g', f.fat_g,
    'fiber_g', f.fiber_g,
    'sugar_g', f.sugar_g,
    'sodium_mg', f.sodium_mg,
    'saturated_fat_g', f.saturated_fat_g,
    'cholesterol_mg', f.cholesterol_mg,
    'is_estimate', f.is_estimate,
    'logged_by_connector', f.logged_by_connector
  );
$$;

revoke execute on function private.mcp_food_row(public.food_log) from public, anon, authenticated;

-- ─────────────────────────── Log ───────────────────────────

drop function public.mcp_log_food(jsonb);

create function public.mcp_log_food(payload jsonb)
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
begin
  perform private.mcp_food_write_gate();

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;

  if payload ? 'request_id' and jsonb_typeof(payload -> 'request_id') <> 'null' then
    if jsonb_typeof(payload -> 'request_id') <> 'string'
       or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
      raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
    end if;
    v_request := payload ->> 'request_id';
  end if;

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

  if v_request is not null then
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
    v_prefix := v_prefix || v_fingerprint || ':';
    if v_stored is not null then
      return query
        select private.mcp_food_row(f), true
          from public.food_log f
         where f.user_id = v_uid and f.logged_by_connector and left(f.external_id, length(v_prefix)) = v_prefix
         order by length(f.external_id), f.external_id;
      return;
    end if;
  end if;

  perform private.mcp_food_time_in_window(coalesce(v_at, v_now));

  for v_i in 1 .. jsonb_array_length(v_rows) loop
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(v_uid, 'mcp_food_log_create_day', c_entries_a_day, 86400) c;
    if not v_allowed then
      v_retry := greatest(coalesce(v_retry, 0), 60);
      raise exception 'Claude can log at most % food entries a day; nothing was logged. Try again in %, or log it in Threkir.',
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
      case when v_request is null then null else v_prefix || (v_i + 1) end,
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

revoke execute on function public.mcp_log_food(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_food(jsonb) to mcp_connector, service_role;

-- ─────────────────────────── Change and delete ───────────────────────────

-- The token user's entry, locked, or a refusal saying why it stays as it is.
create or replace function private.mcp_food_own_entry(p_id uuid)
returns public.food_log
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_row public.food_log;
begin
  select * into v_row from public.food_log f
   where f.id = p_id and f.user_id = auth.uid()
     for update;
  if not found then
    raise exception 'There is no food log entry with that id. It may have been deleted already; call list_food_log.'
      using errcode = 'MCPN1';
  end if;
  if not v_row.logged_by_connector then
    raise exception 'That entry was logged in Threkir, not through Claude, so only the runner can change it, in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_row.started_at < now() - interval '30 days' then
    raise exception 'That entry is more than 30 days old; the runner can change it in Threkir.'
      using errcode = 'MCPN1';
  end if;
  return v_row;
end;
$$;

revoke execute on function private.mcp_food_own_entry(uuid) from public, anon, authenticated;

create or replace function public.mcp_update_food_entry(p_id uuid, changes jsonb)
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
  v_old public.food_log;
  v_new public.food_log;
  v_at timestamptz;
  v_changes jsonb;
  v_row jsonb;
begin
  perform private.mcp_food_write_gate();
  if changes is null or jsonb_typeof(changes) <> 'object' then
    raise exception 'the changes must be an object' using errcode = 'MCPV1';
  end if;
  select coalesce(jsonb_object_agg(c.key, c.value), '{}'::jsonb) into v_changes
    from jsonb_each(changes) c where c.key = any(c_fields);
  if v_changes = '{}'::jsonb and not changes ? 'started_at' then
    raise exception 'send at least one field to change' using errcode = 'MCPV1';
  end if;

  v_old := private.mcp_food_own_entry(p_id);
  v_at := v_old.started_at;
  if changes ? 'started_at' then
    v_at := private.mcp_food_time(changes -> 'started_at');
    perform private.mcp_food_time_in_window(v_at);
  end if;
  v_row := private.mcp_food_entry(private.mcp_food_row(v_old) || v_changes, 'the entry', null, v_changes ?| c_amounts);

  update public.food_log f set
    item_name = v_row ->> 'item_name',
    meal_slot = v_row ->> 'meal_slot',
    started_at = v_at,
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
  where f.id = v_old.id and f.user_id = auth.uid()
  returning f.* into v_new;

  return jsonb_build_object('entry', private.mcp_food_row(v_new), 'previous', private.mcp_food_row(v_old));
end;
$$;

revoke execute on function public.mcp_update_food_entry(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.mcp_update_food_entry(uuid, jsonb) to mcp_connector, service_role;

create or replace function public.mcp_delete_food_entry(p_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_old public.food_log;
begin
  perform private.mcp_food_write_gate();
  v_old := private.mcp_food_own_entry(p_id);
  delete from public.food_log f where f.id = v_old.id and f.user_id = auth.uid();
  return private.mcp_food_row(v_old);
end;
$$;

revoke execute on function public.mcp_delete_food_entry(uuid) from public, anon, authenticated;
grant execute on function public.mcp_delete_food_entry(uuid) to mcp_connector, service_role;

-- ─────────────────────────── Targets ───────────────────────────

-- Null while the grant's session is gone, the food log flag is off or the
-- runner's health-data consent is absent. The age comes back, never the date
-- of birth. `runs` leaves out the sources in lib.ts EXCLUDED_RUN_SOURCES and
-- counts them in `hidden_activities`; nutrition_targets.test.ts pins the list.
create or replace function public.mcp_nutrition_inputs(p_day date, p_from timestamptz, p_to timestamptz)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'weight_kg', (select b.weight_kg from public.body_metrics b
                   where b.user_id = p.id order by b.recorded_at desc limit 1),
    'height_cm', p.height_cm,
    'age_years', extract(year from age((now() at time zone 'UTC')::date, p.date_of_birth))::integer,
    'sex', p.gender,
    'activity_level', s.prefs ->> 'nutrition_activity_level',
    'goal', s.prefs ->> 'nutrition_goal',
    'run_distances_m', (
      select coalesce(jsonb_agg(r.distance_m), '[]'::jsonb) from public.runs r
       where r.user_id = p.id and r.started_at >= p_from and r.started_at < p_to
         and r.source not in ('healthkit', 'healthconnect', 'strava', 'garmin')),
    'hidden_activities', (
      select count(*) from public.runs r
       where r.user_id = p.id and r.started_at >= p_from and r.started_at < p_to
         and r.source in ('healthkit', 'healthconnect', 'strava', 'garmin')),
    'gym_sessions', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'duration_s', g.duration_s,
               'session_plan_id', g.metadata ->> 'session_plan_id',
               'session_discipline', g.metadata ->> 'session_discipline')), '[]'::jsonb)
        from public.gym_workouts g
       where g.user_id = p.id and g.started_at >= p_from and g.started_at < p_to),
    'plan_assignments', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', a.id, 'plan_id', a.plan_id, 'start_date', a.start_date, 'end_date', a.end_date,
               'status', a.status, 'created_at', a.created_at,
               'target_calories', n.target_calories, 'target_protein_g', n.target_protein_g,
               'target_carbs_g', n.target_carbs_g, 'target_fat_g', n.target_fat_g,
               'training_calories', n.training_calories, 'training_carbs_g', n.training_carbs_g)), '[]'::jsonb)
        from public.nutrition_plan_assignments a
        join public.nutrition_plans n on n.id = a.plan_id
       where a.client_id = p.id and a.start_date <= p_day
         and (a.end_date is null or a.end_date >= p_day))
  )
    from public.user_profiles p
    left join public.user_settings s on s.user_id = p.id
   where p.id = auth.uid()
     and p.health_data_consent_at is not null
     and private.mcp_session_live()
     and private.mcp_food_log_enabled();
$$;

revoke execute on function public.mcp_nutrition_inputs(date, timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.mcp_nutrition_inputs(date, timestamptz, timestamptz) to mcp_connector, service_role;
