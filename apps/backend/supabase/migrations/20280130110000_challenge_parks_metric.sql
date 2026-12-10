-- One count of a runner's park efforts, a `parks` challenge metric that counts
-- park units, and a challenge scoped to a park collection (issue #1586 S3,
-- decisions § 2903).
--
-- The badge awarder, the collection ticks and the two challenge functions each
-- carried their own join from a runner's efforts to the park and course they
-- were run on, with the counted-source, DNF and board-state tests repeated.
-- `private.park_efforts_for` is now that one join; the awarder's two park
-- CTEs, `park_collection_ticks_for` and `park_courses_challenge_value` read
-- it, and the challenge functions read the value function.
--
-- A `park_courses` challenge counts courses, so five Yellowstone courses pass
-- "five national parks". `parks` counts distinct park units (the unit key of
-- § 2890). `park_collection_id` narrows either park metric to the units of a
-- collection, with that collection's course rule; a course outside the
-- collection's distance window does not count.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only, plus one nullable column and two CHECKs on `challenges`,
-- a small bounded table whose CHECK scan is immediate. Signatures of every
-- recreated function are unchanged, so `create or replace` keeps the grants.

-- ───────────────────── the one count of park efforts ─────────────────────

create function private.park_efforts_for(p_user uuid)
returns table (
  run_id uuid,
  effort_id uuid,
  run_started_at timestamptz,
  effort_started_at timestamptz,
  activity_type text,
  park_id uuid,
  region_code text,
  park_timezone text,
  unit_key text,
  park_course_id uuid,
  global_segment_id uuid,
  course_status text
)
language sql
stable
security invoker
set search_path = public
as $$
  select r.id, e.id, r.started_at, e.started_at, r.activity_type,
         pk.id, pk.region_code, pk.timezone, private.park_unit_key(pk.nps_park_code, pk.id),
         pc.id, pc.global_segment_id, pc.status
    from global_segment_efforts e
    join runs r
      on r.id = e.run_id
     and r.user_id = p_user
     and r.source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
     and r.is_dnf = false
    join park_courses pc on pc.global_segment_id = e.global_segment_id
    join parks pk on pk.id = pc.park_id and pk.is_active
   where e.user_id = p_user
     and private.effort_counts_on_boards(e.run_id, e.state);
$$;

comment on function private.park_efforts_for(uuid) is
  'Every park course effort of one runner that counts: an effort that counts on boards '
  '(private.effort_counts_on_boards) on a run of a counted source that is not a DNF, on a course of an active '
  'park, with the park''s unit key and the course''s status (a closed course is returned; each reader decides). '
  'The one copy of that rule: the park badges, the collection ticks and the park challenge metrics read it, so '
  'none of them disagrees about whether a run counted (decisions § 2903).';

revoke execute on function private.park_efforts_for(uuid) from public, anon;
grant execute on function private.park_efforts_for(uuid) to authenticated, service_role;

create or replace function private.park_collection_ticks_for(p_user uuid)
returns table (
  collection_id uuid,
  unit_key text,
  done_at timestamptz,
  park_id uuid
)
language sql
stable
security invoker
set search_path = public
as $$
  select distinct on (cc.collection_id, cc.unit_key)
         cc.collection_id, cc.unit_key, pe.effort_started_at, cc.park_id
    from private.park_efforts_for(p_user) pe
    join private.park_collection_courses() cc
      on cc.park_course_id = pe.park_course_id
     and cc.is_open
   order by cc.collection_id, cc.unit_key, pe.effort_started_at, cc.park_id;
$$;

-- ───────────────────────── the badge awarder ─────────────────────────

