-- A connected app reads the runner's readiness and training load, badges,
-- streaks and challenges (issue #1684 P5.1 and P5.10, issue #1672 B6,
-- decisions § 3203), behind one new switch, `mcp_training_load_read`, which no
-- migration turns on.
--
--   * public.mcp_training_load(): fitness, fatigue and form today and at the
--     end of each of the 12 weeks before, worked out as the web and phone work
--     them out (private.training_load_series, held to apps/web's
--     training_load.ts by fixtures/training_load_cases.json). The heart rate,
--     the resting and maximum heart rate and a day's own stress, from which a
--     run's effort could be worked back, never leave the database. Needs
--     health-data consent.
--   * public.mcp_badges_and_streaks(): the runner's badges and run streaks.
--   * public.mcp_challenges(): the challenges the runner joined, with their own
--     value and rank as my_active_challenges() gives them to the app.
--
-- Activities from a source the connector may not read
-- (private.mcp_source_hidden) stay out, and each reply says that some were
-- left out, never how many, when or how far:
--   * load and streaks are worked out without them;
--   * a badge that the readable activities alone do not earn is counted in
--     `withheld_badges` and not named;
--   * a challenge with such an activity in its window keeps its value, rank and
--     completion back, because the app's figure rests on it.
--
-- A park collection's badge is returned without the collection, whose name
-- says where the runner ran. A title or description that mentions heart rate is
-- withheld whole, as the plan reads do (20280301100000).
--
-- Every function answers only for auth.uid(), while the grant's session lives
-- and the switch is on for that account, and refuses with MCPF1 otherwise.
--
-- Lock: functions and grants only; no table is touched
-- (docs/backend/migration_locks.md).

-- ─────────────────────────── Switch ───────────────────────────

create or replace function private.mcp_training_load_read_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_training_load_read', auth.uid());
$$;

revoke execute on function private.mcp_training_load_read_enabled() from public, anon, authenticated;

-- As 20280422105000, plus training_load_read.
create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, private.feature_flag_on_for(n.flag, auth.uid()))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('goal_write', 'mcp_goal_write'),
      ('gym_log_write', 'mcp_gym_log_write'),
      ('gym_write', 'mcp_gym_write'),
      ('plan_write', 'mcp_plan_write'),
      ('training_load_read', 'mcp_training_load_read'),
      ('training_write', 'mcp_training_write')
    ) as n(key, flag);
$$;

create or replace function private.mcp_training_load_read_gate()
returns uuid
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
  if not private.mcp_training_load_read_enabled() then
    raise exception 'Reading training load, badges, streaks and challenges from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('training_load');
  return auth.uid();
end;
$$;

revoke execute on function private.mcp_training_load_read_gate() from public, anon, authenticated;

-- ─────────────────────────── Training load ───────────────────────────

-- computeTrainingLoadSeries (web training_load.ts) over the runs and gym
-- sessions given: the last 90 days up to `today`, after a 126-day warm-up.
-- Stress is summed per day in the zone given, on one calibration for the whole
-- set: with a usable resting and maximum heart rate and at least one run that
-- has an average, Banister's TRIMP, a run without one taking the median TRIMP
-- a km; otherwise 10 a km for every run. 28 days with no stress in a row
-- return fitness and fatigue to zero (kLayoffResetDays).
create or replace function private.training_load_series(p_input jsonb)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_tz text := p_input ->> 'time_zone';
  v_today date := (p_input ->> 'today')::date;
  v_rest double precision := (p_input ->> 'resting_hr_bpm')::double precision;
  v_max double precision := (p_input ->> 'max_hr_bpm')::double precision;
  v_per_km double precision;
  v_daily jsonb;
  v_stress double precision;
  v_atl double precision := 0;
  v_ctl double precision := 0;
  v_atl_alpha constant double precision := 1 - exp(-1::double precision / 7);
  v_ctl_alpha constant double precision := 1 - exp(-1::double precision / 42);
  v_empty_days integer := 0;
  v_points jsonb := '[]'::jsonb;
