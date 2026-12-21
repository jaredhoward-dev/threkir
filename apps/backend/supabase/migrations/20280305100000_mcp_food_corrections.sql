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
--   * mcp_nutrition_targets works out a day's targets in the database, as the
--     app's nutrition page does (private.nutrition_day_targets, held to the web
--     and Dart helpers by fixtures/nutrition_day_targets_cases.json), and
--     returns only targets, what is left, what is unknown and why, and how
--     many hidden activities the day holds: never the weight, height, age or
--     sex behind them. The window is the runner's day in their own zone.
--   * Once the runner edits an entry's content in the app it stops being the
--     connector's (food_log_runner_edit_takes_ownership).
--   * request_id is required, and a delete retried within a day returns the
--     same entry (private.mcp_food_deletions), so neither a lost log reply nor
--     a lost delete reply can log a meal twice.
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
-- Lock: two columns with a constant default and a trigger, catalogue-only
-- locks on food_log held to commit (docs/backend/migration_locks.md); the
-- rest is functions and grants.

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

-- What a delete removed, for a day, so that a delete retried after a lost
-- reply answers with the same entry instead of "no such entry", and Claude
-- keeps its undo. Health data: owner's account cascade, unreadable a day after
-- the delete and erased by the next hourly purge, and gone at once when
-- health-data consent is withdrawn. The purge is a job of its own: inside
-- mcp_delete_food_entry it would run only when somebody deleted an entry, and
-- a refused delete would roll it back.
create table private.mcp_food_deletions (
  entry_id uuid primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  entry jsonb not null,
  deleted_at timestamptz not null default now()
);

create index mcp_food_deletions_deleted_at on private.mcp_food_deletions (deleted_at);
create index mcp_food_deletions_user on private.mcp_food_deletions (user_id);

alter table private.mcp_food_deletions enable row level security;
revoke all on private.mcp_food_deletions from public, anon, authenticated;

create or replace function private.mcp_food_deletions_forget_on_withdrawal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from private.mcp_food_deletions d where d.user_id = new.id;
  return new;
end;
$$;

revoke execute on function private.mcp_food_deletions_forget_on_withdrawal() from public, anon, authenticated;

create trigger mcp_food_deletions_forget_on_withdrawal
  after update of health_data_consent_at on public.user_profiles
  for each row when (old.health_data_consent_at is not null and new.health_data_consent_at is null)
  execute function private.mcp_food_deletions_forget_on_withdrawal();

create or replace function private.purge_stale_mcp_food_deletions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from private.mcp_food_deletions d where d.deleted_at < now() - interval '1 day';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_stale_mcp_food_deletions() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-stale-mcp-food-deletions',
  '37 * * * *',
  $$select private.purge_stale_mcp_food_deletions()$$
);

-- Returns the row as it was, with `repeated` true when an earlier call
-- deleted it within the day.
create or replace function public.mcp_delete_food_entry(p_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_old public.food_log;
  v_gone jsonb;
begin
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
  delete from public.food_log f where f.id = v_old.id and f.user_id = auth.uid();
  insert into private.mcp_food_deletions (entry_id, user_id, entry)
  values (v_old.id, v_old.user_id, private.mcp_food_row(v_old))
  on conflict (entry_id) do update set entry = excluded.entry, deleted_at = now();
  return private.mcp_food_row(v_old) || '{"repeated": false}'::jsonb;
end;
$$;

revoke execute on function public.mcp_delete_food_entry(uuid) from public, anon, authenticated;
grant execute on function public.mcp_delete_food_entry(uuid) to mcp_connector, service_role;

-- ─────────────────────────── The runner's own edits ───────────────────────────

-- Once the runner changes what an entry says in the app, it is theirs: the
-- connector may no longer change or delete it, so Claude cannot overwrite a
-- correction. Only a write carrying the connector's own claims keeps the mark;
-- a phone sync that sends the row back unchanged keeps it too.
create or replace function private.food_log_runner_edit_takes_ownership()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.logged_by_connector and new.logged_by_connector
     and coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '') <> 'mcp_connector'
     and (new.item_name, new.meal_slot, new.started_at, new.calories, new.protein_g, new.carbs_g, new.fat_g,
          new.fiber_g, new.sugar_g, new.sodium_mg, new.saturated_fat_g, new.cholesterol_mg, new.is_estimate)
         is distinct from
         (old.item_name, old.meal_slot, old.started_at, old.calories, old.protein_g, old.carbs_g, old.fat_g,
          old.fiber_g, old.sugar_g, old.sodium_mg, old.saturated_fat_g, old.cholesterol_mg, old.is_estimate) then
    new.logged_by_connector := false;
  end if;
  return new;