-- Complete live body (20280129100000) with done_courses and park_months read
-- from private.park_efforts_for.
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
    select distinct pe.park_course_id as course_id, pe.park_id, pe.course_status as status
    from private.park_efforts_for(p_user) pe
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
    select count(distinct date_trunc('month', pe.effort_started_at at time zone pe.park_timezone))::double precision as n
    from private.park_efforts_for(p_user) pe
  ),
  collection_units as (
    select u.collection_id, u.unit_key, bool_or(u.has_open_course) as has_open_course
    from park_collection_units u
    join park_collections c on c.id = u.collection_id and c.is_active
    group by u.collection_id, u.unit_key
  ),
  collection_pct as (
    select u.collection_id, c.slug,
           count(t.unit_key)::double precision * 100 / count(*) filter (where u.has_open_course) as pct
    from collection_units u
    join park_collections c on c.id = u.collection_id
    left join private.park_collection_ticks_for(p_user) t
      on t.collection_id = u.collection_id and t.unit_key = u.unit_key
    group by u.collection_id, c.slug
    having count(*) filter (where u.has_open_course) >= 3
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
  union all
  select 'park_collection'::text || ':' || c.slug, t.tier, 'segment', c.collection_id, c.pct, t.rank
  from collection_pct c, (values ('bronze',25,1),('silver',50,2),('gold',75,3),('platinum',100,4)) as t(tier,thr,rank)
  where c.pct >= t.thr
$$;

-- ──────────────────────────── challenges ────────────────────────────

alter table challenges add column park_collection_id uuid references park_collections(id);

alter table challenges drop constraint challenges_metric_ck;
alter table challenges
  add constraint challenges_metric_ck check (
    metric in ('distance', 'duration', 'vert', 'activity_count', 'streak_days', 'park_courses', 'parks'));

alter table challenges drop constraint challenges_park_region_code_ck;
alter table challenges
  add constraint challenges_park_region_code_ck check (
    park_region_code is null
    or (metric in ('park_courses', 'parks')
        and length(park_region_code) <= 6
        and park_region_code ~ '^[A-Z]{2}-[A-Z0-9]{1,3}$'));

alter table challenges
  add constraint challenges_park_collection_id_ck check (
    park_collection_id is null or metric = 'park_courses' or metric = 'parks');

comment on column challenges.park_collection_id is
  'Narrows a park_courses or parks challenge to one park collection: only its units count, under its course '
  'rule. Refused on every other metric (decisions § 2903).';

create index challenges_park_collection_id_idx on challenges (park_collection_id)
  where park_collection_id is not null;

create function private.park_challenge_items(p_challenge_id uuid, p_user_id uuid)
returns table (item_key text)
language sql
stable
security definer
set search_path = public
as $$
  select distinct case c.metric when 'parks' then pe.unit_key else pe.park_course_id::text end
    from challenges c
    join private.park_efforts_for(p_user_id) pe
      on pe.run_started_at >= c.starts_at
     and pe.run_started_at < c.ends_at
     and (c.activity_type is null or pe.activity_type = c.activity_type)
     and (c.park_region_code is null or pe.region_code = c.park_region_code)
    left join private.park_collection_courses() cc
      on c.park_collection_id is not null
     and cc.collection_id = c.park_collection_id
     and cc.park_course_id = pe.park_course_id
   where c.id = p_challenge_id
     and c.metric in ('park_courses', 'parks')
     and case when c.park_collection_id is null then pe.course_status <> 'closed' else cc.is_open end;
$$;

comment on function private.park_challenge_items(uuid, uuid) is
  'What one runner has counted toward a park challenge: a course id per distinct course for park_courses, a '
  'unit key per distinct park unit for parks, from the efforts private.park_efforts_for counts, inside the '
  'window, of the activity type and region when set, on an open course; scoped to the collection''s courses '
  'when park_collection_id is set. The team board counts these across its members (decisions § 2903).';

revoke execute on function private.park_challenge_items(uuid, uuid) from public, anon, authenticated;

create or replace function private.park_courses_challenge_value(p_challenge_id uuid, p_user_id uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select count(*)::numeric from private.park_challenge_items(p_challenge_id, p_user_id);
$$;

comment on function private.park_courses_challenge_value(uuid, uuid) is
  'A runner''s value on a park_courses or parks challenge: the count of private.park_challenge_items. The '
  'name predates the parks metric; the effort revoker and recompute_challenge_completion call it (decisions '
  '§ 2903).';

-- Complete live bodies (20280108154723 and 20280108170100) with the park
-- branches read from private.park_challenge_items.
create or replace function challenge_leaderboard(
  p_challenge_id uuid,
  p_by_team boolean default false
)
returns table (
  user_id uuid,
  display_name text,
  team_club_id uuid,
  value numeric,
  rank bigint
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_metric        text;
  v_activity_type text;
  v_starts        timestamptz;
  v_ends          timestamptz;
begin
  if not is_challenge_visible(p_challenge_id) then
    return;
  end if;

  select c.metric, c.activity_type, c.starts_at, c.ends_at
    into v_metric, v_activity_type, v_starts, v_ends
  from challenges c
  where c.id = p_challenge_id;

  if v_metric is null then
    return;
  end if;

  if p_by_team then
    return query
    with per_team as (
      select
        pp.team_club_id,
        coalesce(
          case v_metric
            when 'distance' then sum(r.distance_m)
            when 'duration' then sum(r.duration_s) filter (where private.run_duration_in_bound(r.duration_s))::numeric
            when 'vert' then sum(coalesce(r.elevation_gain_m, 0))
            when 'activity_count' then count(r.id)::numeric
            when 'streak_days' then count(distinct (r.started_at at time zone 'UTC')::date)::numeric
            when 'park_courses' then (
              select count(distinct i.item_key)::numeric
              from challenge_participants tp
              cross join lateral private.park_challenge_items(p_challenge_id, tp.user_id) i
              where tp.challenge_id = p_challenge_id
                and tp.team_club_id is not distinct from pp.team_club_id
            )
            when 'parks' then (
              select count(distinct i.item_key)::numeric
              from challenge_participants tp
              cross join lateral private.park_challenge_items(p_challenge_id, tp.user_id) i
              where tp.challenge_id = p_challenge_id
                and tp.team_club_id is not distinct from pp.team_club_id
            )
          end,
          0
        ) as value
      from challenge_participants pp
      left join runs r
        on r.user_id = pp.user_id
       and r.started_at >= v_starts
       and r.started_at < v_ends
       and r.is_dnf = false
       and (v_activity_type is null or r.activity_type = v_activity_type)
      where pp.challenge_id = p_challenge_id
      group by pp.team_club_id
    )
    select
      null::uuid as user_id,
      null::text as display_name,
      pt.team_club_id,
      pt.value,
      rank() over (order by pt.value desc) as rank
    from per_team pt
    order by rank, pt.team_club_id nulls last;
  else
    return query
    with per_user as (
      select
        pp.user_id,
        pp.team_club_id,
        coalesce(
          case v_metric
            when 'distance' then sum(r.distance_m)
            when 'duration' then sum(r.duration_s) filter (where private.run_duration_in_bound(r.duration_s))::numeric
            when 'vert' then sum(coalesce(r.elevation_gain_m, 0))
            when 'activity_count' then count(r.id)::numeric
            when 'streak_days' then count(distinct (r.started_at at time zone 'UTC')::date)::numeric
            when 'park_courses' then private.park_courses_challenge_value(p_challenge_id, pp.user_id)
            when 'parks' then private.park_courses_challenge_value(p_challenge_id, pp.user_id)
          end,
          0
        ) as value
      from challenge_participants pp
      left join runs r
        on r.user_id = pp.user_id
       and r.started_at >= v_starts
       and r.started_at < v_ends
       and r.is_dnf = false
       and (v_activity_type is null or r.activity_type = v_activity_type)
      where pp.challenge_id = p_challenge_id
      group by pp.user_id, pp.team_club_id
    )
    select
      pu.user_id,
      case when p.id = auth.uid()
             or (p.shadow_hidden = false
                 and private.profile_visible_to(p.id, auth.uid()))
        then p.display_name end as display_name,
      pu.team_club_id,
      pu.value,
      rank() over (order by pu.value desc) as rank
    from per_user pu
    left join user_profiles p on p.id = pu.user_id
    order by rank, pu.user_id nulls last;
  end if;
end;
$$;

create or replace function recompute_challenge_completion(p_challenge_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_metric        text;
  v_activity_type text;
  v_goal          numeric;
  v_starts        timestamptz;
  v_ends          timestamptz;
  v_value         numeric;
begin
  -- auth.uid() is null for the cron sweep / service-role path. For an
  -- authenticated caller it must match the user whose completion is recomputed
  -- — no driving another user's badge / completed_at / notification — unless
  -- an admin is restoring that user's effort through
  -- private.set_segment_effort_state, which sets the flag to the runner's id
  -- for the span of its recompute (decisions § 2630, § 2633).
  if auth.uid() is not null and auth.uid() <> p_user_id
     -- coalesce: an unset flag reads NULL, and `not (NULL and true)` is NULL,
     -- which an IF treats as false and would let an admin through.
     and not coalesce(
       current_setting('threkir.effort_state_restore', true) = p_user_id::text
       and private.is_admin(auth.uid()),
       false
     ) then
    raise exception
      'recompute_challenge_completion: caller cannot recompute another user'
      using errcode = '42501';
  end if;

  select c.metric, c.activity_type, c.goal_value, c.starts_at, c.ends_at
    into v_metric, v_activity_type, v_goal, v_starts, v_ends
  from challenges c
  where c.id = p_challenge_id;

  if v_metric is null or v_goal is null then
    return;
  end if;

  if not exists (
    select 1 from challenge_participants pp
    where pp.challenge_id = p_challenge_id and pp.user_id = p_user_id
  ) then
    return;
  end if;

  -- Cheap pre-check: skips the aggregate for the already-awarded common case.
  -- NOT the dedupe — the badge insert below is.
  if exists (
    select 1 from challenge_badges b
    where b.challenge_id = p_challenge_id and b.user_id = p_user_id
  ) then
    return;
  end if;

  if v_metric in ('park_courses', 'parks') then
    v_value := private.park_courses_challenge_value(p_challenge_id, p_user_id);
  else
    select coalesce(
      case v_metric
        when 'distance' then sum(r.distance_m)
        when 'duration' then sum(r.duration_s) filter (where private.run_duration_in_bound(r.duration_s))::numeric
        when 'vert' then sum(coalesce(r.elevation_gain_m, 0))
        when 'activity_count' then count(r.id)::numeric
        when 'streak_days' then count(distinct (r.started_at at time zone 'UTC')::date)::numeric
      end,
      0
    )
    into v_value
    from runs r
    where r.user_id = p_user_id
      and r.started_at >= v_starts
      and r.started_at < v_ends
      and r.is_dnf = false
      and (v_activity_type is null or r.activity_type = v_activity_type);
  end if;

  if v_value >= v_goal then
    insert into challenge_badges (user_id, challenge_id, metric, final_value)
    values (p_user_id, p_challenge_id, v_metric, v_value)
    on conflict (user_id, challenge_id) do nothing;

    -- The badge insert is the serialization point. On conflict it inserts no
    -- row and FOUND is false, so the caller that lost the race stops here
    -- rather than emitting a second `challenge_complete` for the same award.
    if not found then
      return;
    end if;

    update challenge_participants
    set completed_at = now()
    where challenge_id = p_challenge_id
      and user_id = p_user_id
      and completed_at is null;

    insert into notifications (user_id, kind, challenge_id)
    values (p_user_id, 'challenge_complete', p_challenge_id);
  end if;
end;
$$;
