-- A settings change that arrives late no longer replaces a newer one
-- (decisions § 3695).
--
-- merge_my_settings applied changes in the order they arrived. A request the
-- client gave up on, or one from a phone that was offline for a day, could put
-- an old value over a newer one: "public" over "private" included.
--
-- Every key now has the time of its last change, and a change to a key applies
-- only when it was made at that time or later. `run_goals` has one time per
-- goal, and one for the last time the whole setting was cleared. A removed key
-- keeps its time, so a late change cannot bring it back.
--
--   * The times are on this database's clock. A client reads it once
--     (settings_clock_us) and then from the `clock_us` in each answer, and sends
--     when the change was made and when it is being sent, both on that clock.
--     When the second is more than 30 s from the real time, the client's idea of
--     the clock is wrong (or the request is very late): nothing is applied and
--     the answer holds only the clock. A time ahead of the clock counts as now,
--     so no device can lock a key.
--   * A device also numbers its changes (`p_line`, `p_n`). Over a key it was the
--     last to change, its own numbers decide and no clock does. A change that
--     comes again (the answer was lost) changes nothing. An answer holds the
--     highest number known on the line (`line_n`): a device that has not
--     counted that far was put back to an earlier state, and goes on under a
--     new line.
--   * `p_certain` false says the device's clock was moved, or may have been,
--     since the change was made, so its time is a guess. A setting that decides
--     who sees or reaches the runner then takes the narrower of the two values
--     (private.settings_narrower) instead of trusting the guess. The result
--     still holds what another device chose, so it is recorded with the time of
--     that choice: the device's next uncertain change is narrowed again, and a
--     certain one replaces it only when made after that time.
--   * An uncertain change is recorded at the latest time it can have been made,
--     with the earliest beside it. A change another device made in between may
--     be the newer one, so its narrower value is taken too.
--   * Privacy zones travel as the new list and, in `privacy_zones_from`, the
--     list it was edited from. Only the zones the person added and removed are
--     applied, to whatever the server holds, so a list edited from an old copy
--     erases nobody's zone and no time is needed. An edited zone is its old
--     value removed and its new one added, so it outlives a removal elsewhere.
--     Without `privacy_zones_from` (released clients) the list replaces the
--     whole setting, as before. `privacy_zones_from` is never stored.
--   * An answer names the keys that do not hold what was asked (`not_applied`).
--   * merge_my_settings(jsonb) and merge_my_device_settings(text, jsonb, text,
--     text) stay for released clients and for mcp_set_goals. They send no time,
--     so their changes count as made when they arrive, as before.
--   * Everything else that writes a bag (a setting a connected app changes, a
--     consent withdrawal, a restored backup, a plan dismissal) is timed by a
--     trigger, with no change to the writer.
--   * Withdrawing health-data consent also times the gated keys the bag did not
--     hold, so one still waiting on a phone is not stored afterwards.
--   * `new_weekly_goal` is a question, not a value. It is ignored when its
--     goal was changed, or all goals cleared, after it was made, and when the
--     same change was already answered: a retry used to file the goal a second
--     time. When only the weekly figure was changed since, that is left alone
--     and the goal is filed under its own id.
--
-- A key nothing has changed since this migration has no time, and any change to
-- it applies.
--
-- The merge runs as its owner because the times are out of the clients' reach;
-- each public function acts on auth.uid() alone.
--
-- Lock: a new table, functions, and a trigger on user_settings,
-- user_device_settings and user_profiles, each a short SHARE ROW EXCLUSIVE with
-- no scan (docs/backend/migration_locks.md).

create table private.settings_change_times (
  user_id uuid not null references auth.users (id) on delete cascade,
  bag text not null,
  times jsonb not null default '{}'::jsonb,
  primary key (user_id, bag)
);

comment on table private.settings_change_times is
  'When each settings key last changed: [microseconds since 1970 on this database''s clock, the line of the device that changed it, its number there, the time of the value it was narrowed against, and the earliest it can have been made when its time is uncertain], the last four null when a trigger recorded it. bag is ''universal'' or ''device:<device id>''; a goal''s key is ''run_goals/<goal id>'', an answered change''s is ''answered/<change id>''.';

