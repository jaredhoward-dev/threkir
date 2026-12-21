-- Water intake lives on the account (issue #1672 B8, decisions § 3121).
--
-- The water tracker kept each day's count in the browser's localStorage and
-- in the phone's SharedPreferences, so the other device, the export and the
-- Claude connector never saw it.
--
--   * public.water_intake: one row per runner per local calendar day, the
--     millilitres drunk. Owner-only select; no client writes the table
--     directly.
--   * public.adjust_water_intake(day, delta, request id): a tap sends +250 or
--     -250, not a total, so a device holding an old count cannot overwrite a
--     newer one; the server adds, never below 0 and never above 20 L. The
--     request id lets a tap be sent again after a lost reply: the second call
--     adds nothing and answers the day's current total.
--   * private.water_intake_requests: the request ids already counted, for 90
--     days. A client drops a waiting tap after 60 days, so an id outlives
--     every tap that could still be sent with it.
--   * public.import_device_water(days): moves a device's own counts across
--     once. A day the account has no row for takes the device's count; a day
--     it already holds keeps the larger of the two, because the same glasses
--     are often tapped on two devices and a sum would count them twice. An
--     entry that is not a real day or a number is skipped, never raised: one
--     bad key would otherwise lose the rest.
--   * public.mcp_water_intake(day): the connector's read, behind the food log
--     flag and health-data consent like the rest of the nutrition tools.
--
-- Health data: the health-data notice names hydration amounts with macro
-- targets under nutrition data and says only the food log needs consent, so
-- storing water is not consent-gated (as nutrition targets are not). The
-- connector still reads it only where it reads the food log.
--
-- Lock: two new tables and new functions; nothing populated is touched
-- (migration_locks.md).

create table public.water_intake (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  ml integer not null check (ml between 0 and 20000),
  updated_at timestamptz not null default now(),
  primary key (user_id, day)
);

comment on table public.water_intake is
  'Water drunk per runner per local calendar day (ml). Written only through adjust_water_intake and import_device_water. Kept until the account is deleted.';

alter table public.water_intake enable row level security;

create policy "water_intake owner read"
  on public.water_intake
  for select
  to authenticated
  using (user_id = (select auth.uid()));

revoke all on public.water_intake from public, anon, authenticated;
grant select on public.water_intake to authenticated;
grant all on public.water_intake to service_role;

create table private.water_intake_requests (
  user_id uuid not null references auth.users (id) on delete cascade,
  request_id text not null check (request_id ~ '^[A-Za-z0-9_-]{8,64}$'),
  day date not null,
  delta_ml integer not null,
  created_at timestamptz not null default now(),
  primary key (user_id, request_id)
);

create index water_intake_requests_created_at on private.water_intake_requests (created_at);

comment on table private.water_intake_requests is
  'The request ids adjust_water_intake has counted, so a tap sent again after a lost reply is not counted twice. Purged 90 days after created_at (purge_stale_water_intake_requests).';

alter table private.water_intake_requests enable row level security;
revoke all on private.water_intake_requests from public, anon, authenticated;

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
        updated_at = now()
  returning w.ml into v_ml;
  return v_ml;
end;
$$;

revoke execute on function public.adjust_water_intake(date, integer, text) from public, anon;
grant execute on function public.adjust_water_intake(date, integer, text) to authenticated, service_role;

create or replace function private.purge_stale_water_intake_requests()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from private.water_intake_requests q where q.created_at < now() - interval '90 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_stale_water_intake_requests() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-stale-water-intake-requests',
  '39 4 * * *',
  $$select private.purge_stale_water_intake_requests()$$
);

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
      set ml = greatest(w.ml, excluded.ml),
          updated_at = case when excluded.ml > w.ml then now() else w.updated_at end
    returning 1
  )
  select count(*)::integer into v_count from upserted;
  return v_count;
end;
$$;

revoke execute on function public.import_device_water(jsonb) from public, anon;
grant execute on function public.import_device_water(jsonb) to authenticated, service_role;

create or replace function public.mcp_water_intake(p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() or not private.mcp_food_log_enabled()
     or not private.health_data_consented(v_uid) then
    return null;
  end if;
  if p_day is null then
    raise exception 'a day is needed' using errcode = 'MCPV1';
  end if;
  return jsonb_build_object(
    'date', p_day,
    'drunk_ml', (select w.ml from public.water_intake w where w.user_id = v_uid and w.day = p_day)
  );
end;
$$;

revoke execute on function public.mcp_water_intake(date) from public, anon, authenticated;
grant execute on function public.mcp_water_intake(date) to mcp_connector, service_role;
