-- Boards count only on-foot activities (issue #1455 Phase 1, decisions § 2617).
--
-- Until now no board read `runs.activity_type`, so a bike ride over a park
-- course took a place on its run board, its month board, the season record,
-- the course's runners this month, the month-close notice and the park badges.
--
-- One rule, two helpers, and every reader calls them rather than naming the
-- activity types itself:
--
--   * private.is_on_foot_activity(activity_type) -- the allowlist: run, walk,
--     hike (where a trail run is filed) and stroller (foot-powered; decisions
--     § 598). `cycle` is not on foot. An allowlist rather than "not cycle", so
--     an activity type added to runs_activity_type_check later counts on no
--     board until someone classifies it; scripts/check_shared_constants.mjs
--     fails until they do ("on-foot board activities").
--   * private.run_counts_on_boards(run_id) -- that rule applied to a run, for
--     readers that hold only the effort. SECURITY DEFINER so the invoker-rights
--     ranks function can classify a rival's run it cannot read; it returns a
--     boolean about a run id and nothing else, and lives in `private`, which
--     PostgREST does not expose.
--
-- Readers recreated with their complete live bodies plus the one predicate:
--   global_segment_leaderboard (20271226001343; park_course_records() and
--     run_park_course_times' season / month places read it, so they follow),
--   global_segment_completions (20271226001343),
--   park_course_month_runners (20271227011343),
--   enqueue_park_course_month_notices (20271226041343),
--   global_segment_effort_ranks (20270609_001): a ride gets no rank row, and
--     no ride counts as a faster rival,
--   achievement_tiers_met (20271227001343): park_courses, park_complete,
--     park_passport and park_months count on-foot runs only.
--
-- Exclude, never delete: the effort rows stay, so the ride keeps its time in
-- the owner's own history (run_park_course_times still lists it, with no
-- place). A badge already awarded is not revoked (awards never are).
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only: no table lock, no scan, no backfill. Signatures are
-- unchanged, so `create or replace` keeps every grant and the row types.

create or replace function private.is_on_foot_activity(p_activity_type text)
returns boolean
language sql
immutable
parallel safe
set search_path = public
as $$
  select coalesce(p_activity_type, 'run') in ('run', 'walk', 'hike', 'stroller');
$$;

revoke execute on function private.is_on_foot_activity(text) from public;
grant execute on function private.is_on_foot_activity(text) to anon, authenticated, service_role;

create or replace function private.run_counts_on_boards(p_run_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select private.is_on_foot_activity(r.activity_type)
       from public.runs r
      where r.id = p_run_id),
    false
  );
$$;

revoke execute on function private.run_counts_on_boards(uuid) from public;
grant execute on function private.run_counts_on_boards(uuid) to anon, authenticated, service_role;