alter table private.settings_change_times enable row level security;
revoke all on table private.settings_change_times from public, anon, authenticated;

create or replace function private.settings_clock_us()
returns bigint
language sql
volatile
set search_path = ''
as $$
  select (extract(epoch from clock_timestamp()) * 1000000)::bigint;
$$;

create or replace function private.json_object_or_empty(p_value jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_value) = 'object' then p_value else '{}'::jsonb end;
$$;

-- The keys that differ between two bags, a goal as `run_goals/<id>`.
create or replace function private.settings_changed_keys(p_old jsonb, p_new jsonb)
returns text[]
language sql
immutable
set search_path = ''
as $$
  with bags as (
    select private.json_object_or_empty(p_old) as o, private.json_object_or_empty(p_new) as n
  ), goals as (
    select private.json_object_or_empty(o -> 'run_goals') as o,
           private.json_object_or_empty(n -> 'run_goals') as n
      from bags
  )
  select coalesce(array_agg(k), '{}') from (
    select key as k
      from bags, jsonb_object_keys(o || n) key
     where (o -> key) is distinct from (n -> key)
       and (key <> 'run_goals' or jsonb_typeof(n -> key) is distinct from 'object')
    union all
    select 'run_goals/' || id
      from goals, jsonb_object_keys(o || n) id
     where (o -> id) is distinct from (n -> id)
  ) changed;
$$;

-- `p_times` with every key in `p_keys` at `p_at`, never moved back. Keys are the
-- caller's, so only the newest 1000 are kept, and the
-- newest 50 answered changes beside them. `p_over` has, for a key whose change
-- was narrowed or is uncertain, [the time of the value it was narrowed
-- against, the earliest it can have been made].
create or replace function private.settings_times_with(
  p_times jsonb, p_keys text[], p_at bigint, p_line text default null, p_n bigint default null,
  p_over jsonb default '{}'::jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_object_agg(t.key, jsonb_build_array(t.at, t.line, t.n, t.over, t.since)), '{}'::jsonb) from (
    select m.*, row_number() over (partition by m.key like 'answered/%' order by m.at desc, m.key) as place from (
      select coalesce(k.key, e.key) as key,
             case when k.key is null then (e.value ->> 0)::bigint
                  else greatest(p_at, (e.value ->> 0)::bigint) end as at,
             case when k.key is null then e.value ->> 1 else p_line end as line,
             case when k.key is null then (e.value ->> 2)::bigint else p_n end as n,
             case when k.key is null then (e.value ->> 3)::bigint
                  else (p_over -> k.key ->> 0)::bigint end as over,
             case when k.key is null then (e.value ->> 4)::bigint
                  else (p_over -> k.key ->> 1)::bigint end as since
        from jsonb_each(p_times) e
        full join (select distinct unnest(p_keys) as key) k on k.key = e.key
    ) m
  ) t where t.place <= case when t.key like 'answered/%' then 50 else 1000 end;
$$;

-- Whether a change is newer than the last one recorded for a key.
create or replace function private.settings_change_wins(p_last jsonb, p_at bigint, p_line text, p_n bigint)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case
    when p_last is null then true
    when p_last ->> 1 = p_line and p_last ->> 2 is not null and p_n is not null
      then p_n = (p_last ->> 2)::bigint
           or (p_n > (p_last ->> 2)::bigint and p_at >= coalesce((p_last ->> 3)::bigint, 0))
    else p_at >= (p_last ->> 0)::bigint
  end;
$$;

-- How many people a value lets see or reach the runner, higher for more; null
-- for a setting that is not about that. JSON null is the setting's default.
create or replace function private.settings_reach(p_key text, p_value jsonb)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case
    when p_key = 'privacy_default'
      then case p_value #>> '{}' when 'public' then 2 when 'followers' then 1 else 0 end
    when p_key = 'discoverable_in_search'
      then case when p_value #>> '{}' = 'false' then 0 else 1 end
    when p_key in ('discoverable_nearby', 'strava_auto_share', 'auto_live_share')
      then case when p_value #>> '{}' = 'true' then 1 else 0 end
    when p_key in ('email_weekly_digest', 'email_lifecycle_drip')
      then case when p_value #>> '{}' = 'on' then 1 else 0 end
  end;
