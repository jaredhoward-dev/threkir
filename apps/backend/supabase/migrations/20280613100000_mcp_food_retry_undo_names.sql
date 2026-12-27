-- The connector's food tools: a retry after the runner's own edit, an undo
-- that keeps the product, and food names that mention heart rate (decisions
-- § 3338).
--
--   1. mcp_log_food looked its request_id up only among entries still marked
--      logged_by_connector. An entry the runner corrects in the app loses the
--      mark (food_log_runner_edit_takes_ownership), so a retry after that
--      found no first write, or only the entries the runner had not touched.
--      The key is the entry's external_id whoever owns the entry now, as
--      mcp_log_saved_meal has read it from the start. A retry's reply can then
--      hold an entry the runner renamed, so its names are held back like the
--      list's.
--   2. delete_food_entry's undo is a log_food call, and log_food takes no
--      product, so the copy lost food_log.product_ref. The delete now keeps
--      the product beside the row it already keeps for a day
--      (private.mcp_food_deletions), and the undo (request_id undo-<entry id>)
--      takes it from there, or from the trash while the entry is in it, when
--      it logs that one food under the same name.
--   3. list_food_log read food_log directly, so a name the runner typed that
--      mentions heart rate reached the connected app, though list_saved_meals
--      and log_saved_meal hold such a name back. public.mcp_list_food_log
--      returns the same columns with that name null. It runs as the caller, so
--      the food_log policies stay the only gate.
--
-- Lock (docs/backend/migration_locks.md): one nullable ADD COLUMN with no
-- default on private.mcp_food_deletions, a table that holds a day of deletes
-- (catalogue only, no rewrite); the rest is function DDL, REVOKE and GRANT.

alter table private.mcp_food_deletions add column product_ref text;

comment on column private.mcp_food_deletions.product_ref is
  'food_log.product_ref of the deleted entry, for the undo that logs it again.';

-- From 20280425100000_mcp_deletes_to_trash.sql, keeping the product.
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
  insert into private.mcp_food_deletions (entry_id, user_id, entry, product_ref)
  values (v_old.id, v_old.user_id, v_gone, v_old.product_ref)
  on conflict (entry_id) do update
    set entry = excluded.entry, product_ref = excluded.product_ref, deleted_at = now();
  return v_gone || '{"repeated": false}'::jsonb;
end;
$$;

revoke execute on function public.mcp_delete_food_entry(uuid) from public, anon, authenticated;
grant execute on function public.mcp_delete_food_entry(uuid) to mcp_connector, service_role;

-- From 20280425100000_mcp_deletes_to_trash.sql: the request_id is looked up
-- whoever owns the entries now, a repeat holds back a name that mentions
-- heart rate, and the undo of a delete takes the deleted entry's product.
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
      select private.mcp_saved_meal_logged_row(f), true
        from public.food_log f
       where f.user_id = v_uid and f.id in (select private.food_undo_chain(v_uid, v_undone));
    if found then
      return;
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
    select private.mcp_food_row(f), false
      from public.food_log f
      join unnest(v_ids) with ordinality as k(id, n) on k.id = f.id
     order by k.n;
end;
$$;

revoke execute on function public.mcp_log_food(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_food(jsonb) to mcp_connector, service_role;

-- The rows list_food_log reads, newest first, as private.mcp_food_row shapes
-- them. SECURITY INVOKER on purpose: the caller's food_log policies (flag,
-- consent, page, session) decide what it sees. The owner is read from the
-- request's claims, not auth.uid(): mcp_connector has no USAGE on schema auth,
-- and a function body resolves that name as its caller on every call (a policy
-- resolves it once, when it is created).
create function public.mcp_list_food_log(p_from timestamptz, p_to timestamptz, p_limit integer)
returns setof jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
           'id', f.id,
           'started_at', f.started_at,
           'item_name', case when not private.mcp_mentions_heart_rate(f.item_name) then f.item_name end,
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
           'logged_by_connector', f.logged_by_connector)
    from public.food_log f
   where f.user_id = (select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid)
     and f.started_at >= p_from and f.started_at < p_to
   order by f.started_at desc, f.id desc
   limit least(greatest(coalesce(p_limit, 0), 0), 1000);
$$;

revoke execute on function public.mcp_list_food_log(timestamptz, timestamptz, integer) from public, anon, authenticated;
grant execute on function public.mcp_list_food_log(timestamptz, timestamptz, integer) to mcp_connector, service_role;
