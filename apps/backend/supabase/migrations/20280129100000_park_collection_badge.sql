-- The `park_collection` badge family (issue #1586 slice S2, decisions § 2890 /
-- § 2900): one ladder per collection on the percent of its units ticked,
-- 25 / 50 / 75 / 100, graded only once the collection has three units a
-- runner can still run. The award names the collection: `badge_key` is
-- `park_collection:<slug>` and `source_id` the collection's id, so the
-- awarder's one-row-per-badge_key pick and the `(user_id, badge_key, tier)`
-- key give each collection its own ladder with no change to the table.
--
-- A unit and a tick are what `private.park_collection_ticks_for` and
-- `park_collection_units` say they are (S1): the earliest counted, non-DNF
-- effort on an open course of any park in the unit, over the units with an
-- open course. The percent is over those units, so a course that closes can
-- raise it, and a park loaded later lowers it; the awarder only ever inserts,
-- so neither takes a tier back. The value stored is the percent.
--
-- ── Locks ──
-- Function DDL and a trigger on the small `park_collections` table. The
-- back-fill re-derives for users who hold a park course effort; each call
-- inserts a few rows with `on conflict do nothing`.

-- Complete live body (20280108154723) plus the park_collection CTE and
-- branch. The branch names its family as a bare quoted literal first
-- (`'park_collection'::text || ':' || slug`) because that literal is what
-- scripts/check_shared_constants.mjs reads the ladder under.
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
    join eligible r on r.id = e.run_id and private.effort_counts_on_boards(e.run_id, e.state)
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
    join eligible r on r.id = e.run_id and private.effort_counts_on_boards(e.run_id, e.state)
    join park_courses pc on pc.global_segment_id = e.global_segment_id
    join parks pk on pk.id = pc.park_id and pk.is_active
    where e.user_id = p_user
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

revoke execute on function achievement_tiers_met(uuid) from public, anon, authenticated;

-- A collection loaded or re-ruled on a release re-derives for everyone who
-- holds a park course effort, as a course insert does; the loader writes a
-- handful of rows a release, so the sweep is small.
create or replace function private.trigger_award_park_collection_changes()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
begin
  for v_user_id in
    select distinct e.user_id
    from global_segment_efforts e
    join park_courses pc on pc.global_segment_id = e.global_segment_id
  loop
    perform private.award_park_course_achievements(v_user_id);
  end loop;
  return null;
end;
$$;

revoke execute on function private.trigger_award_park_collection_changes() from public, anon, authenticated;

create trigger park_collections_award_achievements
  after insert or update on public.park_collections
  for each statement execute function private.trigger_award_park_collection_changes();

-- ───────────────────────── back-fill ─────────────────────────

do $$
declare
  v_user_id uuid;
begin
  for v_user_id in
    select distinct e.user_id
    from global_segment_efforts e
    join park_courses pc on pc.global_segment_id = e.global_segment_id
  loop
    perform award_achievements_for_user(v_user_id);
  end loop;
end;
$$;
