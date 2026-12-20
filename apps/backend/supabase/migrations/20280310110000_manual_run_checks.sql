-- A hand-logged run has to be possible, and not already there (issue #1672 G3,
-- C7, G6, G8, decisions § 3114).
--
-- 1. private.fastest_plausible_s_per_km: the fastest pace taken as human, by
--    activity and distance, each step a few percent past the world record for
--    its distance (marathon 1:59:30, 169.9 s/km, against 163 here). A longer
--    activity cannot average faster than the record for a shorter one, so a
--    step holds until the next. SQL third of the run_duration parity pair
--    (web runs/run_duration.ts, core_models run_duration.dart); the same cases
--    are pinned in all three. 90 s/km for any distance on foot let a
--    10-minute 5 km through, which then became the 5 km record.
-- 2. refresh_personal_records_for_user takes no manual run past that pace. The
--    forms and the connector refuse such a run, but an older app build's queue
--    can still send one, and refusing the row there would block that phone's
--    sync. The live body (20271218000002) with that one predicate added.
-- 3. private.clashing_run: the overlap rule. Two entries are the same run when
--    they overlap for at least half of the shorter one, or when they start
--    within 15 minutes of each other and last about as long (within a fifth).
--    The first allows a remembered start that is some minutes out; the second
--    catches a short run whose rounded start leaves little overlap. A morning
--    and an evening run, or a warm-up straight before a race, pass. It reads
--    every source, the ones Claude cannot see included.
-- 4. mcp_log_manual_run, the live body (20280221110000) with: the overlap
--    refusal, which names the run only when Claude may see it; a run that ends
--    in the future or starts before 2000 (the phone form's first day) refused;
--    the pace bound above; and a request_id reused with other details refused
--    rather than answered as logged. Its lock is now per runner, so two calls
--    with different request_ids cannot both miss the other's run.
--
-- The app's own forms refuse the pace too. They do not refuse an overlap or an
-- end in the future: the runner is looking at their history there, and the web
-- form's start defaults to now.
--
-- Locks: function DDL, then one read of runs for the hand-logged rows past the
-- pace and a refresh of their owners' personal_records rows.

create or replace function private.fastest_plausible_s_per_km(p_activity text, p_distance_m numeric)
returns numeric
language sql
immutable
set search_path = pg_catalog
as $$
  select case
    when p_activity = 'cycle' then case
      when p_distance_m >= 500000 then 78
      when p_distance_m >= 100000 then 60
      when p_distance_m >= 50000 then 57
      when p_distance_m >= 20000 then 50
      else 36
    end
    when p_activity in ('walk', 'hike') then case
      when p_distance_m >= 50000 then 240
      when p_distance_m >= 20000 then 220
      when p_distance_m >= 10000 then 215
      else 200
    end
    else case
      when p_distance_m >= 300000 then 260
      when p_distance_m >= 160000 then 235
      when p_distance_m >= 100000 then 210
      when p_distance_m >= 50000 then 185
      when p_distance_m >= 42000 then 163
      when p_distance_m >= 21000 then 155
      when p_distance_m >= 10000 then 150
      when p_distance_m >= 5000 then 145
      when p_distance_m >= 3000 then 140
      when p_distance_m >= 1500 then 130
      when p_distance_m >= 800 then 120
      when p_distance_m >= 400 then 103
      else 90
    end
  end::numeric;
$$;

create or replace function private.run_pace_is_impossible(p_activity text, p_distance_m numeric, p_duration_s numeric)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select coalesce(
    p_distance_m > 0 and p_duration_s > 0
      and p_duration_s < p_distance_m / 1000 * private.fastest_plausible_s_per_km(p_activity, p_distance_m),
    false
  );
$$;

revoke execute on function private.fastest_plausible_s_per_km(text, numeric) from public, anon, authenticated;
revoke execute on function private.run_pace_is_impossible(text, numeric, numeric) from public, anon, authenticated;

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
      run_id, duration_s, achieved_at, distance,
      row_number() over (
        partition by distance
        order by duration_s asc, achieved_at asc, run_id asc
      ) as rn
    from (
      -- Whole-run candidates, widened brackets, DNFs excluded.
      select
        id as run_id,
        duration_s,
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
        -- A typed time no human has run is no record (decisions § 3114).
        and not (
          coalesce(metadata ->> 'manual_entry', '') = 'true'
          and private.run_pace_is_impossible(activity_type, distance_m, duration_s)
        )
        and is_dnf = false

      union all

      -- Embedded-best 5k from the promoted fastest_5k_s column.
      select
        id as run_id, fastest_5k_s,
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
        id as run_id, fastest_10k_s,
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
        id as run_id, fastest_half_marathon_s,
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
        id as run_id, fastest_marathon_s,
        started_at as achieved_at, 'marathon' as distance
      from runs
      where user_id = p_user_id
        and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
        and activity_type <> 'cycle'
        and fastest_marathon_s is not null
        and fastest_marathon_s > 0
        and is_dnf = false
    ) candidates
    where distance is not null
  ) ranked
  where rn = 1;

  perform private.record_personal_record_improvements(p_user_id, v_before);
