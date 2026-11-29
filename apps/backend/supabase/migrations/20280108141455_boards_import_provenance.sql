-- Boards skip manual, trainer and flagged imports (issue #1455 Phase 1,
-- decisions § 2623).
--
-- Importers now store how the source says a run was made in
-- `runs.metadata.import_provenance` (docs/backend/metadata.md):
--   recorded  the source says a device recorded it
--   manual    typed in by hand (Strava `manual`, Health Connect
--             RECORDING_METHOD_MANUAL_ENTRY, HealthKit
--             HKMetadataKeyWasUserEntered)
--   trainer   an indoor trainer or treadmill (Strava `trainer`, a Health
--             Connect / HealthKit treadmill workout)
--   flagged   Strava says other athletes or Strava flagged it
-- Absent means unknown: older imports and the app's own recordings. They keep
-- counting.
--
-- The rule lives in the one place every board already asks,
-- private.run_counts_on_boards(run_id) (20280108051455): a run counts when it
-- is on foot AND its provenance is absent or `recorded`. Allowing only those
-- two, rather than refusing the three known values, means a value no reader
-- has classified (a typo, a future source's word, a number) counts on no
-- board, the same fail-closed choice private.is_on_foot_activity makes. A JSON
-- null reads as absent through ->> and counts; no writer sends one.
--
-- Every BOARD_READER calls run_counts_on_boards except achievement_tiers_met,
-- which applied private.is_on_foot_activity to its own `eligible` rows and so
-- would never see provenance. It is recreated with its complete live body
-- (20280108051455) and the two park joins switched to run_counts_on_boards;
-- scripts/check_shared_constants.mjs now requires that call of every reader.
--
-- Exclude, never delete: efforts stay, the owner still sees the time on run
-- detail with no place, and badges already awarded are not revoked.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only: no table lock, no scan, no backfill. Signatures are
-- unchanged, so `create or replace` keeps every grant and row type.

create or replace function private.run_counts_on_boards(p_run_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select private.is_on_foot_activity(r.activity_type)
            and coalesce(r.metadata ->> 'import_provenance', 'recorded') = 'recorded'
       from public.runs r
      where r.id = p_run_id),
    false
  );
$$;

revoke execute on function private.run_counts_on_boards(uuid) from public;
grant execute on function private.run_counts_on_boards(uuid) to anon, authenticated, service_role;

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
    join eligible r on r.id = e.run_id and private.run_counts_on_boards(e.run_id)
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
    join eligible r on r.id = e.run_id and private.run_counts_on_boards(e.run_id)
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
