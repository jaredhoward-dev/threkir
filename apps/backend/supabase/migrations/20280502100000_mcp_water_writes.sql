-- A connected app adds water the runner says they drank, corrects what it
-- added, and, at the edit level, sets a day's total (issue #1684 P5.6,
-- decisions § 3227). Behind `mcp_water_write` and page 3's `water_write`, both
-- from 20280429090000; off.
--
--   * water_intake.app_ml: how much of the day's `ml` connected apps added. The
--     day stays one number, and the runner's taps stay changes to it. A tap that
--     takes water off takes the runner's own first, then the apps'. So an app
--     taking back 500 ml never takes more than is still there of what apps
--     added, and the total comes out the same whether a phone's waiting taps
--     arrive before or after.
--   * adjust_water_intake keeps app_ml within the new total. import_device_water
--     compared a phone's old count with the whole day and kept the larger, which
--     swallowed what an app had added; it now compares it with the runner's own
--     part and adds the apps' part on top.
--   * water_app_additions: one row per addition, so a repeat adds nothing and an
--     app can correct only its own. It is in public only because the data export
--     reads it as service_role; no client role holds a grant. Kept 30 days, the
--     time an app may correct in, and erased when health-data consent is
--     withdrawn. The day's total stays then, as every other water count does
--     (§ 3121).
--   * The day's total is in a reply only where mcp_water_intake answers it.
--
-- Errors carry the other connector writes' SQLSTATEs: MCPV1 refused as asked,
-- MCPN1 not this app's, MCPL1 a daily limit, MCPF1 not allowed.
--
-- Lock: a column with a constant default, its CHECK added NOT VALID and
-- validated in the next file, a new table, functions (migration_locks.md).

alter table public.water_intake add column app_ml integer not null default 0;
alter table public.water_intake
  add constraint water_intake_app_ml_check check (app_ml between 0 and ml) not valid;

comment on column public.water_intake.app_ml is
  'How much of ml connected apps added and the runner has not taken off since.';

create table public.water_app_additions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id text not null,
  request_id text not null
    constraint water_app_additions_request_id_check check (request_id ~ '^[A-Za-z0-9_-]{8,64}$'),
  day date not null,
  -- What the request asked for, which a repeat must match.
  requested_ml integer not null
    constraint water_app_additions_requested_ml_check check (requested_ml between 1 and 5000),
  -- What it stands at now; 0 once taken back.
  ml integer not null
    constraint water_app_additions_ml_check check (ml between 0 and 5000),
  created_at timestamptz not null default now(),
  unique (user_id, client_id, request_id)
);

create index water_app_additions_created_at on public.water_app_additions (created_at);

comment on table public.water_app_additions is
  'Water connected apps added, for 30 days, so a repeat adds nothing and an app corrects only its own. No client grants; written only by mcp_add_water and mcp_correct_added_water (decisions § 3227).';

alter table public.water_app_additions enable row level security;
revoke all on public.water_app_additions from public, anon, authenticated;
grant all on public.water_app_additions to service_role;

create or replace function private.purge_stale_water_app_additions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.water_app_additions a where a.created_at < now() - interval '30 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_stale_water_app_additions() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-stale-water-app-additions',
  '41 4 * * *',
  $$select private.purge_stale_water_app_additions()$$
);

create or replace function private.water_app_additions_forget_on_withdrawal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.water_app_additions a where a.user_id = new.id;
  return new;
end;
$$;

revoke execute on function private.water_app_additions_forget_on_withdrawal() from public, anon, authenticated;

create trigger water_app_additions_forget_on_withdrawal
  after update of health_data_consent_at on public.user_profiles
  for each row when (old.health_data_consent_at is not null and new.health_data_consent_at is null)
  execute function private.water_app_additions_forget_on_withdrawal();

-- ─────────────────────────── The runner's own writes ───────────────────────────