begin
  with run_rows as (
    select private.athlete_local_date(v_tz, (e.r ->> 'started_at')::timestamptz) as day,
           coalesce((e.r ->> 'duration_s')::double precision, 0) as dur,
           coalesce((e.r ->> 'distance_m')::double precision, 0) / 1000 as km,
           -- An unknown average stays null: least and greatest would skip it.
           case when v_max > v_rest and e.r ->> 'avg_bpm' is not null then
             greatest(0::double precision, least(1::double precision,
               ((e.r ->> 'avg_bpm')::double precision - v_rest) / nullif(v_max - v_rest, 0)))
           end as reserve
      from jsonb_array_elements(coalesce(p_input -> 'runs', '[]'::jsonb)) as e(r)
  ),
  trimps as (
    select r.day, r.km,
           -- MAX_RUN_DURATION_S, exclusive as isPlausibleRunDuration has it.
           case when r.dur > 0 and r.dur < 864000 and r.reserve > 0
                then (r.dur / 60) * r.reserve * 0.64 * exp(1.92 * r.reserve) end as trimp
      from run_rows r
  ),
  calibration as (
    select percentile_cont(0.5) within group (order by t.trimp / nullif(t.km, 0)) as per_km
      from trimps t
     where t.trimp > 0 and t.km > 0
  ),
  lift_sets as (
    select e.i,
           private.athlete_local_date(v_tz, (e.l ->> 'started_at')::timestamptz) as day,
           (st.s ->> 'reps')::double precision as reps,
           (st.s ->> 'weight_kg')::double precision as kg,
           (st.s ->> 'rpe')::double precision as rpe
      from jsonb_array_elements(coalesce(p_input -> 'lifts', '[]'::jsonb)) with ordinality as e(l, i)
     cross join lateral jsonb_array_elements(coalesce(e.l -> 'sets', '[]'::jsonb)) as st(s)
  ),
  stresses as (
    select t.day,
           case when c.per_km is null then t.km * 10
                else coalesce(t.trimp, t.km * c.per_km) end as stress
      from trimps t
     cross join calibration c
    union all
    -- kLiftStressPerKgTonnage, kLiftStressCap and rpeFactor.
    select x.day,
           least(sum(x.reps * x.kg * case when x.rpe is null then 1
                                          else greatest(0.5, least(1.25, 0.5 + x.rpe / 16)) end)
                 * (50::double precision / 8000), 150::double precision)
      from lift_sets x
     where x.reps > 0 and x.kg > 0
     group by x.i, x.day
  )
  select (select c.per_km from calibration c),
         coalesce((select jsonb_object_agg(to_char(d.day, 'YYYY-MM-DD'), d.stress)
                     from (select s.day, sum(s.stress) as stress
                             from stresses s
                            where s.stress > 0
                            group by s.day) d), '{}'::jsonb)
    into v_per_km, v_daily;

  for v_back in reverse 215..0 loop
    v_stress := coalesce((v_daily ->> to_char(v_today - v_back, 'YYYY-MM-DD'))::double precision, 0);
    if v_stress > 0 then
      v_empty_days := 0;
    else
      v_empty_days := v_empty_days + 1;
      if v_empty_days >= 28 then
        v_atl := 0;
        v_ctl := 0;
      end if;
    end if;
    v_atl := v_atl + v_atl_alpha * (v_stress - v_atl);
    v_ctl := v_ctl + v_ctl_alpha * (v_stress - v_ctl);
    if v_back < 90 then
      v_points := v_points || jsonb_build_object(
        'date', v_today - v_back,
        'fitness', round(v_ctl::numeric, 2),
        'fatigue', round(v_atl::numeric, 2),
        'form', round((v_ctl - v_atl)::numeric, 2));
    end if;
  end loop;

  return jsonb_build_object('uses_heart_rate', v_per_km is not null, 'points', v_points);
end;
$$;

revoke execute on function private.training_load_series(jsonb) from public, anon, authenticated;

comment on function private.training_load_series(jsonb) is
  'Fitness, fatigue and form for the last 90 days from runs and gym sessions, the SQL twin of '
  'computeTrainingLoadSeries in apps/web/src/lib/training/training_load.ts, held to it by '
  'fixtures/training_load_cases.json (decisions § 3203).';

