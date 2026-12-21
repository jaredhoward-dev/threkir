-- What the Claude connector's run tools need and the `mcp_connector` role
-- cannot read for itself (issue #1672, decisions § 3106).
--
-- The connector leaves out runs whose source is healthkit, healthconnect,
-- strava or garmin, and it used to say nothing when it did: a week with an
-- imported marathon in it read as a light week. The role also cannot tell a
-- typed-in run from a recorded one, see a planned workout ticked done by hand,
-- or read the laps of a run, because those facts sit in `runs.metadata` (heart
-- rate lives there too) or in ungranted columns. Each function below answers one
-- question, for auth.uid() only, while the grant's session lives:
--
--   * mcp_hidden_run_counts(from, to): how many of the runner's own activities
--     were left out, per week of theirs. A count and nothing else: no
--     distance, time, type or source.
--   * mcp_personal_records(): the fastest eligible time per distance, and
--     whether a left-out activity beat it. The cache keeps one row a distance,
--     so dropping a row whose run is left out lost the distance altogether.
--   * mcp_hand_entered_runs(ids): which of these runs were typed in.
--   * mcp_run_laps(id): the laps of one run, as distance and time only.
--   * mcp_marked_done_workouts(from, to): planned workouts ticked done with no
--     linked run, which Home counts (web markedDoneTally, decisions § 1813).
--
-- The record rule itself moves out of refresh_personal_records_for_user into
-- private.personal_record_candidates, so the cache and the connector rank the
-- same candidates and cannot drift. The refresher below is its complete live
-- body (20271218000002) with the inline candidates replaced by that call; the
-- candidates are unchanged, so no cached row changes and there is no backfill.
--
-- Lock: functions and grants only; no table is touched
-- (docs/backend/migration_locks.md).

-- ─────────────────────────── The record rule ───────────────────────────

-- Invoker rights: only the two definer functions below call it.
create or replace function private.personal_record_candidates(p_user_id uuid)
returns table (run_id uuid, time_s integer, source text, achieved_at timestamptz, distance text)
language sql
stable
set search_path = public
as $$
  select c.run_id, c.time_s, c.source, c.achieved_at, c.distance
  from (
  -- Whole-run candidates, widened brackets, DNFs excluded.
  select
    id as run_id,
    duration_s as time_s,
    source,
    started_at as achieved_at,
    case
      when distance_m between 1559  and 1659   then '1_mile'
      when distance_m between 4900  and 5100   then '5k'
      when distance_m between 7840  and 8160   then '8k'
      when distance_m between 9800  and 10200  then '10k'
      when distance_m between 11760 and 12240  then '12k'
      when distance_m between 20675 and 21519  then 'half_marathon'
      when distance_m between 41351 and 43039  then 'marathon'
    end as distance
  from runs
  where user_id = p_user_id
    -- 'parkrun' (certified weekly 5K) + 'race' (chip-timed official results,
    -- the most authoritative source) are valid runs.source values (#378).
    and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
    -- Run family only: a bicycle covers a PR bracket at speeds no runner
    -- reaches. Mirrors the client's `isRunFamily` in recap.ts.
    and activity_type <> 'cycle'
    and distance_m is not null
    and duration_s is not null
    and duration_s > 0
    and private.run_duration_in_bound(duration_s)
    and is_dnf = false

  union all

  -- Embedded-best 5k from the promoted fastest_5k_s column.
  select
    id as run_id, fastest_5k_s, source,
    started_at as achieved_at, '5k' as distance
  from runs
  where user_id = p_user_id
    and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
    and activity_type <> 'cycle'
    and fastest_5k_s is not null
    and fastest_5k_s > 0
    and is_dnf = false

  union all

  select
    id as run_id, fastest_10k_s, source,
    started_at as achieved_at, '10k' as distance
  from runs
  where user_id = p_user_id
    and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
    and activity_type <> 'cycle'
    and fastest_10k_s is not null
    and fastest_10k_s > 0
    and is_dnf = false

  union all

  select
    id as run_id, fastest_half_marathon_s, source,
    started_at as achieved_at, 'half_marathon' as distance
  from runs
  where user_id = p_user_id
    and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
    and activity_type <> 'cycle'
    and fastest_half_marathon_s is not null
    and fastest_half_marathon_s > 0
    and is_dnf = false

  union all

  select
    id as run_id, fastest_marathon_s, source,
    started_at as achieved_at, 'marathon' as distance
  from runs
  where user_id = p_user_id
    and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
    and activity_type <> 'cycle'
    and fastest_marathon_s is not null
    and fastest_marathon_s > 0
    and is_dnf = false
  ) c
  where c.distance is not null;
$$;

revoke execute on function private.personal_record_candidates(uuid) from public, anon, authenticated;

-- ─────────────────────────── The cache refresher ───────────────────────────

CREATE OR REPLACE FUNCTION public.refresh_personal_records_for_user(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'),
    ''
  );
  v_before jsonb;
begin
  if v_role <> 'service_role' and v_role <> '' then
    if auth.uid() is null or auth.uid() is distinct from p_user_id then
      raise exception 'refresh_personal_records_for_user: not authorized'
        using errcode = '42501';
    end if;
  end if;

  perform pg_advisory_xact_lock(
    hashtext('personal_records:' || p_user_id::text)
  );

  select coalesce(jsonb_object_agg(distance, best_time_s), '{}'::jsonb)
    into v_before
    from personal_records
   where user_id = p_user_id;

  delete from personal_records where user_id = p_user_id;

  insert into personal_records (user_id, distance, best_time_s, run_id, achieved_at)
  select
    p_user_id, distance, duration_s, run_id, achieved_at
  from (
    select
      run_id, time_s as duration_s, achieved_at, distance,
      row_number() over (
        partition by distance
        order by time_s asc, achieved_at asc, run_id asc
      ) as rn
    from private.personal_record_candidates(p_user_id)
  ) ranked
  where rn = 1;

  perform private.record_personal_record_improvements(p_user_id, v_before);
end;
$function$;

-- ─────────────────────────── Connector reads ───────────────────────────

-- EXCLUDED_RUN_SOURCES in functions/mcp/lib.ts; lib.test.ts fails when the two
-- lists differ.
create or replace function private.mcp_source_hidden(p_source text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_source in ('healthkit', 'healthconnect', 'strava', 'garmin');
$$;

revoke execute on function private.mcp_source_hidden(text) from public, anon, authenticated;

-- Days are the runner's own and both bounds are included; a week with nothing
-- left out has no row. At most 200 days, past the longest window a tool asks
-- for (26 weeks).
create or replace function public.mcp_hidden_run_counts(p_from date, p_to date)
returns table (week_start date, hidden_count integer)
language sql
stable
security definer
set search_path = ''
as $$
  with prefs as (
    select (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = auth.uid()) as tz,
           coalesce((select s.prefs ->> 'week_start_day' from public.user_settings s where s.user_id = auth.uid()), 'monday')
             = 'sunday' as sunday
  ),
  hidden as (
    select private.athlete_local_date(p.tz, r.started_at) as day, p.sunday
      from public.runs r
     cross join prefs p
     where r.user_id = auth.uid()
       and (select private.mcp_session_live())
       and private.mcp_source_hidden(r.source)
       -- A day either side covers every zone's offset from UTC.
       and r.started_at >= ((greatest(p_from, p_to - 200) - 1)::timestamp at time zone 'UTC')
       and r.started_at < ((p_to + 2)::timestamp at time zone 'UTC')
  )
  select h.day - case when h.sunday then extract(dow from h.day)::integer
                      else extract(isodow from h.day)::integer - 1 end,
         count(*)::integer
    from hidden h
   where h.day between greatest(p_from, p_to - 200) and p_to
   group by 1
   order by 1;
$$;

revoke execute on function public.mcp_hidden_run_counts(date, date) from public, anon, authenticated;
grant execute on function public.mcp_hidden_run_counts(date, date) to mcp_connector, service_role;

create or replace function private.mcp_run_entered_by_hand(p_metadata jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_metadata ->> 'manual_entry' = 'true', false)
      or coalesce(p_metadata ->> 'import_provenance' = 'manual', false);
$$;

revoke execute on function private.mcp_run_entered_by_hand(jsonb) from public, anon, authenticated;

-- One row per distance the runner has any record at. `best_time_s` is null
-- when every run at that distance is left out; `faster_hidden` says a left-out
-- activity holds a faster time, and not which or how much faster.
create or replace function public.mcp_personal_records()
returns table (
  distance text,
  best_time_s integer,
  achieved_at timestamptz,
  entered_by_hand boolean,
  faster_hidden boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  with candidates as (
    select c.*, private.mcp_source_hidden(c.source) as hidden
      from private.personal_record_candidates(auth.uid()) c
     where (select private.mcp_session_live())
  ),
  best as (
    select distinct on (c.distance) c.distance, c.run_id, c.time_s, c.achieved_at
      from candidates c
     where not c.hidden
     order by c.distance, c.time_s, c.achieved_at, c.run_id
  ),
  hidden_best as (
    select c.distance, min(c.time_s) as time_s
      from candidates c
     where c.hidden
     group by c.distance
  )
  select coalesce(b.distance, h.distance),
         b.time_s,
         b.achieved_at,
         private.mcp_run_entered_by_hand(r.metadata),
         h.time_s is not null and (b.time_s is null or h.time_s < b.time_s)
    from best b
    full join hidden_best h on h.distance = b.distance
    left join public.runs r on r.id = b.run_id
   order by 1;
$$;

revoke execute on function public.mcp_personal_records() from public, anon, authenticated;
grant execute on function public.mcp_personal_records() to mcp_connector, service_role;

create or replace function public.mcp_hand_entered_runs(p_run_ids uuid[])
returns table (run_id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id
    from public.runs r
   where r.id = any(p_run_ids)
     and r.user_id = auth.uid()
     and (select private.mcp_session_live())
     and not private.mcp_source_hidden(r.source)
     and private.mcp_run_entered_by_hand(r.metadata);
$$;

revoke execute on function public.mcp_hand_entered_runs(uuid[]) from public, anon, authenticated;
grant execute on function public.mcp_hand_entered_runs(uuid[]) to mcp_connector, service_role;

-- `metadata.laps` (docs/backend/metadata.md), projected to its four registered
-- keys so a key a later writer adds does not leave with them.
create or replace function public.mcp_run_laps(p_run_id uuid)
returns table (lap jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'index', e.value -> 'index',
           'start_offset_s', e.value -> 'start_offset_s',
           'distance_m', e.value -> 'distance_m',
           'duration_s', e.value -> 'duration_s')
    from public.runs r
   cross join lateral jsonb_array_elements(
           case when jsonb_typeof(r.metadata -> 'laps') = 'array' then r.metadata -> 'laps' else '[]'::jsonb end
         ) with ordinality as e(value, ord)
   where r.id = p_run_id
     and r.user_id = auth.uid()
     and (select private.mcp_session_live())
     and not private.mcp_source_hidden(r.source)
     and jsonb_typeof(e.value) = 'object'
   order by e.ord
   limit 200;
$$;

revoke execute on function public.mcp_run_laps(uuid) from public, anon, authenticated;
grant execute on function public.mcp_run_laps(uuid) to mcp_connector, service_role;

create or replace function public.mcp_marked_done_workouts(p_from date, p_to date)
returns table (scheduled_date date, kind text, target_distance_m double precision)
language sql
stable
security definer
set search_path = ''
as $$
  select wo.scheduled_date, wo.kind::text, wo.target_distance_m::double precision
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
   where p.user_id = auth.uid()
     and (select private.mcp_session_live())
     and not p.is_template
     and wo.manually_completed
     and wo.completed_run_id is null
     and wo.scheduled_date between greatest(p_from, p_to - 200) and p_to
   order by wo.scheduled_date;
$$;

revoke execute on function public.mcp_marked_done_workouts(date, date) from public, anon, authenticated;
grant execute on function public.mcp_marked_done_workouts(date, date) to mcp_connector, service_role;