-- From 20280318100000_water_intake.sql, plus app_ml.
create or replace function public.adjust_water_intake(p_day date, p_delta_ml integer, p_request_id text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_ml integer;
begin
  if v_uid is null then
    raise exception 'adjust_water_intake: not signed in' using errcode = 'insufficient_privilege';
  end if;
  if p_day is null or p_delta_ml is null or p_delta_ml not between -20000 and 20000 then
    raise exception 'adjust_water_intake: a day and a change of at most 20000 ml are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  if p_day < date '2000-01-01' or p_day > current_date + 2 then
    raise exception 'adjust_water_intake: the day is out of range' using errcode = 'invalid_parameter_value';
  end if;
  if coalesce(p_request_id, '') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'adjust_water_intake: the request id must be 8 to 64 letters, digits, - or _'
      using errcode = 'invalid_parameter_value';
  end if;

  -- The primary key decides: a second call with the same id waits here for the
  -- first to commit, then inserts nothing.
  insert into private.water_intake_requests (user_id, request_id, day, delta_ml)
  values (v_uid, p_request_id, p_day, p_delta_ml)
  on conflict (user_id, request_id) do nothing;
  if not found then
    if not exists (
      select 1 from private.water_intake_requests q
       where q.user_id = v_uid and q.request_id = p_request_id
         and q.day = p_day and q.delta_ml = p_delta_ml
    ) then
      raise exception 'adjust_water_intake: this request id was used for another day or change'
        using errcode = 'invalid_parameter_value';
    end if;
    select w.ml into v_ml from public.water_intake w where w.user_id = v_uid and w.day = p_day;
    return coalesce(v_ml, 0);
  end if;

  insert into public.water_intake as w (user_id, day, ml)
  values (v_uid, p_day, least(20000, greatest(0, p_delta_ml)))
  on conflict (user_id, day) do update
    set ml = least(20000, greatest(0, w.ml + p_delta_ml)),
        app_ml = least(w.app_ml, greatest(0, w.ml + p_delta_ml)),
        updated_at = now()
  returning w.ml into v_ml;
  return v_ml;
end;
$$;

-- From 20280318100000_water_intake.sql: the larger count is now of the runner's
-- own part of the day.
create or replace function public.import_device_water(p_days jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_count integer;
begin
  if v_uid is null then
    raise exception 'import_device_water: not signed in' using errcode = 'insufficient_privilege';
  end if;
  if p_days is null or jsonb_typeof(p_days) <> 'object' then
    raise exception 'import_device_water: an object of day to ml is needed' using errcode = 'invalid_parameter_value';
  end if;
  if (select count(*) from jsonb_object_keys(p_days)) > 1000 then
    raise exception 'import_device_water: at most 1000 days at once' using errcode = 'invalid_parameter_value';
  end if;

  with given as (
    -- CASE keeps each cast behind its check: a filter alone may be
    -- evaluated after a qual pushed down from the next step.
    select case when e.key ~ '^\d{4}-\d{2}-\d{2}$' and pg_input_is_valid(e.key, 'date') then e.key::date end as day,
           case when jsonb_typeof(e.value) = 'number'
                then least(20000, greatest(0, round((e.value #>> '{}')::numeric)))::integer end as ml
      from jsonb_each(p_days) e
  ), kept as (
    select g.day, g.ml from given g
     where g.day is not null and g.ml > 0 and g.day between date '2000-01-01' and current_date + 2
  ), upserted as (
    insert into public.water_intake as w (user_id, day, ml)
    select v_uid, k.day, k.ml from kept k
    on conflict (user_id, day) do update
      set ml = least(20000, greatest(w.ml, excluded.ml + w.app_ml)),
          updated_at = case when excluded.ml + w.app_ml > w.ml then now() else w.updated_at end
    returning 1
  )
  select count(*)::integer into v_count from upserted;
  return v_count;
end;
$$;

-- ─────────────────────────── The connected app ───────────────────────────

create or replace function private.mcp_water_write_gate()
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
  if not private.mcp_water_write_enabled() then
    raise exception 'Adding water from a connected app is not switched on.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('water_write');
  -- A consent withdrawal updates this row, so what it erases cannot be written
  -- again by a call it overtook.
  perform 1 from public.user_profiles p where p.id = v_uid for share;
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to add water from a connected app.'
      using errcode = 'MCPF1';
  end if;
  -- One water write of a runner's apps at a time, so two cannot both fit under
  -- the day's limit.
  perform pg_advisory_xact_lock(hashtextextended('mcp_water:' || v_uid, 0));
  return v_uid;
end;
$$;

revoke execute on function private.mcp_water_write_gate() from public, anon, authenticated;

create or replace function private.mcp_water_ml(p_amount numeric, p_unit text)
returns integer
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_ml numeric := p_amount * case p_unit when 'fl_oz' then 29.5735295625 else 1 end;
begin
  if p_unit is null or p_unit not in ('ml', 'fl_oz') then
    raise exception 'unit must be ml or fl_oz.' using errcode = 'MCPV1';
  end if;
  -- NaN and infinity are numerics too, and both sort above the bound.
  if v_ml is null or v_ml < 0 or v_ml > 20000 then
    raise exception 'amount must be a number from 0 up, and no more than 20 litres.' using errcode = 'MCPV1';
  end if;
  return round(v_ml)::integer;
end;
$$;

revoke execute on function private.mcp_water_ml(numeric, text) from public, anon, authenticated;

-- The day a call is about, on the runner's calendar: today when none is named,
-- else at most 30 days back and never ahead. With no usable time zone set, only
-- the runner can say which day it is, so one has to be named, and any day that
-- has begun somewhere is taken.
create or replace function private.mcp_water_day(p_user_id uuid, p_day date)
returns date
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_zone text;
  v_today date;
begin
  select s.prefs ->> 'time_zone' into v_zone from public.user_settings s where s.user_id = p_user_id;
  begin
    v_today := (now() at time zone v_zone)::date;
  exception when invalid_parameter_value then
    v_today := null;
  end;
  if v_today is null then
    if p_day is null then
      raise exception 'Threkir does not know the runner''s time zone, so send the date they mean.' using errcode = 'MCPV1';
    end if;
    v_today := (now() at time zone interval '14 hours')::date;
  end if;
  if p_day > v_today then
    raise exception 'That day has not started yet for the runner.' using errcode = 'MCPV1';
  end if;
  if p_day < v_today - 30 then
    raise exception 'A connected app can change water at most 30 days back; the runner can change older days in Threkir.'
      using errcode = 'MCPV1';
  end if;
  return coalesce(p_day, v_today);
end;
$$;

revoke execute on function private.mcp_water_day(uuid, date) from public, anon, authenticated;

create or replace function private.mcp_water_addition_reply(p_addition public.water_app_additions)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'addition_id', p_addition.id,
    'date', p_addition.day,
    'added_ml', p_addition.ml,
    'day_total_ml', public.mcp_water_intake(p_addition.day) -> 'drunk_ml');
$$;

revoke execute on function private.mcp_water_addition_reply(public.water_app_additions) from public, anon, authenticated;

-- What a runner's apps have added to a day may not pass this, whichever app.
create or replace function private.mcp_water_check_day_limit(p_user_id uuid, p_day date)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if (select sum(a.ml) from public.water_app_additions a where a.user_id = p_user_id and a.day = p_day) > 10000 then
    raise exception 'Connected apps can add at most 10 litres to one day. The runner can add more in Threkir.'
      using errcode = 'MCPL1';
  end if;
end;
$$;

revoke execute on function private.mcp_water_check_day_limit(uuid, date) from public, anon, authenticated;

create or replace function private.mcp_water_put_on(p_user_id uuid, p_day date, p_ml integer)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  insert into public.water_intake as w (user_id, day, ml, app_ml)
  values (p_user_id, p_day, p_ml, p_ml)
  on conflict (user_id, day) do update
    set ml = w.ml + p_ml, app_ml = w.app_ml + p_ml, updated_at = now()
    where w.ml + p_ml <= 20000;
  if not found then
    raise exception 'That would put more than 20 litres on the day, the most Threkir keeps. Check the amount with the runner.'
      using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.mcp_water_put_on(uuid, date, integer) from public, anon, authenticated;

create or replace function public.mcp_add_water(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_additions_a_day constant integer := 50;
  v_uid uuid := private.mcp_water_write_gate();
  v_client text := coalesce(private.request_client_id(), '');
  v_request text;
  v_ml integer;
  v_day date;
  v_row public.water_app_additions;
  v_allowed boolean;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'the payload must be an object' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_object_keys(payload) k where k not in ('request_id', 'amount', 'unit', 'date')) then
    raise exception 'Water takes only request_id, amount, unit and date.' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  if jsonb_typeof(payload -> 'request_id') is distinct from 'string' or v_request !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID: a new one for each drink, and the same one only to retry this call.'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'amount') is distinct from 'number' then
    raise exception 'amount must be a number.' using errcode = 'MCPV1';
  end if;
  v_ml := private.mcp_water_ml((payload ->> 'amount')::numeric, payload ->> 'unit');
  if v_ml not between 1 and 5000 then
    raise exception 'One call adds more than 0 and at most 5 litres (5000 ml, about 169 fl oz).' using errcode = 'MCPV1';
  end if;
  if payload ->> 'date' is not null then
    if (payload ->> 'date') !~ '^\d{4}-\d{2}-\d{2}$' or not pg_input_is_valid(payload ->> 'date', 'date') then
      raise exception 'date must be a real day, YYYY-MM-DD.' using errcode = 'MCPV1';
    end if;
    v_day := (payload ->> 'date')::date;
  end if;

  -- Before the day is worked out: a retry after midnight is still the first call.
  select * into v_row from public.water_app_additions a
   where a.user_id = v_uid and a.client_id = v_client and a.request_id = v_request;
  if found then
    if v_row.requested_ml <> v_ml or v_row.day <> coalesce(v_day, v_row.day) then
      raise exception 'This request_id already added a different amount or day. Send a new request_id to add this as well, or correct the first with correct_added_water.'
        using errcode = 'MCPV1';
    end if;
    return private.mcp_water_addition_reply(v_row) || '{"repeated": true}'::jsonb;
  end if;
  v_day := private.mcp_water_day(v_uid, v_day);

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_water_add_day', c_additions_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can add water at most % times a day; nothing was added. The runner can add it in Threkir.', c_additions_a_day
      using errcode = 'MCPL1';
  end if;

  insert into public.water_app_additions (user_id, client_id, request_id, day, requested_ml, ml)
  values (v_uid, v_client, v_request, v_day, v_ml, v_ml)
  returning * into v_row;
  perform private.mcp_water_check_day_limit(v_uid, v_day);
  perform private.mcp_water_put_on(v_uid, v_day, v_ml);
  return private.mcp_water_addition_reply(v_row) || '{"repeated": false}'::jsonb;
end;
$$;

create or replace function public.mcp_correct_added_water(p_addition_id uuid, p_amount numeric, p_unit text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_water_write_gate();
  v_new integer := private.mcp_water_ml(p_amount, p_unit);
  v_row public.water_app_additions;
  v_was integer;
  v_off integer := 0;
begin
  if v_new > 5000 then
    raise exception 'One addition is at most 5 litres (5000 ml, about 169 fl oz).' using errcode = 'MCPV1';
  end if;
  select * into v_row from public.water_app_additions a
   where a.id = p_addition_id and a.user_id = v_uid
     and a.client_id = coalesce(private.request_client_id(), '')
     and a.created_at >= now() - interval '30 days';
  if not found then
    raise exception 'This app added no water with that id in the last 30 days.' using errcode = 'MCPN1';
  end if;
  v_was := v_row.ml;

  if v_new <> v_was then
    update public.water_app_additions a set ml = v_new where a.id = v_row.id returning * into v_row;
  end if;
  if v_new > v_was then
    perform private.mcp_water_check_day_limit(v_uid, v_row.day);
    perform private.mcp_water_put_on(v_uid, v_row.day, v_new - v_was);
  elsif v_new < v_was then
    -- Locked first: a tap may be landing on the same day.
    select least(w.app_ml, v_was - v_new) into v_off
      from public.water_intake w where w.user_id = v_uid and w.day = v_row.day for update;
    v_off := coalesce(v_off, 0);
    update public.water_intake w
       set ml = w.ml - v_off, app_ml = w.app_ml - v_off, updated_at = now()
     where w.user_id = v_uid and w.day = v_row.day and v_off > 0;
  end if;
  return private.mcp_water_addition_reply(v_row) || jsonb_build_object(
    'previous_ml', v_was,
    'changed', v_new <> v_was,
    -- What the runner had taken off already, so it was not taken off twice.
    'already_taken_off_ml', greatest(0, v_was - v_new) - v_off);
end;
$$;

-- The day's total itself, which is mostly the runner's own taps: the edit level,
-- a yes to this change, and the total as they were shown it, so a tap that
-- landed since is not written over. Taps still waiting on a phone are changes,
-- so they are counted on top when they arrive.
create or replace function public.mcp_set_water_total(
  p_runner_agreed boolean,
  p_day date,
  p_current_ml integer,
  p_amount numeric,
  p_unit text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_water_write_gate();
  v_new integer;
  v_was integer;
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_food_log_enabled() then
    raise exception 'Connected apps cannot see the day''s water, so they cannot change its total.' using errcode = 'MCPF1';
  end if;
  if p_runner_agreed is not true then
    raise exception 'Show the runner the change and ask first; send runner_agreed: true only after they say yes.'
      using errcode = 'MCPV1';
  end if;
  if p_day is null then
    raise exception 'A date is needed.' using errcode = 'MCPV1';
  end if;
  perform private.mcp_water_day(v_uid, p_day);
  v_new := private.mcp_water_ml(p_amount, p_unit);

  select w.ml into v_was from public.water_intake w where w.user_id = v_uid and w.day = p_day for update;
  if v_was is distinct from v_new then
    if v_was is distinct from p_current_ml then
      raise exception 'The day''s water is not the current_ml you sent: it was changed since, or misread. Read it again with get_nutrition_targets and ask the runner.'
        using errcode = 'MCPV1';
    end if;
    -- A tap that created the day since the read above makes this update nothing.
    insert into public.water_intake as w (user_id, day, ml)
    values (v_uid, p_day, v_new)
    on conflict (user_id, day) do update
      set ml = excluded.ml, app_ml = least(w.app_ml, excluded.ml), updated_at = now()
      where w.ml is not distinct from v_was;
    if not found then
      raise exception 'The day''s water changed just now. Read it again with get_nutrition_targets and ask the runner.'
        using errcode = 'MCPV1';
    end if;
  end if;
  return jsonb_build_object('date', p_day, 'previous_ml', v_was, 'day_total_ml', v_new,
                            'changed', v_was is distinct from v_new);
end;
$$;

revoke execute on function public.mcp_add_water(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_correct_added_water(uuid, numeric, text) from public, anon, authenticated;
revoke execute on function public.mcp_set_water_total(boolean, date, integer, numeric, text) from public, anon, authenticated;
grant execute on function public.mcp_add_water(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_correct_added_water(uuid, numeric, text) to mcp_connector, service_role;
grant execute on function public.mcp_set_water_total(boolean, date, integer, numeric, text) to mcp_connector, service_role;