end;
$$;

revoke execute on function private.food_log_runner_edit_takes_ownership() from public, anon, authenticated;

create trigger food_log_runner_edit_takes_ownership
  before update on public.food_log
  for each row execute function private.food_log_runner_edit_takes_ownership();

-- ─────────────────────────── Targets ───────────────────────────

-- A discipline label and a keyword reduced to one form, as the web's
-- disciplineKey does: whitespace collapsed, accents and the kana sound marks
-- dropped, lower case.
create or replace function private.nutrition_discipline_key(p_text text)
returns text
language sql
immutable
set search_path = ''
as $$
  select lower(regexp_replace(
    normalize(btrim(regexp_replace(coalesce(p_text, ''), '[[:space:]\u00a0\u3000]+', ' ', 'g')), nfd),
    '[\u0300-\u036f\u3099-\u309c\u30fc-\u30fe]', '', 'g'));
$$;

-- sessionDisciplineMet (exercise_calories.ts): the first rule whose keyword
-- the label holds, else 3.5.
create or replace function private.nutrition_session_met(p_discipline text)
returns double precision
language sql
immutable
set search_path = ''
as $$
  with label as (select private.nutrition_discipline_key(p_discipline) as l)
  select case when (select l from label) = '' then 3.5 else coalesce((
    select r.met from (values
      (1, 4.0, array['power yoga', 'ashtanga', 'パワーヨガ']),
      (2, 3.5, array['surya namaskar', 'sun salutation']),
      (3, 3.0, array['hot yoga', 'bikram', 'ホットヨガ']),
      (4, 2.7, array['vinyasa']),
      (5, 2.3, array['yoga', 'ヨガ']),
      (6, 2.8, array['pilates', 'ピラティス']),
      (7, 3.3, array['tai chi', 'taichi', 'tai-chi', 'qigong', 'qi gong', '太極拳', '気功']),
      (8, 2.3, array['stretch', 'mobility', 'flexib', 'étirement', 'mobilité', 'dehn', 'mobilität', 'beweglichkeit',
                     'estiramiento', 'movilidad', 'alongamento', 'mobilidade', 'ストレッチ']),
      (9, 5.0, array['hiit', 'circuit', 'strength', 'bootcamp', 'boot camp', 'conditioning', 'kraft', 'renforcement',
                     'musculation', 'fuerza', 'força', '筋トレ'])
    ) as r(n, met, keywords)
     where exists (select 1 from unnest(r.keywords) k
                    where strpos((select l from label), private.nutrition_discipline_key(k)) > 0)
     order by r.n limit 1), 3.5) end::double precision;
$$;

