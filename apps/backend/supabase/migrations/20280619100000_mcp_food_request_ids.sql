-- The connector's food tools: a request id stays used after its meal is gone,
-- and the name of a changed or deleted entry is screened (decisions § 3368).
--
--   1. mcp_log_food and mcp_log_saved_meal looked their request_id up in
--      food_log and in the trash only. A delete while `recently_deleted` is off
--      leaves neither, so a retry after it logged the meal again. Each now
--      records the id in private.mcp_food_requests in the transaction that logs
--      the meal, under the advisory lock both already take, so of two retries
--      sent together one logs and the other finds the entries. The record is
--      whose the id is and when it was used: nothing about the meal. It goes
--      after 30 days, with the account, and when health-data consent is
--      withdrawn. The trash lookup stays: an entry can sit there longer than the
--      record, and meals logged before this migration have none.
--   2. mcp_update_food_entry and mcp_delete_food_entry returned item_name as it
--      is stored. An entry log_saved_meal wrote is the connector's and carries
--      a name the runner typed, so such a name could still reach the app. Both
--      now answer through the rule list_food_log follows. The undo of a delete
--      then has no name to send, so mcp_log_food reads it from the kept delete
--      or the trash, and says it is too late once neither has it. An update
--      gives no entry such a name and replaces none, so its undo always works.
--
-- Lock (docs/backend/migration_locks.md): one new, empty table and its index,
-- and functions. The withdrawal trigger on user_profiles is not touched, only
-- the function it already runs.

create table private.mcp_food_requests (
  user_id uuid not null references auth.users (id) on delete cascade,
  request_id text not null check (request_id ~ '^[A-Za-z0-9_-]{8,64}$'),
  created_at timestamptz not null default now(),
  primary key (user_id, request_id)
);

create index mcp_food_requests_created_at on private.mcp_food_requests (created_at);

comment on table private.mcp_food_requests is
  'The request ids log_food and log_saved_meal have used, never what they logged, so a retry after the meal was deleted logs nothing. Purged 30 days after created_at (decisions § 3368).';

alter table private.mcp_food_requests enable row level security;
revoke all on private.mcp_food_requests from public, anon, authenticated;

create or replace function private.purge_stale_mcp_food_requests()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from private.mcp_food_requests q where q.created_at < now() - interval '30 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_stale_mcp_food_requests() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-stale-mcp-food-requests',
  '45 4 * * *',
  $$select private.purge_stale_mcp_food_requests()$$
);

-- From 20280305100000_mcp_food_corrections.sql, plus the request ids.
create or replace function private.mcp_food_deletions_forget_on_withdrawal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from private.mcp_food_deletions d where d.user_id = new.id;
  delete from private.mcp_food_requests q where q.user_id = new.id;
  return new;
end;
$$;

revoke execute on function private.mcp_food_deletions_forget_on_withdrawal() from public, anon, authenticated;

-- ─────────────────────────── Names ───────────────────────────