end;
$function$;

do $$
declare
  v_user uuid;
begin
  for v_user in
    select distinct r.user_id
      from public.runs r
     where r.metadata ->> 'manual_entry' = 'true'
       and private.run_pace_is_impossible(r.activity_type, r.distance_m, r.duration_s)
  loop
    perform public.refresh_personal_records_for_user(v_user);
  end loop;
end;
$$;

-- EXCLUDED_RUN_SOURCES in functions/mcp/lib.ts; training_writes.test.ts fails
-- when the two differ.
create or replace function private.mcp_hidden_run_source(p_source text)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select coalesce(p_source in ('healthkit', 'healthconnect', 'strava', 'garmin'), false);
$$;

revoke execute on function private.mcp_hidden_run_source(text) from public, anon, authenticated;

-- A run with no usable duration (a live stub, the repair placeholder) counts
-- as one minute at its start. No run lasts ten days, so an earlier one cannot
-- reach this one, and the (user_id, started_at) index bounds the read.
create or replace function private.clashing_run(p_user uuid, p_start timestamptz, p_duration_s numeric)
returns table (id uuid, source text)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id, r.source
    from public.runs r
   cross join lateral (
     select (case when r.duration_s between 1 and 863999 then r.duration_s else 60 end)::numeric as secs
   ) d
   cross join lateral (
     select extract(epoch from
              least(r.started_at + make_interval(secs => d.secs::double precision),
                    p_start + make_interval(secs => p_duration_s::double precision))
              - greatest(r.started_at, p_start))::numeric as overlap_s,
            abs(extract(epoch from r.started_at - p_start))::numeric as start_gap_s
   ) o
   where r.user_id = p_user
     and r.started_at > p_start - interval '10 days'
     and r.started_at < p_start + make_interval(secs => p_duration_s::double precision) + interval '15 minutes'
     and (
       o.overlap_s * 2 >= least(d.secs, p_duration_s)
       or (o.start_gap_s <= 900 and abs(d.secs - p_duration_s) * 5 <= greatest(d.secs, p_duration_s))
     )
   order by private.mcp_hidden_run_source(r.source), o.start_gap_s, r.id
   limit 1;
$$;

revoke execute on function private.clashing_run(uuid, timestamptz, numeric) from public, anon, authenticated;