-- The day's targets from what the app's nutrition page reads, as its helpers
-- work them out: computeNutritionTargets with exerciseCaloriesForDay
-- (nutrition_targets.ts, exercise_calories.ts), or, when a nutrition plan
-- governs the day, activeAssignmentForDate and prescribedTargets
-- (meal_plan.ts). fixtures/nutrition_day_targets_cases.json holds this, the
-- web helpers and their Dart twins to the same answers.
--
-- p: { day, weight_kg, height_cm, age_years, sex, activity_level, goal,
--      run_distances_m: [], gym_sessions: [{ duration_s, session_plan_id,
--      session_discipline }], hidden_activities, plans: [{ id, start_date,
--      end_date, status, created_at, target_calories, target_protein_g,
--      target_carbs_g, target_fat_g, training_calories, training_carbs_g }] }
-- Returns { source, calories, protein_g, carbs_g, fat_g } (a macro the plan
-- does not set is null), or { source: null, missing: [...] }.
create or replace function private.nutrition_day_targets(p jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_plan jsonb;
  v_trained boolean := jsonb_array_length(coalesce(p -> 'run_distances_m', '[]'))
    + jsonb_array_length(coalesce(p -> 'gym_sessions', '[]'))
    + coalesce((p ->> 'hidden_activities')::integer, 0) > 0;
  v_w double precision := (p ->> 'weight_kg')::double precision;
  v_h double precision := (p ->> 'height_cm')::double precision;
  v_age double precision := (p ->> 'age_years')::double precision;
  v_rest double precision;
  v_train double precision;
  v_missing text[] := '{}';
  v_exercise double precision := 0;
  v_item jsonb;
  v_met double precision;
  v_base double precision;
  v_cal double precision;
  v_protein double precision;
  v_fat double precision;
begin
  select x.a into v_plan
    from jsonb_array_elements(coalesce(p -> 'plans', '[]')) as x(a)
   where (x.a ->> 'start_date') <= (p ->> 'day')
     and case when x.a ->> 'end_date' is null then x.a ->> 'status' = 'active'
              else (p ->> 'day') <= (x.a ->> 'end_date') end
   order by x.a ->> 'start_date' collate "C" desc, x.a ->> 'created_at' collate "C" desc, x.a ->> 'id' collate "C" desc
   limit 1;
  if v_plan is not null and not coalesce((v_plan ->> 'target_calories')::double precision >= 0, false) then
    return jsonb_build_object('source', null, 'missing', jsonb_build_array('nutrition_plan_calories'));
  end if;
  if v_plan is not null then
    v_rest := (v_plan ->> 'target_calories')::double precision;
    v_train := case when v_trained and (v_plan ->> 'training_calories')::double precision >= 0
                    then (v_plan ->> 'training_calories')::double precision end;
    return jsonb_build_object(
      'source', 'nutrition_plan',
      'calories', greatest(1200, floor(coalesce(v_train, v_rest) + 0.5)),
      'protein_g', floor(case when (v_plan ->> 'target_protein_g')::double precision >= 0
                              then (v_plan ->> 'target_protein_g')::double precision end + 0.5),
      'carbs_g', floor(coalesce(
                   case when v_trained and (v_plan ->> 'training_carbs_g')::double precision >= 0
                        then (v_plan ->> 'training_carbs_g')::double precision end,
                   case when (v_plan ->> 'target_carbs_g')::double precision >= 0
                        then (v_plan ->> 'target_carbs_g')::double precision end) + 0.5),
      'fat_g', floor(case when (v_plan ->> 'target_fat_g')::double precision >= 0
                          then (v_plan ->> 'target_fat_g')::double precision end + 0.5));
  end if;

  if v_w is null then v_missing := v_missing || 'weight'::text; end if;
  if v_h is null then v_missing := v_missing || 'height'::text; end if;
  if v_age is null then v_missing := v_missing || 'date_of_birth'::text; end if;
  if cardinality(v_missing) = 0 and (v_w <= 0 or v_h <= 0 or v_age <= 0 or v_w > 500 or v_h > 300 or v_age > 120) then
    v_missing := array['body_metrics_out_of_range'];
  end if;
  if cardinality(v_missing) > 0 then
    return jsonb_build_object('source', null, 'missing', to_jsonb(v_missing));
  end if;

  for v_item in select x.e from jsonb_array_elements(coalesce(p -> 'run_distances_m', '[]')) as x(e) loop
    if jsonb_typeof(v_item) = 'number' and (v_item #>> '{}')::double precision > 0 then
      v_exercise := v_exercise + 1.036 * v_w * ((v_item #>> '{}')::double precision / 1000);
    end if;
  end loop;
  for v_item in select x.e from jsonb_array_elements(coalesce(p -> 'gym_sessions', '[]')) as x(e) loop
    if (v_item ->> 'duration_s')::double precision > 0 then
      v_met := case when coalesce(v_item ->> 'session_plan_id', '') = '' then 5.0
                    else private.nutrition_session_met(v_item ->> 'session_discipline') end;
      v_exercise := v_exercise + v_met * v_w * ((v_item ->> 'duration_s')::double precision / 3600);
    end if;
  end loop;

  v_base := (10 * v_w + 6.25 * v_h - 5 * v_age
             + case p ->> 'sex' when 'male' then 5 when 'female' then -161 else -78 end)
    * case p ->> 'activity_level'
        when 'sedentary' then 1.2 when 'light' then 1.375 when 'moderate' then 1.55
        when 'active' then 1.725 when 'very_active' then 1.9 else 1.55 end
    + case p ->> 'goal' when 'lose' then -500 when 'gain' then 300 else 0 end;
  v_cal := greatest(1200, floor(v_base / 10 + 0.5) * 10) + greatest(0, floor(v_exercise + 0.5));
  v_protein := floor(1.8 * v_w + 0.5);
  v_fat := floor((0.3 * v_cal) / 9 + 0.5);
  return jsonb_build_object(
    'source', 'body_metrics',
    'calories', v_cal,
    'protein_g', v_protein,
    'carbs_g', floor(greatest(0, v_cal - v_protein * 4 - v_fat * 9) / 4 + 0.5),
    'fat_g', v_fat);
end;
$$;

revoke execute on function private.nutrition_discipline_key(text) from public, anon, authenticated;
revoke execute on function private.nutrition_session_met(text) from public, anon, authenticated;
revoke execute on function private.nutrition_day_targets(jsonb) from public, anon, authenticated;

-- One day's targets and what is left, for the connector. The window is the
-- runner's own calendar day in their time zone, worked out here, so a caller
-- cannot narrow it to find when a hidden activity happened. Only targets,
-- what was eaten, counts and reasons leave: never the weight, height, age,
-- sex or exercise calories behind them. Runs from the sources the connector
-- withholds (private.mcp_source_hidden) count as training but are never
-- measured; their number comes back. Null while the session is gone, the
-- food log flag is off or health-data consent is absent.
create or replace function public.mcp_nutrition_targets(p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_tz text;
  v_from timestamptz;
  v_to timestamptz;
  v_hidden integer;
  v_targets jsonb;
  v_food record;
  v_budget jsonb := '{}';
  v_unknown jsonb := '[]';
  v_key text;
  v_target numeric;
  v_eaten numeric;
  v_missing integer;
begin
  if v_uid is null or not private.mcp_session_live() or not private.mcp_food_log_enabled()
     or not private.health_data_consented(v_uid) then
    return null;
  end if;
  v_tz := coalesce((select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = v_uid), 'UTC');
  begin
    perform now() at time zone v_tz;
  exception when invalid_parameter_value then
    v_tz := 'UTC';
  end;
  if p_day is null or p_day > (now() at time zone v_tz)::date + 1 then
    raise exception 'the day can be at most tomorrow' using errcode = 'MCPV1';
  end if;
  v_from := p_day::timestamp at time zone v_tz;
  v_to := (p_day + 1)::timestamp at time zone v_tz;

  select count(*)::integer into v_hidden from public.runs r
   where r.user_id = v_uid and r.started_at >= v_from and r.started_at < v_to
     and private.mcp_source_hidden(r.source);

  v_targets := private.nutrition_day_targets(jsonb_build_object(
    'day', p_day,
    'weight_kg', (select b.weight_kg from public.body_metrics b where b.user_id = v_uid order by b.recorded_at desc limit 1),
    'height_cm', (select u.height_cm from public.user_profiles u where u.id = v_uid),
    'age_years', (select case when a between 0 and 120 then a end
                    from (select extract(year from age((now() at time zone 'UTC')::date, u.date_of_birth))::integer as a
                            from public.user_profiles u where u.id = v_uid) x),
    'sex', (select u.gender from public.user_profiles u where u.id = v_uid),
    'activity_level', (select s.prefs ->> 'nutrition_activity_level' from public.user_settings s where s.user_id = v_uid),
    'goal', (select s.prefs ->> 'nutrition_goal' from public.user_settings s where s.user_id = v_uid),
    'run_distances_m', (select coalesce(jsonb_agg(r.distance_m order by r.started_at, r.id), '[]') from public.runs r
                         where r.user_id = v_uid and r.started_at >= v_from and r.started_at < v_to
                           and not private.mcp_source_hidden(r.source)),
    'hidden_activities', v_hidden,
    'gym_sessions', (select coalesce(jsonb_agg(jsonb_build_object(
                       'duration_s', g.duration_s,
                       'session_plan_id', g.metadata ->> 'session_plan_id',
                       'session_discipline', g.metadata ->> 'session_discipline') order by g.started_at, g.id), '[]')
                       from public.gym_workouts g
                      where g.user_id = v_uid and g.started_at >= v_from and g.started_at < v_to),
    'plans', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', a.id, 'start_date', a.start_date, 'end_date', a.end_date, 'status', a.status,
                'created_at', a.created_at,
                'target_calories', n.target_calories, 'target_protein_g', n.target_protein_g,
                'target_carbs_g', n.target_carbs_g, 'target_fat_g', n.target_fat_g,
                'training_calories', n.training_calories, 'training_carbs_g', n.training_carbs_g)), '[]')
                from public.nutrition_plan_assignments a
                join public.nutrition_plans n on n.id = a.plan_id
               where a.client_id = v_uid and a.start_date <= p_day)));

  select count(*)::integer as entries,
         count(*) filter (where f.is_estimate)::integer as estimated,
         round(coalesce(sum(f.calories), 0)) as calories, count(*) filter (where f.calories is null)::integer as calories_missing,
         round(coalesce(sum(f.protein_g), 0)) as protein_g, count(*) filter (where f.protein_g is null)::integer as protein_g_missing,
         round(coalesce(sum(f.carbs_g), 0)) as carbs_g, count(*) filter (where f.carbs_g is null)::integer as carbs_g_missing,
         round(coalesce(sum(f.fat_g), 0)) as fat_g, count(*) filter (where f.fat_g is null)::integer as fat_g_missing
    into v_food
    from public.food_log f
   where f.user_id = v_uid and f.started_at >= v_from and f.started_at < v_to;

  if v_targets ->> 'source' is null then
    v_unknown := (select jsonb_agg(jsonb_build_object('value', 'targets', 'reason', x.m))
                    from jsonb_array_elements_text(v_targets -> 'missing') as x(m));
  end if;
  foreach v_key in array array['calories', 'protein_g', 'carbs_g', 'fat_g'] loop
    v_target := (v_targets ->> v_key)::numeric;
    v_eaten := (to_jsonb(v_food) ->> v_key)::numeric;
    v_missing := (to_jsonb(v_food) ->> (v_key || '_missing'))::integer;
    if v_target is null then
      v_budget := v_budget || jsonb_build_object(v_key, null);
      if v_targets ->> 'source' is not null then
        v_unknown := v_unknown || jsonb_build_object('value', v_key || '.target', 'reason', 'not_in_nutrition_plan');
      end if;
    else
      v_budget := v_budget || jsonb_build_object(v_key, jsonb_build_object(
        'target', v_target,
        'eaten_at_least', v_eaten,
        'left', case when v_missing > 0 then null else v_target - v_eaten end,
        'left_at_most', v_target - v_eaten,
        'entries_missing', v_missing));
      if v_missing > 0 then
        v_unknown := v_unknown || jsonb_build_object('value', v_key || '.left', 'reason', 'entries_without_value',
                                                     'entries', v_missing);
      end if;
    end if;
  end loop;

  return jsonb_build_object(
    'date', p_day,
    'time_zone', v_tz,
    'source', v_targets -> 'source',
    'targets', case when v_targets ->> 'source' is null then null else v_budget end,
    'unknown', v_unknown,
    'hidden_activities', v_hidden,
    'entry_count', v_food.entries,
    'estimated_entries', v_food.estimated);
end;
$$;

revoke execute on function public.mcp_nutrition_targets(date) from public, anon, authenticated;
grant execute on function public.mcp_nutrition_targets(date) to mcp_connector, service_role;