-- A number the bag holds, or null: the bag has no schema, and the clients read
-- a number typed as text (numericOrNull).
create or replace function private.jsonb_number(p_value jsonb)
returns double precision
language sql
immutable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p_value) = 'number' then (p_value #>> '{}')::double precision
    when jsonb_typeof(p_value) = 'string' and p_value #>> '{}' ~ '^\s*-?\d{1,9}(\.\d{1,9})?\s*$'
      then btrim(p_value #>> '{}')::double precision
  end;
$$;

revoke execute on function private.jsonb_number(jsonb) from public, anon, authenticated;

create or replace function public.mcp_training_load()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_training_load_read_gate();
  v_prefs jsonb;
  -- DASHBOARD_RUNS_WINDOW_DAYS: the calibration is a median over this window.
  v_since timestamptz := now() - interval '730 days';
  v_gym boolean;
  v_runs jsonb;
  v_lifts jsonb := '[]'::jsonb;
  v_load jsonb;
  v_now jsonb;
  v_back_after_break boolean;
  v_left_out boolean;
begin
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to share readiness and training load.'
      using errcode = 'MCPF1';
  end if;

  select s.prefs into v_prefs from public.user_settings s where s.user_id = v_uid;
  v_prefs := coalesce(v_prefs, '{}'::jsonb);
  v_gym := v_prefs -> 'exclude_gym_from_readiness' is distinct from 'true'::jsonb;

  select coalesce(jsonb_agg(jsonb_build_object(
           'started_at', r.started_at,
           'duration_s', r.duration_s,
           'distance_m', r.distance_m,
           'avg_bpm', private.jsonb_number(r.metadata -> 'avg_bpm'))), '[]'::jsonb)
    into v_runs
    from public.runs r
   where r.user_id = v_uid
     and r.started_at >= v_since
     and not private.mcp_source_hidden(r.source);

  if v_gym then
    -- The dashboard reads 180 days of sets (fetchGymSetHistory).
    select coalesce(jsonb_agg(jsonb_build_object(
             'started_at', g.started_at,
             'sets', (select jsonb_agg(jsonb_build_object('reps', s.reps, 'weight_kg', s.weight_kg, 'rpe', s.rpe))
                        from public.gym_sets s where s.workout_id = g.id))), '[]'::jsonb)
      into v_lifts
      from public.gym_workouts g
     where g.user_id = v_uid
       and g.started_at >= now() - interval '180 days'
       and exists (select 1 from public.gym_sets s where s.workout_id = g.id);
  end if;

  v_load := private.training_load_series(jsonb_build_object(
    'time_zone', v_prefs ->> 'time_zone',
    'today', private.athlete_local_date(v_prefs ->> 'time_zone', now()),
    'resting_hr_bpm', private.jsonb_number(v_prefs -> 'resting_hr_bpm'),
    'max_hr_bpm', private.jsonb_number(v_prefs -> 'max_hr_bpm'),
    'runs', v_runs,
    'lifts', v_lifts));
  v_now := v_load -> 'points' -> -1;
  -- loadNow on the dashboard: no load at all is no figure, not a zero.
  if (v_now ->> 'fitness')::numeric <= 0 and (v_now ->> 'fatigue')::numeric <= 0 then
    v_now := null;
  end if;

  -- isReturningFromLayoff (web fitness.ts): the newest qualifying run is at
  -- most 14 days old and the one before it was 28 days or more earlier.
  select coalesce(count(*) = 2
                  and max(q.started_at) >= now() - interval '14 days'
                  and max(q.started_at) - min(q.started_at) >= interval '28 days', false)
    into v_back_after_break
    from (
      select r.started_at
        from public.runs r
       where r.user_id = v_uid
         and r.started_at between v_since and now()
         and not private.mcp_source_hidden(r.source)
         and r.source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
         and r.distance_m >= 1500
         and r.duration_s >= 300
         and r.activity_type <> 'cycle'
         and r.metadata -> 'indoor' is distinct from 'true'::jsonb
       order by r.started_at desc
       limit 2
    ) q;

  v_left_out := exists (
    select 1 from public.runs r
     where r.user_id = v_uid
       and r.started_at >= v_since
       and private.mcp_source_hidden(r.source));

  return jsonb_build_object(
    'time_zone', v_prefs ->> 'time_zone',
    'now', v_now,
    'weeks_before', case when v_now is null then '[]'::jsonb else (
      select jsonb_agg(v_load -> 'points' -> (89 - 7 * n) order by n) from generate_series(1, 12) n) end,
    'uses_heart_rate', v_load -> 'uses_heart_rate',
    'gym_included', v_gym,
    -- Unknown once anything is left out: a hidden run could fill the gap.
    'returning_after_a_break', case when not v_left_out then v_back_after_break end,
    'activities_left_out', v_left_out);
end;
$$;

revoke execute on function public.mcp_training_load() from public, anon, authenticated;
grant execute on function public.mcp_training_load() to mcp_connector, service_role;

-- ─────────────────────────── Badges and streaks ───────────────────────────

-- Streak days are the runner's own, as run_streaks_for_user() counts them for
-- the dashboard card: every activity counts, a day ahead of today does not, and
-- a streak ending yesterday is still going. The streak badge counts UTC days of
-- finished activities (achievement_tiers_met), so it is read apart.
create or replace function public.mcp_badges_and_streaks()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_training_load_read_gate();
  v_tz text;
  v_today date;
  v_left_out boolean;
  v_current integer;
  v_best integer;
  v_badges jsonb;
  v_withheld integer;
begin
  select s.prefs ->> 'time_zone' into v_tz from public.user_settings s where s.user_id = v_uid;
  v_today := private.athlete_local_date(v_tz, now());

  select exists (
    select 1 from public.runs r where r.user_id = v_uid and private.mcp_source_hidden(r.source)
  ) into v_left_out;

  with days as (
    select distinct private.athlete_local_date(v_tz, r.started_at) as d
      from public.runs r
     where r.user_id = v_uid and not private.mcp_source_hidden(r.source)
  ),
  islands as (
    select x.d, x.d - (row_number() over (order by x.d))::integer as grp from days x where x.d <= v_today
  ),
  lens as (
    select count(*)::integer as len, max(i.d) as island_end from islands i group by i.grp
  )
  select coalesce(max(l.len) filter (where l.island_end >= v_today - 1), 0), coalesce(max(l.len), 0)
    into v_current, v_best
    from lens l;

  with readable as (
    select r.distance_m, r.activity_type, (r.started_at at time zone 'UTC')::date as d
      from public.runs r
     where r.user_id = v_uid and r.is_dnf = false and not private.mcp_source_hidden(r.source)
  ),
  utc_islands as (
    select x.d - (row_number() over (order by x.d))::integer as grp from (select distinct d from readable) x
  ),
  -- What the readable activities alone reach, per badge that rests on runs.
  reached as (
    select 'distance_single' as badge, coalesce(max(distance_m) filter (where activity_type <> 'cycle'), 0)::double precision as value
      from readable
    union all
    select 'distance_lifetime', coalesce(sum(distance_m), 0)::double precision from readable
    union all
    select 'streak', coalesce(max(n), 0)::double precision from (select count(*) as n from utc_islands group by grp) s
    union all
    select 'pr', count(distinct c.distance)::double precision
      from private.personal_record_candidates(v_uid) c
     where not private.mcp_source_hidden(c.source)
  ),
  thresholds as (
    select * from (values
      ('distance_single', 'bronze', 5000), ('distance_single', 'silver', 21097),
      ('distance_single', 'gold', 42195), ('distance_single', 'platinum', 50000),
      ('distance_lifetime', 'bronze', 100000), ('distance_lifetime', 'silver', 500000),
      ('distance_lifetime', 'gold', 1000000), ('distance_lifetime', 'platinum', 5000000),
      ('streak', 'bronze', 7), ('streak', 'silver', 30), ('streak', 'gold', 100), ('streak', 'platinum', 365),
      ('pr', 'bronze', 1), ('pr', 'silver', 3), ('pr', 'gold', 5)
    ) as t(badge, level, threshold)
  ),
  held as (
    select split_part(a.badge_key, ':', 1) as badge, a.tier as level, a.earned_at, a.id
      from public.achievements a
     where a.user_id = v_uid
  ),
  judged as (
    select h.*,
           not v_left_out
             or h.badge = 'plan_finisher'
             or exists (select 1 from thresholds t join reached q on q.badge = t.badge
                         where t.badge = h.badge and t.level = h.level and q.value >= t.threshold)
             or (left(h.badge, 5) = 'park_' and not exists (
                   select 1 from private.park_efforts_for(v_uid) pe
                     join public.runs r on r.id = pe.run_id
                    where private.mcp_source_hidden(r.source))) as shown
      from held h
  )
  select coalesce(jsonb_agg(jsonb_build_object(
             'badge', j.badge,
             'level', j.level,
             'earned_on', private.athlete_local_date(v_tz, j.earned_at)) order by j.earned_at desc, j.id)
           filter (where j.shown), '[]'::jsonb),
         count(*) filter (where not j.shown)
    into v_badges, v_withheld
    from judged j;

  return jsonb_build_object(
    'time_zone', v_tz,
    'current_streak_days', v_current,
    'best_streak_days', v_best,
    'badges', v_badges,
    'withheld_badges', v_withheld,
    'activities_left_out', v_left_out);
end;
$$;

revoke execute on function public.mcp_badges_and_streaks() from public, anon, authenticated;
grant execute on function public.mcp_badges_and_streaks() to mcp_connector, service_role;

-- ─────────────────────────── Challenges ───────────────────────────

-- The runner's joined challenges that have not started, are running, or ended
-- in the last 7 days, the span my_active_challenges() has figures for.
create or replace function public.mcp_challenges()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_training_load_read_gate();
  v_tz text;
  v_challenges jsonb;
begin
  select s.prefs ->> 'time_zone' into v_tz from public.user_settings s where s.user_id = v_uid;

  with joined as (
    select c.*, p.completed_at,
           exists (
             select 1 from public.runs r
              where r.user_id = v_uid
                and r.started_at >= c.starts_at
                and r.started_at < c.ends_at
                and r.is_dnf = false
                and private.mcp_source_hidden(r.source)
                and (c.activity_type is null or r.activity_type = c.activity_type or c.metric in ('park_courses', 'parks'))
           ) as withheld
      from public.challenge_participants p
      join public.challenges c on c.id = p.challenge_id
     where p.user_id = v_uid
       and now() < c.ends_at + interval '7 days'
     order by c.ends_at, c.id
     limit 51
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'challenge_id', j.id,
           'title', case when not private.mcp_mentions_heart_rate(j.title) then j.title end,
           'description', case when not private.mcp_mentions_heart_rate(j.description) then nullif(btrim(j.description), '') end,
           'text_withheld', private.mcp_mentions_heart_rate(j.title) or private.mcp_mentions_heart_rate(j.description),
           'made_by_you', coalesce(j.creator_id = v_uid, false),
           'metric', j.metric,
           'activity_type', j.activity_type,
           'goal_value', j.goal_value,
           'starts_at', j.starts_at,
           'ends_at', j.ends_at,
           'participants', coalesce(m.participant_count, j.participant_count),
           'value', case when not j.withheld then m.my_value end,
           'rank', case when not j.withheld then m.my_rank end,
           'completed_at', case when not j.withheld then j.completed_at end,
           'figures_withheld', j.withheld) order by j.ends_at, j.id), '[]'::jsonb)
    into v_challenges
    from joined j
    left join public.my_active_challenges() m on m.id = j.id;

  return jsonb_build_object('time_zone', v_tz, 'challenges', v_challenges);
end;
$$;

revoke execute on function public.mcp_challenges() from public, anon, authenticated;
grant execute on function public.mcp_challenges() to mcp_connector, service_role;
