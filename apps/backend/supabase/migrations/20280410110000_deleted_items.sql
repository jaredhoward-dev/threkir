-- Recently deleted: a trash for food entries, gym workouts, gym routines and
-- session plans (issue #1684 P3.5, decisions § 3202).
--
--   * public.deleted_items: one row per deleted item, holding the row and the
--     rows that hang off it as they were (`content`, table name to rows), what
--     pointed at it (`links`), and a name and date for the list. No client
--     role holds any grant on it; the functions below are the only way in, and
--     none of them returns `content`. It is in public only so the data export
--     can read it as service_role.
--   * public.move_to_trash, restore_deleted_item, list_deleted_items and
--     delete_for_good: the runner's own items, behind the `recently_deleted`
--     switch, which is off. The connector role can run none of them.
--   * Expiry is 28 days. A daily job removes what is past it, whatever the
--     switch says, and an expired item is no longer listed or restored even if
--     the job is late. A second job fails its run when anything is older than
--     29 days.
--   * Withdrawing health-data consent removes trashed food entries, and the
--     check-in score and heart rate inside trashed workouts, in the same
--     transaction. Nothing keeps a copy, so no restore brings them back.
--   * The account's deletion cascades.
--
-- What pointed at a deleted item:
--   * a logged workout names its routine or session plan by id in `metadata`,
--     with no foreign key. It is left alone, and the name resolves again after
--     a restore, which keeps the id.
--   * a club class loses its attached routine or plan at once (the foreign key
--     sets it null). A restore attaches it again only where the class still
--     exists, has nothing attached, and the runner may still organise it.
--   * the record that a connected app created a routine or plan is linked again.
--   * a club template goes back to its club only if the runner is still one of
--     its admins. Otherwise it comes back as a personal item.
--   * a routine taken out of the public library by a naming dispute comes back
--     unshared.
--
-- Lock (docs/backend/migration_locks.md): one new table, whose foreign key
-- scans nothing. Functions and cron rows otherwise.

create table public.deleted_items (
  user_id uuid not null references auth.users (id) on delete cascade,
  item_kind text not null
    constraint deleted_items_item_kind_check
    check (item_kind in ('food', 'gym_workout', 'gym_routine', 'session_plan')),
  item_id uuid not null,
  -- 200 is the longest name any of the four items can hold.
  name text
    constraint deleted_items_name_len_chk check (char_length(name) <= 200),
  item_date timestamptz,
  content jsonb not null,
  links jsonb not null default '{}'::jsonb,
  deleted_at timestamptz not null default now(),
  primary key (user_id, item_kind, item_id)
);

create index deleted_items_user_deleted_at on public.deleted_items (user_id, deleted_at desc);
create index deleted_items_deleted_at on public.deleted_items (deleted_at);

comment on table public.deleted_items is
  'Items the runner deleted, kept 28 days so they can be restored, and for nothing else: never read for totals, coaching or analytics. No client grants; reached through move_to_trash, restore_deleted_item, list_deleted_items and delete_for_good (decisions § 3202).';

alter table public.deleted_items enable row level security;
revoke all on public.deleted_items from public, anon, authenticated;
grant all on public.deleted_items to service_role;

create or replace function private.recently_deleted_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('recently_deleted', auth.uid());
$$;

create or replace function private.require_recently_deleted()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'recently deleted: not signed in' using errcode = 'insufficient_privilege';
  end if;
  if not private.recently_deleted_enabled() then
    raise exception 'recently deleted is not switched on' using errcode = 'feature_not_supported';
  end if;
end;
$$;

revoke execute on function private.require_recently_deleted() from public, anon, authenticated, service_role;

create or replace function private.deleted_item_lifetime()
returns interval
language sql
immutable
set search_path = ''
as $$ select interval '28 days' $$;

revoke execute on function private.deleted_item_lifetime() from public, anon, authenticated, service_role;

-- The item's own table first, then every table that cascades from it, each
-- after the one it points at. deleted_items_test.sql compares this with the
-- foreign keys in the catalogue, so a new child table fails there until it is
-- named here.
create or replace function private.deleted_item_tables(p_kind text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case p_kind
    when 'food' then array['food_log']
    when 'gym_workout' then array['gym_workouts', 'gym_sets']
    when 'gym_routine' then array['gym_routines', 'gym_routine_exercises', 'gym_routine_sets']
    when 'session_plan' then array['session_plans', 'session_plan_blocks', 'session_plan_items']
  end;
$$;

revoke execute on function private.deleted_item_tables(text) from public, anon, authenticated, service_role;

-- Puts saved rows back into one table. Only the columns the saved rows carry
-- are written, so a column added since takes its default and a dropped one is
-- passed over.
create or replace function private.insert_saved_rows(p_table text, p_rows jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_columns text;
begin
  if coalesce(jsonb_array_length(p_rows), 0) = 0 then
    return;
  end if;
  select string_agg(quote_ident(a.attname), ', ' order by a.attnum)
    into v_columns
    from pg_catalog.pg_attribute a
   where a.attrelid = format('public.%I', p_table)::regclass
     and a.attnum > 0
     and not a.attisdropped
     and a.attgenerated = ''
     and (p_rows -> 0) ? a.attname::text;
  execute format(
    'insert into public.%1$I (%2$s) select %2$s from jsonb_populate_recordset(null::public.%1$I, $1)',
    p_table, v_columns
  ) using p_rows;
end;
$$;

revoke execute on function private.insert_saved_rows(text, jsonb) from public, anon, authenticated, service_role;

create or replace function private.owns_live_item(p_user_id uuid, p_kind text, p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case p_kind
    when 'food' then exists (select 1 from public.food_log f where f.id = p_id and f.user_id = p_user_id)
    when 'gym_workout' then exists (select 1 from public.gym_workouts w where w.id = p_id and w.user_id = p_user_id)
    when 'gym_routine' then exists (select 1 from public.gym_routines r where r.id = p_id and r.author_id = p_user_id)
    when 'session_plan' then exists (select 1 from public.session_plans p where p.id = p_id and p.author_id = p_user_id)
    else false
  end;
$$;

revoke execute on function private.owns_live_item(uuid, text, uuid) from public, anon, authenticated, service_role;

-- 'moved'      the item is in the trash now
-- 'not_found'  the caller has no such item; nothing changed
create or replace function public.move_to_trash(p_kind text, p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_name text;
  v_date timestamptz;
  v_content jsonb;
  v_links jsonb := '{}'::jsonb;
begin
  perform private.require_recently_deleted();
  if private.deleted_item_tables(p_kind) is null or p_id is null then
    raise exception 'move_to_trash: a known kind of item and its id are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  -- A consent withdrawal updates this row, so the two take turns and a health
  -- value cannot reach the trash after the withdrawal has emptied it.
  perform 1 from public.user_profiles p where p.id = v_uid for share;

  if p_kind = 'food' then
    if not private.health_data_consented(v_uid) then
      return 'not_found';
    end if;
    select f.item_name, f.started_at, jsonb_build_object('food_log', jsonb_build_array(to_jsonb(f)))
      into v_name, v_date, v_content
      from public.food_log f
     where f.id = p_id and f.user_id = v_uid
       for update;
    if not found then
      return 'not_found';
    end if;
    delete from public.food_log f where f.id = p_id;

  elsif p_kind = 'gym_workout' then
    perform 1 from public.gym_workouts w where w.id = p_id and w.user_id = v_uid for update;
    if not found then
      return 'not_found';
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
    v_links := jsonb_build_object('app_request_ids', coalesce((
      select jsonb_agg(q.request_id) from private.mcp_gym_workout_requests q
       where q.user_id = v_uid and q.workout_id = p_id), '[]'::jsonb));
    delete from public.gym_workouts w where w.id = p_id;

  elsif p_kind = 'gym_routine' then
    perform 1 from public.gym_routines r where r.id = p_id and r.author_id = v_uid for update;
    if not found then
      return 'not_found';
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
      'app_request_ids', coalesce((
        select jsonb_agg(q.request_id) from private.mcp_gym_routine_requests q
         where q.user_id = v_uid and q.routine_id = p_id), '[]'::jsonb));
    delete from public.gym_routines r where r.id = p_id;

  else
    perform 1 from public.session_plans p where p.id = p_id and p.author_id = v_uid for update;
    if not found then
      return 'not_found';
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
         where q.user_id = v_uid and q.plan_id = p_id), '[]'::jsonb));
    delete from public.session_plans p where p.id = p_id;
  end if;

  -- An id already in the trash is an item a phone saved again after it was
  -- deleted. The copy deleted last is the one to keep.
  insert into public.deleted_items (user_id, item_kind, item_id, name, item_date, content, links)
  values (v_uid, p_kind, p_id, v_name, v_date, v_content, v_links)
  on conflict (user_id, item_kind, item_id) do update
    set name = excluded.name, item_date = excluded.item_date, content = excluded.content,
        links = excluded.links, deleted_at = excluded.deleted_at;
  return 'moved';
end;
$$;

-- 'restored'          the item is back, under its old id
-- 'already_restored'  it is not in the trash and the caller has it: the answer
--                     to a restore sent again after a lost reply
-- 'conflict'          something saved since stands where it was (the id, or a
--                     re-import with the same external id). Nothing is
--                     overwritten and the item stays in the trash
-- 'not_found'         not in the caller's trash, or past its 28 days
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
    update private.mcp_gym_workout_requests q
       set workout_id = p_id
     where q.user_id = v_uid and q.workout_id is null
       and v_item.links -> 'app_request_ids' ? q.request_id;
  elsif p_kind = 'gym_routine' then
    update public.events e
       set gym_routine_id = p_id
      from public.gym_routines r
     where e.id = any(v_events)
       and r.id = p_id
       and (r.is_public_template or r.club_id = e.club_id)
       and e.gym_routine_id is null and e.session_plan_id is null
       and private.is_event_organiser(e.club_id);
    update private.mcp_gym_routine_requests q
       set routine_id = p_id
     where q.user_id = v_uid and q.routine_id is null
       and v_item.links -> 'app_request_ids' ? q.request_id;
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

-- Newest first, at most 200 a call. The next page starts before the last
-- row's deleted_at.
create or replace function public.list_deleted_items(p_before timestamptz default null, p_limit integer default 100)
returns table (
  item_kind text,
  item_id uuid,
  name text,
  item_date timestamptz,
  deleted_at timestamptz,
  expires_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  perform private.require_recently_deleted();
  return query
  select d.item_kind, d.item_id, d.name, d.item_date, d.deleted_at,
         d.deleted_at + private.deleted_item_lifetime()
    from public.deleted_items d
   where d.user_id = v_uid
     and d.deleted_at > now() - private.deleted_item_lifetime()
     and (p_before is null or d.deleted_at < p_before)
   order by d.deleted_at desc, d.item_id
   limit least(greatest(coalesce(p_limit, 100), 1), 200);
end;
$$;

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
  return found;
end;
$$;

revoke execute on function public.move_to_trash(text, uuid) from public, anon;
revoke execute on function public.restore_deleted_item(text, uuid) from public, anon;
revoke execute on function public.list_deleted_items(timestamptz, integer) from public, anon;
revoke execute on function public.delete_for_good(text, uuid) from public, anon;
grant execute on function public.move_to_trash(text, uuid) to authenticated;
grant execute on function public.restore_deleted_item(text, uuid) to authenticated;
grant execute on function public.list_deleted_items(timestamptz, integer) to authenticated;
grant execute on function public.delete_for_good(text, uuid) to authenticated;

-- ─────────────────────────── Health-data consent ───────────────────────────

create or replace function private.erase_deleted_items_health(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_keys text[] := private.run_hr_metadata_keys() || array['session_checkin'];
begin
  delete from public.deleted_items d where d.user_id = p_user_id and d.item_kind = 'food';
  -- last_modified_at moves on as private.erase_consent_gated_values moves it
  -- for a live workout: a phone holding the score would otherwise win after a
  -- restore.
  update public.deleted_items d
     set content = jsonb_set(
           jsonb_set(d.content, '{gym_workouts,0,metadata}', (d.content #> '{gym_workouts,0,metadata}') - v_keys),
           '{gym_workouts,0,last_modified_at}',
           to_jsonb(greatest(now(),
             (d.content #>> '{gym_workouts,0,last_modified_at}')::timestamptz + interval '1 microsecond')))
   where d.user_id = p_user_id
     and d.item_kind = 'gym_workout'
     and (d.content #> '{gym_workouts,0,metadata}') ?| v_keys;
end;
$$;

revoke execute on function private.erase_deleted_items_health(uuid) from public, anon, authenticated, service_role;

-- From 20271227100008_health_consent_hr_food_transitions.sql, plus the trash.
-- Every way consent ends runs this one: the withdrawal RPC, a direct null of
-- the stamp, and the backlog purge.
create or replace function private.erase_health_records(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_keys text[] := private.run_hr_metadata_keys();
begin
  if p_user_id is null then
    return;
  end if;
  -- The runs gate would otherwise hold what this deletes.
  perform set_config('app.health_erase', 'on', true);

  delete from private.withheld_run_hr where user_id = p_user_id;

  update public.runs
     set metadata = metadata - v_keys,
         hr_series_url = null
   where user_id = p_user_id
     and (metadata ?| v_keys or hr_series_url is not null);

  delete from public.food_log where user_id = p_user_id;

  perform private.erase_deleted_items_health(p_user_id);

  update public.live_run_pings
     set bpm = null
   where user_id = p_user_id and bpm is not null;

  update public.race_pings
     set bpm = null
   where user_id = p_user_id and bpm is not null;

  insert into public.jobs (kind, payload)
  values ('health_hr_erase', jsonb_build_object('user_id', p_user_id));

  perform set_config('app.health_erase', '', true);
end;
$$;

revoke execute on function private.erase_health_records(uuid) from public, anon, authenticated;
grant execute on function private.erase_health_records(uuid) to service_role;

-- ─────────────────────────── Expiry ───────────────────────────

create or replace function private.purge_deleted_items()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.deleted_items d where d.deleted_at <= now() - private.deleted_item_lifetime();
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_deleted_items() from public, anon, authenticated, service_role;

create or replace function private.deleted_items_overdue_summary()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'overdue_count', count(*),
    'oldest_age_s', coalesce(extract(epoch from now() - min(d.deleted_at))::bigint, 0))
    from public.deleted_items d
   where d.deleted_at < now() - interval '29 days';
$$;

revoke execute on function private.deleted_items_overdue_summary() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-deleted-items',
  '57 4 * * *',
  $$select private.purge_deleted_items()$$
);

select cron.schedule(
  'deleted-items-overdue-alert',
  '9 5 * * *',
  $$select private.raise_when_alerting('deleted-items-overdue-alert', s, (s ->> 'overdue_count')::int > 0) from private.deleted_items_overdue_summary() s$$
);

-- Last in the file: the prod_config guard reads a mention of a gate that has a
-- function body after it as that gate's newest definition.
revoke execute on function private.recently_deleted_enabled() from public, anon, authenticated, service_role;