create or replace function public.mcp_log_manual_run(payload jsonb)
returns table (id uuid, started_at timestamptz, is_public boolean, followers_only boolean, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_creates_a_day constant integer := 30;
  c_max_duration_s constant integer := 864000;
  c_max_distance_m constant numeric := 2000000;
  c_slowest_s_per_km constant numeric := 3600;
  c_earliest_start constant timestamptz := '2000-01-01T00:00:00Z';
  v_uid uuid := private.mcp_training_write_gate();
  v_key text;
  v_request text;
  v_external text;
  v_fastest numeric;
  v_challenge uuid;
  v_prior public.runs%rowtype;
  v_clash record;
  v_activity text;
  v_started timestamptz;
  v_distance numeric;
  v_duration numeric;
  v_elevation numeric;
  v_pref text;
  v_public boolean;
  v_followers boolean;
  v_allowed boolean;
  v_retry integer;
  v_id uuid;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'The run must be an object.' using errcode = 'MCPV1';
  end if;
  for v_key in select jsonb_object_keys(payload) loop
    if v_key not in ('activity_type', 'started_at', 'distance_m', 'duration_s', 'elevation_gain_m', 'request_id') then
      raise exception 'A manual run has no field "%".', v_key using errcode = 'MCPV1';
    end if;
  end loop;

  if payload ? 'request_id' and jsonb_typeof(payload -> 'request_id') <> 'null' then
    if jsonb_typeof(payload -> 'request_id') <> 'string'
       or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
      raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID.' using errcode = 'MCPV1';
    end if;
    v_request := payload ->> 'request_id';
    v_external := 'mcp:' || v_request;
  end if;

  v_activity := coalesce(payload ->> 'activity_type', 'run');
  if v_activity not in ('run', 'walk', 'hike', 'cycle', 'stroller') then
    raise exception 'activity_type must be one of run, walk, hike, cycle or stroller.' using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'started_at') is distinct from 'string' then
    raise exception 'started_at is required, as a date and time with its offset.' using errcode = 'MCPV1';
  end if;
  begin
    v_started := (payload ->> 'started_at')::timestamptz;
  exception when others then
    raise exception 'started_at is not a date and time.' using errcode = 'MCPV1';
  end;
  if (payload ->> 'started_at') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?\s*(Z|z|[+-]\d{2}(:?\d{2})?)$' then
    raise exception 'started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.' using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'distance_m') is distinct from 'number' then
    raise exception 'distance_m is required, in metres.' using errcode = 'MCPV1';
  end if;
  v_distance := (payload ->> 'distance_m')::numeric;
  if v_distance <= 0 then
    raise exception 'distance_m must be more than 0.' using errcode = 'MCPV1';
  end if;
  if v_distance > c_max_distance_m then
    raise exception 'distance_m is over % km; check it is in metres.', trunc(c_max_distance_m / 1000)::bigint using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'duration_s') is distinct from 'number' then
    raise exception 'duration_s is required, in seconds.' using errcode = 'MCPV1';
  end if;
  v_duration := (payload ->> 'duration_s')::numeric;
  if v_duration <> trunc(v_duration) or v_duration <= 0 then
    raise exception 'duration_s must be a whole number of seconds over 0.' using errcode = 'MCPV1';
  end if;
  if v_duration >= c_max_duration_s then
    raise exception 'duration_s must be under % hours (% s); no single activity is that long.',
      c_max_duration_s / 3600, c_max_duration_s using errcode = 'MCPV1';
  end if;

  if payload ? 'elevation_gain_m' and jsonb_typeof(payload -> 'elevation_gain_m') <> 'null' then
    if jsonb_typeof(payload -> 'elevation_gain_m') <> 'number' then
      raise exception 'elevation_gain_m must be a number of metres.' using errcode = 'MCPV1';
    end if;
    v_elevation := (payload ->> 'elevation_gain_m')::numeric;
    if v_elevation < 0 or v_elevation > 20000 then
      raise exception 'elevation_gain_m must be between 0 and 20000 metres.' using errcode = 'MCPV1';
    end if;
  end if;

  -- One log at a time per runner, so neither two calls with one request_id nor
  -- two with different ones can both pass the checks below.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_manual_run:' || v_uid, 0));

  if v_external is not null then
    select * into v_prior from public.runs r where r.user_id = v_uid and r.external_id = v_external;
    if found then
      if v_prior.started_at is distinct from v_started
         or v_prior.activity_type is distinct from v_activity
         or v_prior.distance_m is distinct from round(v_distance, 2)
         or v_prior.duration_s is distinct from v_duration::integer
         or v_prior.elevation_gain_m is distinct from v_elevation then
        raise exception 'That request_id already belongs to a run with different details, so nothing was saved. Send a new request_id for a different run; to change a run already logged, use the Threkir app.'
          using errcode = 'MCPV1';
      end if;
      return query select v_prior.id, v_prior.started_at, v_prior.is_public, v_prior.followers_only, true;
      return;
    end if;
  end if;

  if v_started > now() then
    raise exception 'started_at is in the future; only a run already done can be logged.' using errcode = 'MCPV1';
  end if;
  if v_started + make_interval(secs => v_duration::double precision) > now() then
    raise exception 'That run would end in the future; check started_at (when it started, not when it ended) and duration_s.'
      using errcode = 'MCPV1';
  end if;
  if v_started < c_earliest_start then
    raise exception 'started_at is before the year 2000; check the year.' using errcode = 'MCPV1';
  end if;

  if v_duration > v_distance / 1000 * c_slowest_s_per_km then
    raise exception 'That is slower than 1 km an hour; check the distance and the time. If it is right, add it in the Threkir app.'
      using errcode = 'MCPV1';
  end if;
  if private.run_pace_is_impossible(v_activity, v_distance, v_duration) then
    v_fastest := private.fastest_plausible_s_per_km(v_activity, v_distance);
    raise exception 'That is faster than % s a km, quicker than any world record for a % of that distance; the distance or the time is wrong, or in the wrong unit. Send distance_m in metres and duration_s in seconds.',
      v_fastest, v_activity
      using errcode = 'MCPV1';
  end if;

  select * into v_clash from private.clashing_run(v_uid, v_started, v_duration);
  if found then
    if private.mcp_hidden_run_source(v_clash.source) then
      raise exception 'An activity is already in the history at that time, from a source Claude cannot see (Apple Health, Health Connect, Strava or Garmin). The runner can look at it in the Threkir app, and add this one there if it really is a second activity.'
        using errcode = 'MCPV1';
    end if;
    raise exception 'A run is already in the history at that time (run_id %), so this looks like the same one. If it really is a second activity, the runner can add it in the Threkir app.',
      v_clash.id
      using errcode = 'MCPV1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_manual_run_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Claude can log at most % runs a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  select s.prefs ->> 'privacy_default' into v_pref
    from public.user_settings s
   where s.user_id = v_uid;
  v_public := v_pref is not distinct from 'public';
  v_followers := v_pref is not distinct from 'followers';

  insert into public.runs (
    user_id, started_at, duration_s, distance_m, elevation_gain_m, source,
    activity_type, metadata, is_public, followers_only, external_id
  ) values (
    v_uid, v_started, v_duration::integer, v_distance, v_elevation, 'app',
    v_activity, jsonb_build_object('manual_entry', true), v_public, v_followers, v_external
  )
  returning runs.id into v_id;

  -- recomputeChallengesForRun's selection: my_active_challenges' window
  -- (started, and ended no more than 7 days ago), then
  -- challengesToRecomputeForRun's filter (a positive goal, not yet completed,
  -- the run's start inside [starts_at, ends_at)).
  for v_challenge in
    select c.id
      from public.challenge_participants pp
      join public.challenges c on c.id = pp.challenge_id
     where pp.user_id = v_uid
       and now() >= c.starts_at
       and now() < c.ends_at + interval '7 days'
       and pp.completed_at is null
       and c.goal_value > 0
       and v_started >= c.starts_at
       and v_started < c.ends_at
  loop
    begin
      perform public.recompute_challenge_completion(v_challenge, v_uid);
    exception when others then
      raise warning 'mcp_log_manual_run: challenge recompute failed (%)', sqlstate;
    end;
  end loop;

  return query
    select r.id, r.started_at, r.is_public, r.followers_only, false
      from public.runs r
     where r.id = v_id;
end;
$$;

revoke execute on function public.mcp_log_manual_run(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_log_manual_run(jsonb) to mcp_connector, service_role;