$$;

-- What to store when it is not known which of two values is newer: the one that
-- shows the runner to fewer people, every zone of both lists, and no health
-- value where the runner has removed it. SQL null for any other setting. JSON
-- null is a removed value.
create or replace function private.settings_narrower(p_key text, p_held jsonb, p_new jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case
    when private.settings_reach(p_key, p_new) is not null
      then case when private.settings_reach(p_key, p_new) <= private.settings_reach(p_key, p_held)
                then p_new else p_held end
    when p_key = 'privacy_zones' and jsonb_typeof(p_held) = 'array'
      then p_held || coalesce(
        (select jsonb_agg(z.value order by z.ordinality)
           from jsonb_array_elements(case when jsonb_typeof(p_new) = 'array' then p_new else '[]'::jsonb end)
                with ordinality z
          where not exists (select 1 from jsonb_array_elements(p_held) h where h.value = z.value)),
        '[]'::jsonb)
    when p_key = 'privacy_zones' then p_new
    when p_key = any (private.health_consent_pref_keys()) and jsonb_typeof(p_held) = 'null'
      then p_held
  end;
$$;

-- What makes two zones the same one: the place and the radius it covers, where
-- a radius under 100 m, or none, covers 100 (20271226001374).
create or replace function private.privacy_zone_key(p_zone jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_zone -> 'lat') = 'number' and jsonb_typeof(p_zone -> 'lng') = 'number'
    then jsonb_build_array(p_zone -> 'lat', p_zone -> 'lng',
      case when jsonb_typeof(p_zone -> 'radius_m') = 'number'
           then greatest((p_zone ->> 'radius_m')::numeric, 100) else 100 end)
    else p_zone end;
$$;

-- `p_held` with what was done to get from `p_from` to `p_next`: the zones only
-- `p_from` has go, and the ones only `p_next` has are added.
create or replace function private.privacy_zones_changed(p_held jsonb, p_from jsonb, p_next jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  with
  zones as (
    select l.part, z.value as zone, z.ordinality as place, private.privacy_zone_key(z.value) as key
      from (values (1, p_held), (2, p_next), (3, p_from)) l(part, list),
           jsonb_array_elements(case when jsonb_typeof(l.list) = 'array' then l.list else '[]'::jsonb end)
             with ordinality z
  ), kept as (
    select distinct on (z.key) z.zone, z.part, z.place
      from zones z
     where (z.part = 1 and (not exists (select 1 from zones f where f.part = 3 and f.key = z.key)
                            or exists (select 1 from zones n where n.part = 2 and n.key = z.key)))
        or (z.part = 2 and not exists (select 1 from zones f where f.part = 3 and f.key = z.key))
     order by z.key, z.part, z.place
  )
  select coalesce(jsonb_agg(zone order by part, place), '[]'::jsonb) from kept;
$$;

create or replace function private.stamp_settings_times()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bag text := case when tg_table_name = 'user_device_settings'
                     then 'device:' || (to_jsonb(coalesce(new, old)) ->> 'device_id')
                     else 'universal' end;
  v_keys text[];
  v_at bigint := private.settings_clock_us();
begin
  if tg_op = 'DELETE' then
    delete from private.settings_change_times t where t.user_id = old.user_id and t.bag = v_bag;
    return null;
  end if;
  v_keys := private.settings_changed_keys(
    case when tg_op = 'UPDATE' then old.prefs end, new.prefs);
  if cardinality(v_keys) > 0 then
    insert into private.settings_change_times as t (user_id, bag, times)
    values (new.user_id, v_bag, private.settings_times_with('{}'::jsonb, v_keys, v_at))
    on conflict (user_id, bag) do update
      set times = private.settings_times_with(t.times, v_keys, v_at);
  end if;
  return null;
end;
$$;

create trigger user_settings_stamp_times
  after insert or update of prefs or delete on public.user_settings
  for each row execute function private.stamp_settings_times();

create trigger user_device_settings_stamp_times
  after insert or update of prefs or delete on public.user_device_settings
  for each row execute function private.stamp_settings_times();

create or replace function private.settings_times_on_consent_withdrawal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_at bigint;
begin
  perform 1 from public.user_settings s where s.user_id = new.id for update;
  v_at := private.settings_clock_us();
  insert into private.settings_change_times as t (user_id, bag, times)
  values (new.id, 'universal',
          private.settings_times_with('{}'::jsonb, private.health_consent_pref_keys(), v_at))
  on conflict (user_id, bag) do update
    set times = private.settings_times_with(t.times, private.health_consent_pref_keys(), v_at);
  return null;
end;
$$;

create trigger user_profiles_settings_times_on_withdrawal
  after update of health_data_consent_at on public.user_profiles
  for each row when (old.health_data_consent_at is not null and new.health_data_consent_at is null)
  execute function private.settings_times_on_consent_withdrawal();

-- One change to one bag, `p_device_id` null for the universal one. `p_made_us`
-- null means now. Returns {prefs, not_applied, line_n}: the bag as it stands afterwards,
-- and the keys of the change that do not hold what it asked for.
create or replace function private.merge_settings_in_order(
  p_user_id uuid,
  p_device_id text,
  p_changes jsonb,
  p_change_id text,
  p_made_us bigint,
  p_certain boolean,
  p_line text,
  p_n bigint,
  p_platform text,
  p_label text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_bag text := coalesce('device:' || p_device_id, 'universal');
  v_prefs jsonb;
  v_new jsonb;
  v_times jsonb;
  v_now bigint;
  v_at bigint;
  v_certain boolean;
  v_key text;
  v_value jsonb;
  v_held jsonb;
  v_last jsonb;
  v_narrower jsonb;
  v_id text;
  v_goal jsonb;
  v_goals jsonb;
  v_applied boolean;
  v_keys text[] := '{}';
  v_not text[] := '{}';
  v_claim jsonb;
  v_before jsonb;
  v_answered boolean;
  v_own integer;
  v_over jsonb := '{}';
  v_from jsonb := p_changes -> 'privacy_zones_from';
  v_since bigint;
  v_wins boolean;
begin
  -- The row first, then its lock: every writer of the bag queues on it, and the
  -- times are read only once it is held.
  if p_device_id is null then
    insert into public.user_settings (user_id) values (p_user_id) on conflict (user_id) do nothing;
    select s.prefs into v_prefs from public.user_settings s where s.user_id = p_user_id for update;
  else
    insert into public.user_device_settings (user_id, device_id, platform, label)
    values (p_user_id, p_device_id, p_platform, p_label)
    on conflict (user_id, device_id) do nothing;
    select s.prefs into v_prefs from public.user_device_settings s
     where s.user_id = p_user_id and s.device_id = p_device_id for update;
  end if;
  v_prefs := private.json_object_or_empty(v_prefs);
  v_new := v_prefs;
  select t.times into v_times from private.settings_change_times t
   where t.user_id = p_user_id and t.bag = v_bag;
  v_times := coalesce(v_times, '{}'::jsonb);
  v_now := private.settings_clock_us();
  v_at := greatest(least(coalesce(p_made_us, v_now), v_now), 0);
  v_certain := coalesce(p_certain, false) and coalesce(p_made_us <= v_now + 30000000, true);

  v_answered := coalesce(v_times ? ('answered/' || p_change_id), false);

  for v_key, v_value in select e.key, e.value from jsonb_each(p_changes) e loop
    continue when (v_key = 'new_weekly_goal' and p_device_id is null) or v_key = 'privacy_zones_from';
    v_last := v_times -> v_key;
    v_held := coalesce(v_new -> v_key, 'null'::jsonb);

    -- 1 when the key's last change was an earlier one of this device, 0 when it
    -- was this one, -1 a later one, null when it was not this device's.
    v_own := case when v_last ->> 1 = p_line then sign(p_n - (v_last ->> 2)::bigint) end;
    v_since := coalesce((v_last ->> 4)::bigint, (v_last ->> 0)::bigint, 0);

    if v_key = 'privacy_zones' and p_device_id is null and jsonb_typeof(v_from) = 'array'
       and jsonb_typeof(v_value) in ('array', 'null') then
      v_narrower := private.privacy_zones_changed(v_held, v_from, v_value);
      if v_narrower is distinct from private.privacy_zones_changed(v_held, null, null) then
        if v_answered then
          v_not := v_not || v_key;
        else
          v_keys := v_keys || v_key;
          v_over := v_over || jsonb_build_object(v_key, jsonb_build_array(v_last -> 0,
            case when not v_certain or v_last ->> 4 is not null then v_since end));
          v_new := v_new || jsonb_build_object(v_key, v_narrower);
        end if;
      end if;
      continue;
    end if;

    -- The same change again: whatever the key holds by now stands.
    if v_answered or (v_own = 0 and v_last ->> 3 is not null) then
      if v_key = 'run_goals' and p_device_id is null and jsonb_typeof(v_value) = 'object' then
        v_goals := private.json_object_or_empty(v_held);
        if exists (select 1 from jsonb_each(v_value) e
                    where coalesce(v_goals -> e.key, 'null'::jsonb) is distinct from e.value) then
          v_not := v_not || v_key;
        end if;
      elsif v_held is distinct from v_value then
        v_not := v_not || v_key;
      end if;
      continue;
    end if;

    -- Which of two is newer is not known when this change's own time is a guess,
    -- or when it falls inside the time the last one can have been made in.
    v_wins := private.settings_change_wins(v_last, v_at, p_line, p_n);
    if (not v_certain and (v_last is not null or v_new ? v_key)
        and (v_own is null or (v_own > 0 and v_last ->> 3 is not null)))
       or (v_certain and not v_wins and coalesce(v_own > 0, true)
           and v_last ->> 4 is not null and v_at >= v_since) then
      v_narrower := private.settings_narrower(v_key, v_held, v_value);
      if v_certain and v_narrower is null and jsonb_typeof(v_value) = 'null'
         and v_key = any (private.health_consent_pref_keys()) then
        v_narrower := v_value;
      end if;
      if v_narrower is not null then
        if v_narrower is distinct from v_value then
          v_not := v_not || v_key;
        end if;
        if v_narrower is distinct from v_held then
          v_keys := v_keys || v_key;
          v_over := v_over || jsonb_build_object(v_key, jsonb_build_array(
            coalesce(case when v_own is not null then v_last -> 3 end, v_last -> 0, '0'::jsonb), v_since));
          v_new := case when jsonb_typeof(v_narrower) = 'null' then v_new - v_key
                        else v_new || jsonb_build_object(v_key, v_narrower) end;
        end if;
        continue;
      end if;
    end if;

    if not v_wins then
      if v_held is distinct from v_value then
        v_not := v_not || v_key;
      end if;
      continue;
    end if;

    if v_key = 'run_goals' and p_device_id is null and jsonb_typeof(v_value) = 'object' then
      v_goals := private.json_object_or_empty(v_new -> v_key);
      v_applied := v_value = '{}'::jsonb;
      for v_id, v_goal in select e.key, e.value from jsonb_each(v_value) e loop
        if not private.settings_change_wins(v_times -> ('run_goals/' || v_id), v_at, p_line, p_n) then
          if coalesce(v_goals -> v_id, 'null'::jsonb) is distinct from v_goal
             and not v_key = any (v_not) then
            v_not := v_not || v_key;
          end if;
          continue;
        end if;
        v_applied := true;
        v_keys := v_keys || ('run_goals/' || v_id);
        v_goals := case when jsonb_typeof(v_goal) = 'null' then v_goals - v_id
                        else v_goals || jsonb_build_object(v_id, v_goal) end;
      end loop;
      if v_applied then
        v_new := v_new || jsonb_build_object(v_key, v_goals);
      end if;
      continue;
    end if;

    v_keys := v_keys || v_key;
    if not v_certain then
      v_over := v_over || jsonb_build_object(v_key, jsonb_build_array(null, v_since));
    end if;
    if jsonb_typeof(v_value) <> 'null' then
      v_new := v_new || jsonb_build_object(v_key, v_value);
    elsif v_key = 'run_goals' and p_device_id is null then
      -- A goal changed after this clear was made outlives it.
      select jsonb_object_agg(e.key, e.value) into v_goals
        from jsonb_each(private.json_object_or_empty(v_new -> v_key)) e
       where not private.settings_change_wins(v_times -> ('run_goals/' || e.key), v_at, p_line, p_n);
      v_new := case when v_goals is null then v_new - v_key
                    else v_new || jsonb_build_object(v_key, v_goals) end;
      if v_goals is not null then
        v_not := v_not || v_key;
      end if;
    else
      v_new := v_new - v_key;
    end if;
  end loop;

  v_claim := p_changes -> 'new_weekly_goal';
  if p_device_id is null and private.is_new_weekly_goal(v_claim)
     and not v_answered then
    v_id := v_claim ->> 'id';
    if not private.settings_change_wins(v_times -> 'run_goals', v_at, p_line, p_n)
       or not private.settings_change_wins(v_times -> ('run_goals/' || v_id), v_at, p_line, p_n) then
      v_not := v_not || 'new_weekly_goal'::text;
    else
      v_before := v_new;
      if private.settings_change_wins(v_times -> 'weekly_mileage_goal_m', v_at, p_line, p_n)
         or coalesce(jsonb_typeof(v_new -> 'weekly_mileage_goal_m') = 'number'
                       and (v_new ->> 'weekly_mileage_goal_m')::numeric > 0, false) then
        v_new := private.apply_new_weekly_goal(v_new, v_claim);
      elsif v_claim ->> 'if_taken' is distinct from 'drop' then
        v_new := v_new || jsonb_build_object('run_goals',
          private.json_object_or_empty(v_new -> 'run_goals') || jsonb_build_object(v_id, v_claim -> 'entry'));
      end if;
      v_keys := v_keys || private.settings_changed_keys(v_before, v_new) || ('run_goals/' || v_id);
    end if;
  end if;

  if v_new is distinct from v_prefs then
    if p_device_id is null then
      update public.user_settings s set prefs = v_new, updated_at = now()
       where s.user_id = p_user_id returning s.prefs into v_new;
    else
      update public.user_device_settings s set prefs = v_new, updated_at = now()
       where s.user_id = p_user_id and s.device_id = p_device_id returning s.prefs into v_new;
    end if;
  end if;
  -- Over what the trigger has just recorded for the same keys: a change made
  -- earlier than it arrived keeps its own time.
  v_times := private.settings_times_with(v_times, v_keys, v_at, p_line, p_n, v_over);
  if p_change_id is not null then
    v_times := private.settings_times_with(v_times, array['answered/' || p_change_id], v_now);
  end if;
  if cardinality(v_keys) > 0 or p_change_id is not null then
    insert into private.settings_change_times as t (user_id, bag, times)
    values (p_user_id, v_bag, v_times)
    on conflict (user_id, bag) do update set times = excluded.times;
  end if;
  return jsonb_build_object('prefs', v_new, 'not_applied', to_jsonb(v_not),
    'line_n', (select max((e.value ->> 2)::bigint) from jsonb_each(v_times) e where e.value ->> 1 = p_line));
end;
$$;

create or replace function public.merge_my_settings(p_changes jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'object' then
    raise exception 'merge_my_settings: p_changes must be a JSON object' using errcode = '22023';
  end if;
  return private.merge_settings_in_order(
    auth.uid(), null, p_changes, null, null, true, null, null, null, null) -> 'prefs';
end;
$$;

create or replace function public.merge_my_device_settings(
  p_device_id text,
  p_changes jsonb,
  p_platform text,
  p_label text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'object' then
    raise exception 'merge_my_device_settings: p_changes must be a JSON object' using errcode = '22023';
  end if;
  if p_device_id is null then
    raise exception 'merge_my_device_settings: p_device_id is required' using errcode = '22023';
  end if;
  return private.merge_settings_in_order(
    auth.uid(), p_device_id, p_changes, null, null, true, null, null, p_platform, p_label) -> 'prefs';
end;
$$;

create or replace function public.settings_clock_us()
returns bigint
language sql
volatile
security definer
set search_path = ''
as $$
  select private.settings_clock_us();
$$;

-- Whether a client's idea of this clock can be trusted to order its change.
create or replace function private.settings_clock_agrees(p_made_us bigint, p_sent_us bigint)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select coalesce(p_made_us is not null
    and abs(private.settings_clock_us()::numeric - p_sent_us) <= 30000000, false);
$$;

-- Answers {clock_us, prefs, not_applied, line_n}, or {clock_us} alone when nothing was applied because
-- `p_sent_us` is missing or not close to the clock: the client sends again.
create or replace function public.merge_my_settings_in_order(
  p_changes jsonb,
  p_change_id text,
  p_made_us bigint,
  p_sent_us bigint,
  p_certain boolean default false,
  p_line text default null,
  p_n bigint default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_answer jsonb;
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'object' then
    raise exception 'merge_my_settings_in_order: p_changes must be a JSON object' using errcode = '22023';
  end if;
  if not private.settings_clock_agrees(p_made_us, p_sent_us) then
    return jsonb_build_object('clock_us', private.settings_clock_us());
  end if;
  v_answer := private.merge_settings_in_order(
    auth.uid(), null, p_changes, left(p_change_id, 100), p_made_us, p_certain,
    left(p_line, 100), p_n, null, null);
  return v_answer || jsonb_build_object('clock_us', private.settings_clock_us());
end;
$$;

create or replace function public.merge_my_device_settings_in_order(
  p_device_id text,
  p_changes jsonb,
  p_platform text,
  p_change_id text,
  p_made_us bigint,
  p_sent_us bigint,
  p_label text default null,
  p_certain boolean default false,
  p_line text default null,
  p_n bigint default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_answer jsonb;
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'object' then
    raise exception 'merge_my_device_settings_in_order: p_changes must be a JSON object' using errcode = '22023';
  end if;
  if p_device_id is null then
    raise exception 'merge_my_device_settings_in_order: p_device_id is required' using errcode = '22023';
  end if;
  if not private.settings_clock_agrees(p_made_us, p_sent_us) then
    return jsonb_build_object('clock_us', private.settings_clock_us());
  end if;
  v_answer := private.merge_settings_in_order(
    auth.uid(), p_device_id, p_changes, left(p_change_id, 100), p_made_us, p_certain,
    left(p_line, 100), p_n, p_platform, p_label);
  return v_answer || jsonb_build_object('clock_us', private.settings_clock_us());
end;
$$;

revoke execute on function private.settings_clock_us() from public, anon, authenticated;
revoke execute on function private.json_object_or_empty(jsonb) from public, anon, authenticated;
revoke execute on function private.settings_changed_keys(jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.settings_times_with(jsonb, text[], bigint, text, bigint, jsonb) from public, anon, authenticated;
revoke execute on function private.settings_change_wins(jsonb, bigint, text, bigint) from public, anon, authenticated;
revoke execute on function private.settings_reach(text, jsonb) from public, anon, authenticated;
revoke execute on function private.settings_narrower(text, jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.privacy_zone_key(jsonb) from public, anon, authenticated;
revoke execute on function private.privacy_zones_changed(jsonb, jsonb, jsonb) from public, anon, authenticated;
revoke execute on function private.stamp_settings_times() from public, anon, authenticated;
revoke execute on function private.settings_times_on_consent_withdrawal() from public, anon, authenticated;
revoke execute on function private.settings_clock_agrees(bigint, bigint) from public, anon, authenticated;
revoke execute on function private.merge_settings_in_order(uuid, text, jsonb, text, bigint, boolean, text, bigint, text, text) from public, anon, authenticated;

revoke execute on function public.settings_clock_us() from public, anon;
revoke execute on function public.merge_my_settings(jsonb) from public, anon;
revoke execute on function public.merge_my_device_settings(text, jsonb, text, text) from public, anon;
revoke execute on function public.merge_my_settings_in_order(jsonb, text, bigint, bigint, boolean, text, bigint) from public, anon;
revoke execute on function public.merge_my_device_settings_in_order(text, jsonb, text, text, bigint, bigint, text, boolean, text, bigint) from public, anon;
grant execute on function public.settings_clock_us() to authenticated;
grant execute on function public.merge_my_settings(jsonb) to authenticated;
grant execute on function public.merge_my_device_settings(text, jsonb, text, text) to authenticated;
grant execute on function public.merge_my_settings_in_order(jsonb, text, bigint, bigint, boolean, text, bigint) to authenticated;
grant execute on function public.merge_my_device_settings_in_order(text, jsonb, text, text, bigint, bigint, text, boolean, text, bigint) to authenticated;