create or replace function public.global_segment_leaderboard(
  p_segment_id uuid,
  p_gender text default null,
  p_age_band text default null,
  p_limit integer default 50,
  p_club_id uuid default null,
  p_season integer default null,
  p_month integer default null
)
returns table (
  effort_id uuid,
  user_id uuid,
  run_id uuid,
  time_seconds integer,
  started_at timestamptz,
  display_name text,
  avatar_url text,
  gender text,
  age integer
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  age_min integer := null;
  age_max integer := null;
  caller uuid := auth.uid();
  v_tz text;
begin
  if caller is null then
    raise exception 'global_segment_leaderboard requires an authenticated caller'
      using errcode = '42501';
  end if;

  if p_age_band is not null then
    if p_age_band = '75+' then
      age_min := 75;
      age_max := 200;
    elsif p_age_band ~ '^[0-9]+-[0-9]+$' then
      age_min := split_part(p_age_band, '-', 1)::integer;
      age_max := split_part(p_age_band, '-', 2)::integer;
    else
      raise exception 'global_segment_leaderboard: invalid p_age_band %', p_age_band
        using errcode = '22023';
    end if;
  end if;

  if p_season is not null and p_season not between 2000 and 2200 then
    raise exception 'global_segment_leaderboard: invalid p_season %', p_season
      using errcode = '22023';
  end if;

  -- A month names one month of one year: alone it would mean "every
  -- November", which no board shows.
  if p_month is not null and (p_season is null or p_month not between 1 and 12) then
    raise exception 'global_segment_leaderboard: invalid p_month % (needs p_season and 1-12)', p_month
      using errcode = '22023';
  end if;

  -- A club filter only applies when the caller is a member of that club;
  -- otherwise it collapses to empty rather than leaking membership.
  if p_club_id is not null and not is_club_member(p_club_id) then
    return;
  end if;

  select p.timezone into v_tz
  from public.park_courses pc
  join public.parks p on p.id = pc.park_id
  where pc.global_segment_id = p_segment_id;
  v_tz := coalesce(v_tz, 'UTC');

  return query
  with best_per_athlete as (
    -- Each athlete's fastest effort the caller is allowed to see. All
    -- gender/age/club/visibility/block/season/month filters live HERE so the
    -- reduction ranks over the visible set — a hidden faster effort can't
    -- suppress a slower visible one for the same athlete.
    select distinct on (se.user_id)
      se.id           as effort_id,
      se.user_id      as user_id,
      se.run_id       as run_id,
      se.time_seconds as time_seconds,
      se.started_at   as started_at
    from public.global_segment_efforts se
    join public.global_segments      gs on gs.id = se.global_segment_id
    join public.user_profiles        up on up.id = se.user_id
    where se.global_segment_id = p_segment_id
      and gs.is_active = true
      and private.is_run_visible_to(se.run_id, caller)
      -- Boards count only on-foot activities (issue #1455): one rule, here.
      and private.run_counts_on_boards(se.run_id)
      -- Block-aware: hide efforts by users the caller has blocked (or who
      -- have blocked the caller). Own effort survives (block of self is false).
      and not is_blocked_either_way(caller, se.user_id)
      and (
        p_season is null
        or extract(year from (se.started_at at time zone v_tz))::integer = p_season
      )
      and (
        p_month is null
        or extract(month from (se.started_at at time zone v_tz))::integer = p_month
      )
      and (p_gender is null or up.gender = p_gender)
      and (
        p_age_band is null
        or (
          up.date_of_birth is not null
          and up.health_data_consent_at is not null
          and extract(year from age(up.date_of_birth))::integer between age_min and age_max
        )
      )
      and (
        p_club_id is null
        or exists (
          select 1 from public.club_members cm
          where cm.club_id = p_club_id
            and cm.user_id = se.user_id
            and cm.status = 'active'
        )
      )
    order by se.user_id, se.time_seconds asc, se.started_at asc
  )
  select
    b.effort_id,
    b.user_id,
    b.run_id,
    b.time_seconds::integer                                    as time_seconds,
    b.started_at,
    case when up.shadow_hidden = false or up.id = caller
      then up.display_name end                                 as display_name,
    case when up.shadow_hidden = false or up.id = caller
      then up.avatar_url end                                   as avatar_url,
    case when b.user_id = caller then up.gender else null end  as gender,
    case
      when b.user_id = caller
       and up.date_of_birth is not null
       and up.health_data_consent_at is not null
        then extract(year from age(up.date_of_birth))::integer
      else null
    end                                                        as age
  from best_per_athlete b
  join public.user_profiles up on up.id = b.user_id
  order by b.time_seconds asc, b.started_at asc
  limit p_limit;
end;
$$;

-- ─────────────────── most completions board: optional month ───────────────────

create or replace function public.global_segment_completions(
  p_segment_id uuid,
  p_season integer default null,
  p_limit integer default 50,
  p_month integer default null
)
returns table (
  user_id uuid,
  completions integer,
  last_completed_at timestamptz,
  display_name text,
  avatar_url text
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  caller uuid := auth.uid();
  v_tz text;
begin
  if caller is null then
    raise exception 'global_segment_completions requires an authenticated caller'
      using errcode = '42501';
  end if;

  if p_season is not null and p_season not between 2000 and 2200 then
    raise exception 'global_segment_completions: invalid p_season %', p_season
      using errcode = '22023';
  end if;

  if p_month is not null and (p_season is null or p_month not between 1 and 12) then
    raise exception 'global_segment_completions: invalid p_month % (needs p_season and 1-12)', p_month
      using errcode = '22023';
  end if;

  select p.timezone into v_tz
  from public.park_courses pc
  join public.parks p on p.id = pc.park_id
  where pc.global_segment_id = p_segment_id;
  v_tz := coalesce(v_tz, 'UTC');

  return query
  with per_athlete as (
    select
      se.user_id,
      count(distinct (se.started_at at time zone v_tz)::date)::integer as completions,
      max(se.started_at)                                              as last_completed_at
    from public.global_segment_efforts se
    join public.global_segments gs on gs.id = se.global_segment_id
    where se.global_segment_id = p_segment_id
      and gs.is_active = true
      and private.is_run_visible_to(se.run_id, caller)
      -- Boards count only on-foot activities (issue #1455): one rule, here.
      and private.run_counts_on_boards(se.run_id)
      and not is_blocked_either_way(caller, se.user_id)
      and (
        p_season is null
        or extract(year from (se.started_at at time zone v_tz))::integer = p_season
      )
      and (
        p_month is null
        or extract(month from (se.started_at at time zone v_tz))::integer = p_month
      )
    group by se.user_id
  )
  select
    a.user_id,
    a.completions,
    a.last_completed_at,
    case when up.shadow_hidden = false or up.id = caller
      then up.display_name end as display_name,
    case when up.shadow_hidden = false or up.id = caller
      then up.avatar_url end   as avatar_url
  from per_athlete a
  join public.user_profiles up on up.id = a.user_id
  order by a.completions desc, a.last_completed_at asc
  limit greatest(1, least(coalesce(p_limit, 50), 200));
end;
$$;

create or replace function public.park_course_month_runners(p_park_id uuid)
returns table (
  course_id uuid,
  runners integer
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  caller uuid := auth.uid();
  v_tz text;
  v_month_start timestamp;
begin
  if caller is null then
    raise exception 'park_course_month_runners requires an authenticated caller'
      using errcode = '42501';
  end if;

  select p.timezone into v_tz
  from public.parks p
  where p.id = p_park_id
    and p.is_active;
  if v_tz is null then
    return;
  end if;

  v_month_start := date_trunc('month', now() at time zone v_tz);

  return query
  select pc.id, count(distinct se.user_id)::integer
  from public.park_courses pc
  join public.global_segments gs on gs.id = pc.global_segment_id and gs.is_active
  join public.global_segment_efforts se on se.global_segment_id = pc.global_segment_id
  where pc.park_id = p_park_id
    and se.started_at >= (v_month_start at time zone v_tz)
    and se.started_at < ((v_month_start + interval '1 month') at time zone v_tz)
    and private.is_run_visible_to(se.run_id, caller)
    and private.run_counts_on_boards(se.run_id)
    and not is_blocked_either_way(caller, se.user_id)
  group by pc.id;
end;
$$;

create or replace function public.enqueue_park_course_month_notices(p_now timestamptz default now())
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  if not coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_month_notices'),
    false
  ) then
    return 0;
  end if;

  -- A ledger row can suppress nothing once its month is past every zone's
  -- three-day window, which 70 days after its 1st always is.
  delete from private.park_course_month_notices
   where month < (p_now at time zone 'UTC')::date - 70;

  with courses as (
    select pc.id as course_id,
           pc.global_segment_id,
           p.timezone,
           date_trunc('month', p_now at time zone p.timezone) as this_month,
           (p_now at time zone p.timezone) as local_now
      from park_courses pc
      join parks p on p.id = pc.park_id and p.is_active
      join global_segments gs on gs.id = pc.global_segment_id and gs.is_active
  ),
  closing as (
    select c.course_id,
           c.global_segment_id,
           c.timezone,
           (c.this_month - interval '1 month')::date as month,
           -- The instants of local midnight on the two 1sts, padded a day so
           -- the range only narrows the read; the month test below is exact.
           ((c.this_month - interval '1 month') at time zone c.timezone) - interval '1 day' as read_from,
           (c.this_month at time zone c.timezone) + interval '1 day' as read_to
      from courses c
     where c.local_now < c.this_month + interval '3 days'
  ),
  best as (
    select cl.course_id,
           cl.month,
           e.user_id,
           greatest(1, round(min(e.time_seconds)))::integer as time_s
      from closing cl
      join global_segment_efforts e
        on e.global_segment_id = cl.global_segment_id
       and e.started_at >= cl.read_from
       and e.started_at < cl.read_to
       and date_trunc('month', e.started_at at time zone cl.timezone)::date = cl.month
       and private.run_counts_on_boards(e.run_id)
      left join user_settings us on us.user_id = e.user_id
     where (us.prefs ->> 'notify_park_course_month') is distinct from 'off'
     group by cl.course_id, cl.month, e.user_id
  ),
  claimed as (
    insert into private.park_course_month_notices (park_course_id, month, user_id)
    select course_id, month, user_id from best
    on conflict (park_course_id, month, user_id) do nothing
    returning park_course_id, month, user_id
  )
  insert into notifications (user_id, kind, park_course_id, park_course_month, park_course_time_s)
  select b.user_id, 'park_course_month_closed', b.course_id, b.month, b.time_s
    from best b
    join claimed c
      on c.park_course_id = b.course_id
     and c.month = b.month
     and c.user_id = b.user_id;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

create or replace function global_segment_effort_ranks(p_run_id uuid)
returns table (
  effort_id uuid,
  rank integer
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    e.id as effort_id,
    (
      1 + (
        select count(*)
        from (
          select distinct f.user_id
          from public.global_segment_efforts f
          where f.global_segment_id = e.global_segment_id
            and f.time_seconds < e.time_seconds
            and f.user_id <> e.user_id
            and private.run_counts_on_boards(f.run_id)
        ) rival
        where not private.viewer_blocks(rival.user_id)
      )
    )::integer as rank
  from public.global_segment_efforts e
  where e.run_id = p_run_id
    and private.run_counts_on_boards(e.run_id);
$$;

create or replace function achievement_tiers_met(p_user uuid)
returns table (
  badge_key   text,
  tier        text,
  source_kind text,
  source_id   uuid,
  value_num   double precision,
  rank        integer
)
language sql
stable
security invoker
set search_path = public
as $$
  with eligible as (
    select id, distance_m, activity_type, started_at
    from runs
    where user_id = p_user
      and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
      and is_dnf = false
  ),
  dist as (
    select
      coalesce(max(distance_m) filter (where activity_type <> 'cycle'), 0)::double precision as longest_m,
      coalesce(sum(distance_m), 0)::double precision as lifetime_m
    from eligible
    where distance_m is not null
  ),
  longest_run as (
    select id
    from eligible
    where activity_type <> 'cycle'
      and distance_m is not null
    order by distance_m desc, started_at asc
    limit 1
  ),
  run_days as (
    select distinct (started_at at time zone 'UTC')::date as d
    from eligible
  ),
  grouped as (
    select d - (row_number() over (order by d))::int as grp
    from run_days
  ),
  streak as (
    select coalesce(max(cnt), 0)::double precision as best
    from (select count(*) as cnt from grouped group by grp) s
  ),
  prs as (
    select count(*)::double precision as n
    from personal_records
    where user_id = p_user
  ),
  plans as (
    select count(*)::double precision as n
    from training_plans
    where user_id = p_user and status = 'completed' and is_template = false
  ),
  done_courses as (
    select distinct pc.id as course_id, pc.park_id, pc.status
    from global_segment_efforts e
    join eligible r on r.id = e.run_id and private.is_on_foot_activity(r.activity_type)
    join park_courses pc on pc.global_segment_id = e.global_segment_id
    join parks pk on pk.id = pc.park_id and pk.is_active
    where e.user_id = p_user
  ),
  park_totals as (
    select pc.park_id, pk.region_code, count(*) as open_courses
    from park_courses pc
    join parks pk on pk.id = pc.park_id and pk.is_active
    where pc.status <> 'closed'
    group by pc.park_id, pk.region_code
  ),
  park_done as (
    select t.park_id, t.region_code, t.open_courses,
           count(d.course_id) filter (where d.status <> 'closed') as done_open
    from park_totals t
    left join done_courses d on d.park_id = t.park_id
    group by t.park_id, t.region_code, t.open_courses
  ),
  region_done as (
    select region_code
    from park_done
    group by region_code
    having count(*) >= 3 and bool_and(done_open > 0)
  ),
  parks_agg as (
    select
      (select count(*) from done_courses)::double precision as courses,
      (select count(*) from park_done where open_courses >= 2 and done_open = open_courses)::double precision as complete_parks,
      (select count(*) from region_done)::double precision as regions
  ),
  park_months as (
    select count(distinct date_trunc('month', e.started_at at time zone pk.timezone))::double precision as n
    from global_segment_efforts e
    join eligible r on r.id = e.run_id and private.is_on_foot_activity(r.activity_type)
    join park_courses pc on pc.global_segment_id = e.global_segment_id
    join parks pk on pk.id = pc.park_id and pk.is_active
    where e.user_id = p_user
  )
  select 'distance_single'::text, t.tier, 'distance'::text,
         (select id from longest_run), d.longest_m, t.rank
  from dist d, (values ('bronze',5000,1),('silver',21097,2),('gold',42195,3),('platinum',50000,4)) as t(tier,thr,rank)
  where d.longest_m >= t.thr
  union all
  select 'distance_lifetime', t.tier, 'distance', null::uuid, d.lifetime_m, t.rank
  from dist d, (values ('bronze',100000,1),('silver',500000,2),('gold',1000000,3),('platinum',5000000,4)) as t(tier,thr,rank)
  where d.lifetime_m >= t.thr
  union all
  select 'streak', t.tier, 'streak', null::uuid, s.best, t.rank
  from streak s, (values ('bronze',7,1),('silver',30,2),('gold',100,3),('platinum',365,4)) as t(tier,thr,rank)
  where s.best >= t.thr
  union all
  select 'pr', t.tier, 'pr', null::uuid, p.n, t.rank
  from prs p, (values ('bronze',1,1),('silver',3,2),('gold',5,3)) as t(tier,thr,rank)
  where p.n >= t.thr
  union all
  select 'plan_finisher', t.tier, 'plan', null::uuid, p.n, t.rank
  from plans p, (values ('bronze',1,1),('silver',3,2),('gold',10,3)) as t(tier,thr,rank)
  where p.n >= t.thr
  union all
  select 'park_courses', t.tier, 'segment', null::uuid, a.courses, t.rank
  from parks_agg a, (values ('bronze',1,1),('silver',5,2),('gold',10,3),('platinum',25,4)) as t(tier,thr,rank)
  where a.courses >= t.thr
  union all
  select 'park_complete', t.tier, 'segment', null::uuid, a.complete_parks, t.rank
  from parks_agg a, (values ('bronze',1,1),('silver',3,2),('gold',10,3)) as t(tier,thr,rank)
  where a.complete_parks >= t.thr
  union all
  select 'park_passport', t.tier, 'segment', null::uuid, a.regions, t.rank
  from parks_agg a, (values ('bronze',1,1),('silver',3,2),('gold',10,3)) as t(tier,thr,rank)
  where a.regions >= t.thr
  union all
  select 'park_months', t.tier, 'segment', null::uuid, m.n, t.rank
  from park_months m, (values ('bronze',3,1),('silver',6,2),('gold',12,3),('platinum',24,4)) as t(tier,thr,rank)
  where m.n >= t.thr
$$;