-- A row as private.mcp_food_row builds it, as a reply may show it.
create or replace function private.mcp_food_shown(p_row jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select p_row || case when private.mcp_mentions_heart_rate(p_row ->> 'item_name') then '{"item_name": null}'::jsonb else '{}'::jsonb end;
$$;

revoke execute on function private.mcp_food_shown(jsonb) from public, anon, authenticated;

create or replace function private.mcp_saved_meal_logged_row(f public.food_log)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select private.mcp_food_shown(private.mcp_food_row(f));
$$;

revoke execute on function private.mcp_saved_meal_logged_row(public.food_log) from public, anon, authenticated;

-- ─────────────────────────── Log ───────────────────────────

-- From 20280613100000_mcp_food_retry_undo_names.sql: the request id is recorded
-- and looked up, and an undo without the entry's name takes it from the delete.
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
  v_product text;
  v_kept_name text;
  v_too_late boolean := false;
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

  -- A delete's undo leaves out a name that mentions heart rate, since its reply
  -- could not show it, and the entry gets it back from what the delete kept.
  -- The function code deployed before this migration sends that missing name as
  -- the text "null".
  if v_request ~ '^undo-[0-9a-f]{32}$' and jsonb_array_length(v_entries) = 1
     and jsonb_typeof(v_entries -> 0) = 'object'
     and coalesce(v_entries #>> '{0,item_name}', 'null') = 'null' then
    v_undone := substr(v_request, 6)::uuid;
    select coalesce(
             (select d.entry ->> 'item_name' from private.mcp_food_deletions d
               where d.entry_id = v_undone and d.user_id = v_uid
                 and d.deleted_at >= v_now - interval '1 day'),
             (select t.content #>> '{food_log,0,item_name}' from public.deleted_items t
               where t.user_id = v_uid and t.item_kind = 'food' and t.item_id = v_undone))
      into v_kept_name;
    -- Too late is said below, once the meal is known not to be back already;
    -- until then the entry is checked under a stand-in name.
    v_too_late := v_kept_name is null;
    v_entries := jsonb_set(v_entries, '{0,item_name}', to_jsonb(coalesce(v_kept_name, 'too late')));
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
      select private.mcp_saved_meal_logged_row(f), true
        from public.food_log f
       where f.user_id = v_uid and f.id in (select private.food_undo_chain(v_uid, v_undone));
    if found then
      return;
    end if;
    if v_too_late then
      raise exception 'it is too late to undo this delete, because Threkir no longer keeps the entry''s name. Ask the runner what the food was and log it with a new request_id'
        using errcode = 'MCPV1';
    end if;
    -- The undo's arguments carry no product, so the copy takes the deleted
    -- entry's, while it is still the same food.
    if jsonb_array_length(v_rows) = 1 then
      select coalesce(
               (select d.product_ref from private.mcp_food_deletions d
                 where d.entry_id = v_undone and d.user_id = v_uid
                   and d.entry ->> 'item_name' = v_rows #>> '{0,item_name}'),
               (select t.content #>> '{food_log,0,product_ref}' from public.deleted_items t
                 where t.user_id = v_uid and t.item_kind = 'food' and t.item_id = v_undone
                   and t.content #>> '{food_log,0,item_name}' = v_rows #>> '{0,item_name}'))
        into v_product;
    end if;
  end if;

  v_fingerprint := md5(jsonb_build_object('at', extract(epoch from v_at), 'entries', v_rows)::text);
  v_prefix := 'mcp:' || v_request || ':';
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_food:' || v_uid || ':' || v_request, 0));
  -- An entry the runner corrected since is theirs, and still that meal.
  select split_part(f.external_id, ':', 3) into v_stored
    from public.food_log f
   where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
   limit 1;
  if v_stored is not null and v_stored <> v_fingerprint then
    raise exception 'this request_id already logged a different meal, which is still in the food log. Send a new request_id to log this one as well, or correct that meal with update_food_entry'
      using errcode = 'MCPV1';
  end if;
  if v_stored is null and (exists (
    select 1 from private.mcp_food_requests q where q.user_id = v_uid and q.request_id = v_request)
    or exists (
    select 1 from public.deleted_items d
     where d.user_id = v_uid and d.item_kind = 'food'
       and left(d.content #>> '{food_log,0,external_id}', length(v_prefix)) = v_prefix)) then
    raise exception 'this request_id already logged a meal, which was deleted since. Send a new request_id only if the runner wants it logged again'
      using errcode = 'MCPV1';
  end if;
  v_prefix := v_prefix || v_fingerprint || ':';
  if v_stored is not null then
    return query
      select private.mcp_saved_meal_logged_row(f), true
        from public.food_log f
       where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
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

  insert into private.mcp_food_requests (user_id, request_id) values (v_uid, v_request);

  for v_i in 0 .. jsonb_array_length(v_rows) - 1 loop
    v_row := v_rows -> v_i;
    insert into public.food_log as f (
      user_id, item_name, meal_slot, started_at,
      calories, protein_g, carbs_g, fat_g,
      fiber_g, sugar_g, sodium_mg, saturated_fat_g, cholesterol_mg,
      product_ref, is_estimate, logged_by_connector, is_public, external_id, last_modified_at
    ) values (
      v_uid, v_row ->> 'item_name', v_row ->> 'meal_slot', coalesce(v_at, v_now),
      (v_row ->> 'calories')::numeric, (v_row ->> 'protein_g')::numeric,
      (v_row ->> 'carbs_g')::numeric, (v_row ->> 'fat_g')::numeric,
      (v_row ->> 'fiber_g')::numeric, (v_row ->> 'sugar_g')::numeric,
      (v_row ->> 'sodium_mg')::numeric, (v_row ->> 'saturated_fat_g')::numeric,
      (v_row ->> 'cholesterol_mg')::numeric,
      v_product, (v_row ->> 'is_estimate')::boolean, true, false,
      v_prefix || (v_i + 1),
      v_now
    )
    returning f.id into v_id;
    v_ids := v_ids || v_id;
  end loop;

  return query
    select case when v_kept_name is null then private.mcp_food_row(f) else private.mcp_saved_meal_logged_row(f) end, false
      from public.food_log f
      join unnest(v_ids) with ordinality as k(id, n) on k.id = f.id
     order by k.n;
end;
$$;

revoke execute on function public.mcp_log_food(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_food(jsonb) to mcp_connector, service_role;

-- From 20280503100000_mcp_saved_meals.sql: the same record, since one
-- request_id names one meal across both.
create or replace function public.mcp_log_saved_meal(payload jsonb)
returns table (entry jsonb, repeated boolean)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_max_entries constant integer := 20;
  c_entries_a_day constant integer := 100;
  c_max_servings constant integer := 20;
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_at timestamptz;
  v_slot text;
  v_id uuid;
  v_servings numeric := 1;
  v_saved jsonb;
  v_rows jsonb;
  v_row jsonb;
  v_n integer;
  v_request text;
  v_prefix text;
  v_fingerprint text;
  v_stored text;
  v_allowed boolean;
  v_retry integer;
begin
  perform private.mcp_food_write_gate();
  if not private.mcp_saved_meals_enabled() then
    raise exception 'Saved meals are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('saved_meal_log');

  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_object_keys(payload) k
              where k not in ('saved_meal_id', 'servings', 'meal_slot', 'started_at', 'request_id')) then
    raise exception 'this takes only saved_meal_id, servings, meal_slot, started_at and request_id' using errcode = 'MCPV1';
  end if;
  -- The undo- ids are delete_food_entry's own, and food_undo_chain reads them.
  if jsonb_typeof(payload -> 'request_id') is distinct from 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' or (payload ->> 'request_id') ~ '^undo-' then
    raise exception 'request_id is required: send a new UUID for this meal, and the same one only to retry this call' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  if jsonb_typeof(payload -> 'saved_meal_id') is distinct from 'string'
     or (payload ->> 'saved_meal_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'saved_meal_id is required: the id as list_saved_meals returned it' using errcode = 'MCPV1';
  end if;
  v_id := (payload ->> 'saved_meal_id')::uuid;
  if payload ? 'servings' and jsonb_typeof(payload -> 'servings') <> 'null' then
    if jsonb_typeof(payload -> 'servings') <> 'number' then
      raise exception 'servings must be a number' using errcode = 'MCPV1';
    end if;
    v_servings := (payload ->> 'servings')::numeric;
    if v_servings < 0.01 or v_servings > c_max_servings then
      raise exception 'servings must be from 0.01 to %', c_max_servings using errcode = 'MCPV1';
    end if;
  end if;
  v_slot := private.mcp_food_slot(payload -> 'meal_slot', 'the meal');
  if payload ? 'started_at' and jsonb_typeof(payload -> 'started_at') <> 'null' then
    v_at := private.mcp_food_time(payload -> 'started_at');
  end if;

  -- What was asked for, not what the meal holds: a retry after the runner
  -- edited or deleted the saved meal is still a retry. Same keys and lock as
  -- mcp_log_food, so one request_id names one meal across both.
  v_fingerprint := md5(jsonb_build_object(
    'saved_meal', v_id, 'servings', trim_scale(v_servings), 'slot', v_slot, 'at', extract(epoch from v_at))::text);
  v_prefix := 'mcp:' || v_request || ':';
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_food:' || v_uid || ':' || v_request, 0));
  -- An entry the runner corrected since is theirs, and still that meal.
  select split_part(f.external_id, ':', 3) into v_stored
    from public.food_log f
   where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
   limit 1;
  if v_stored is not null and v_stored <> v_fingerprint then
    raise exception 'this request_id already logged a different meal, which is still in the food log. Send a new request_id to log this one as well'
      using errcode = 'MCPV1';
  end if;
  if v_stored is not null then
    return query
      select private.mcp_saved_meal_logged_row(f), true
        from public.food_log f
       where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
       order by length(f.external_id), f.external_id;
    return;
  end if;
  if exists (select 1 from private.mcp_food_requests q where q.user_id = v_uid and q.request_id = v_request)
     or exists (select 1 from public.deleted_items d
              where d.user_id = v_uid and d.item_kind = 'food'
                and left(d.content #>> '{food_log,0,external_id}', length(v_prefix)) = v_prefix) then
    raise exception 'this request_id already logged a meal, which was deleted since. Send a new request_id only if the runner wants it logged again'
      using errcode = 'MCPV1';
  end if;

  perform private.mcp_food_time_in_window(coalesce(v_at, v_now));

  select m.saved into v_saved from private.saved_meals(v_uid, v_id) m;
  if not found then
    raise exception 'no saved meal or recipe of the runner''s has that id; call list_saved_meals' using errcode = 'MCPV1';
  end if;
  v_rows := private.saved_meal_entries(v_saved, v_servings::double precision, v_slot);
  v_n := jsonb_array_length(v_rows);
  if v_n = 0 then
    raise exception 'that saved meal holds no foods, so there is nothing to log' using errcode = 'MCPV1';
  end if;
  if v_n > c_max_entries then
    raise exception 'that saved meal holds % foods, and at most % can be logged from a connected app at once; the runner can log it in Threkir',
      v_n, c_max_entries using errcode = 'MCPV1';
  end if;
  for v_row, v_n in select r.value, r.ordinality from jsonb_array_elements(v_rows) with ordinality r loop
    perform private.mcp_food_amount(v_row -> 'calories', 'food ' || v_n || ' of that many servings', 'calories', 10000);
    perform private.mcp_food_amount(v_row -> 'protein_g', 'food ' || v_n || ' of that many servings', 'protein_g', 1000);
    perform private.mcp_food_amount(v_row -> 'carbs_g', 'food ' || v_n || ' of that many servings', 'carbs_g', 1000);
    perform private.mcp_food_amount(v_row -> 'fat_g', 'food ' || v_n || ' of that many servings', 'fat_g', 1000);
  end loop;

  for v_n in 1 .. jsonb_array_length(v_rows) loop
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(v_uid, 'mcp_food_log_create_day', c_entries_a_day, 86400) c;
    if not coalesce(v_allowed, false) then
      v_retry := greatest(coalesce(v_retry, 0), 60);
      raise exception 'Connected apps can log at most % food entries a day; nothing was logged. Try again in %, or log it in Threkir.',
        c_entries_a_day,
        case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
             else ceil(v_retry / 60.0)::integer || ' minute(s)' end
        using errcode = 'MCPL1';
    end if;
  end loop;

  insert into private.mcp_food_requests (user_id, request_id) values (v_uid, v_request);

  insert into public.food_log (
    user_id, item_name, meal_slot, started_at, calories, protein_g, carbs_g, fat_g,
    product_ref, is_estimate, logged_by_connector, is_public, external_id, last_modified_at)
  select v_uid, r.value ->> 'item_name', r.value ->> 'meal_slot', coalesce(v_at, v_now),
         (r.value ->> 'calories')::numeric, (r.value ->> 'protein_g')::numeric,
         (r.value ->> 'carbs_g')::numeric, (r.value ->> 'fat_g')::numeric,
         r.value ->> 'product_ref', (r.value ->> 'is_estimate')::boolean, true, false,
         v_prefix || v_fingerprint || ':' || r.ordinality, v_now
    from jsonb_array_elements(v_rows) with ordinality r;

  return query
    select private.mcp_saved_meal_logged_row(f), false
      from public.food_log f
     where f.user_id = v_uid and left(f.external_id, length(v_prefix)) = v_prefix
     order by length(f.external_id), f.external_id;
end;
$$;

revoke execute on function public.mcp_log_saved_meal(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_saved_meal(jsonb) to mcp_connector, service_role;

-- ─────────────────────────── Change and delete ───────────────────────────

-- From 20280305100000_mcp_food_corrections.sql: a name that mentions heart rate
-- is neither returned nor replaced.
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
  -- As a plan's name (20280428100000): the reply could not say what the name
  -- was, so nobody could put it back.
  if v_changes ? 'item_name' and private.mcp_mentions_heart_rate(v_old.item_name) then
    raise exception 'This entry''s name mentions heart rate, so connected apps cannot see it or change it; the runner can rename the entry in Threkir. Its other fields can be changed.'
      using errcode = 'MCPV1';
  end if;
  v_at := v_old.started_at;
  if changes ? 'started_at' then
    v_at := private.mcp_food_time(changes -> 'started_at');
    perform private.mcp_food_time_in_window(v_at);
  end if;
  v_row := private.mcp_food_entry(private.mcp_food_row(v_old) || v_changes, 'the entry', null, v_changes ?| c_amounts);
  -- Nor into such a name: the undo would be refused above.
  if v_changes ? 'item_name' and private.mcp_mentions_heart_rate(v_row ->> 'item_name') then
    raise exception 'Threkir reads that name as mentioning heart rate, so a connected app cannot give it to an entry; pick another name for the food'
      using errcode = 'MCPV1';
  end if;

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

  return jsonb_build_object('entry', private.mcp_saved_meal_logged_row(v_new), 'previous', private.mcp_saved_meal_logged_row(v_old));
end;
$$;

revoke execute on function public.mcp_update_food_entry(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.mcp_update_food_entry(uuid, jsonb) to mcp_connector, service_role;

-- From 20280613100000_mcp_food_retry_undo_names.sql: the kept row still holds
-- the name, for the undo; the reply does not.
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
      return private.mcp_food_shown(v_gone) || '{"repeated": true}'::jsonb;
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
  insert into private.mcp_food_deletions (entry_id, user_id, entry, product_ref)
  values (v_old.id, v_old.user_id, v_gone, v_old.product_ref)
  on conflict (entry_id) do update
    set entry = excluded.entry, product_ref = excluded.product_ref, deleted_at = now();
  -- This delete's undo has not been used, even if one of an earlier delete of
  -- the same entry was.
  delete from private.mcp_food_requests q
   where q.user_id = v_old.user_id and q.request_id = 'undo-' || replace(v_old.id::text, '-', '');
  return private.mcp_food_shown(v_gone) || '{"repeated": false}'::jsonb;
end;
$$;

revoke execute on function public.mcp_delete_food_entry(uuid) from public, anon, authenticated;
grant execute on function public.mcp_delete_food_entry(uuid) to mcp_connector, service_role;
