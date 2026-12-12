-- A saved place and the `park_local` badge family (issue #1586 slice S7,
-- decisions § 2953). Default off: everything here sits behind the
-- `saved_place` row of private.feature_flags, which NO MIGRATION WRITES, so
-- every environment starts closed; seed.sql opens it for local + CI. Turning
-- it on in production is a `prod_config.json` entry whose sign-off is the
-- CISO / security analyst and counsel review of storing a runner's home area
-- (the pre-deploy checklist in docs/features/park_courses.md § Saved place).
--
-- Until now "Parks near you" was computed on the device from a place the
-- runner picked, and nothing was stored. A runner may now keep that place on
-- their account:
--
--   * `user_saved_places` holds one row per user, coarse by construction:
--     `lat` / `lng` are numeric(5,2), so the database keeps a point to two
--     decimals (about 1.1 km north-south) whatever a client sends. The label
--     is the runner's own words ("Home"), at most 80 characters.
--   * RLS lets the owner read their own row and nobody else's. There is no
--     insert / update / delete policy and those privileges are revoked: the
--     only writers are `set_saved_place` (gated, rounds) and
--     `clear_saved_place` (never gated, so a runner can always remove it).
--     Clearing also deletes the caller's `park_local` badges: a badge another
--     reader can see says roughly where its holder lives, so forgetting the
--     place takes that back too. Every other family keeps its tiers.
--     No view, RPC or share page returns the row to anyone but its owner.
--   * The row cascades with auth.users, so account deletion removes it, and
--     both export paths (export-data EF + the Go worker) ship it as
--     `user_saved_places.json`.
--
-- `park_local` counts the distinct parks with a counted effort whose centroid
-- is within 25 km of the saved place, graded 1 / 3 / 5. It reads the place
-- only while the flag is on, so a row left behind after the flag is shut
-- awards nothing. The awarder only inserts: moving the place does not take a
-- tier back, the same as every other family. The badge value is a count of
-- parks; the place itself is never written to `achievements`.
--
-- ── Locks ──
-- A new empty table, function DDL, and a trigger on that table. No back-fill:
-- no saved place exists before this migration.

create or replace function private.saved_place_enabled()
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'saved_place'),
    false
  );
$$;

revoke execute on function private.saved_place_enabled() from public, anon;
grant execute on function private.saved_place_enabled() to authenticated, service_role;

create or replace function public.saved_place_enabled()
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
  select private.saved_place_enabled();
$$;

revoke execute on function public.saved_place_enabled() from public, anon;
grant execute on function public.saved_place_enabled() to authenticated, service_role;

comment on function public.saved_place_enabled() is
  'Whether a runner may save a place to their account and earn park_local '
  'badges (issue #1586 S7, decisions § 2953). Clients offer no save when false.';

create table public.user_saved_places (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  lat        numeric(5, 2) not null check (lat between -90 and 90),
  lng        numeric(5, 2) not null check (lng between -180 and 180),
  label      text check (label is null or char_length(label) between 1 and 80),
  updated_at timestamptz not null default now()
);

comment on table public.user_saved_places is
  'One coarse saved place per runner (two decimals, about 1 km), owner-only. '
  'Written only through set_saved_place / clear_saved_place. Grades the '
  'park_local badge while the saved_place flag is on (decisions § 2953).';

alter table public.user_saved_places enable row level security;

create policy user_saved_places_owner_select on public.user_saved_places
  for select to authenticated
  using ((select auth.uid()) = user_id);

revoke all on public.user_saved_places from public, anon, authenticated;
grant select on public.user_saved_places to authenticated;
grant all on public.user_saved_places to service_role;

create or replace function public.set_saved_place(
  p_lat   double precision,
  p_lng   double precision,
  p_label text default null
)
returns public.user_saved_places
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_user  uuid := auth.uid();
  v_label text := nullif(btrim(p_label), '');
  v_row   public.user_saved_places;
begin
  if v_user is null then
    raise exception using errcode = 'insufficient_privilege',
      message = 'set_saved_place: sign in first';
  end if;
  if not private.saved_place_enabled() then
    raise exception using errcode = 'insufficient_privilege',
      message = 'set_saved_place: saving a place is not enabled';
  end if;
  if p_lat is null or p_lng is null
     or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'set_saved_place: the place is out of range';
  end if;
  if v_label is not null and char_length(v_label) > 80 then
    raise exception using errcode = 'invalid_parameter_value',
      message = 'set_saved_place: the label is longer than 80 characters';
  end if;

  insert into public.user_saved_places as sp (user_id, lat, lng, label, updated_at)
  values (v_user, round(p_lat::numeric, 2), round(p_lng::numeric, 2), v_label, now())
  on conflict (user_id) do update
     set lat = excluded.lat, lng = excluded.lng, label = excluded.label, updated_at = now()
  returning sp.* into v_row;
  return v_row;
end;
$$;

revoke execute on function public.set_saved_place(double precision, double precision, text) from public, anon;
grant execute on function public.set_saved_place(double precision, double precision, text) to authenticated;

comment on function public.set_saved_place(double precision, double precision, text) is
  'Save the caller''s place, rounded to two decimals. Refused (42501) while '
  'the saved_place flag is off (decisions § 2953).';

create or replace function public.clear_saved_place()
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.user_saved_places where user_id = auth.uid();
  delete from public.achievements where user_id = auth.uid() and badge_key = 'park_local';
$$;

revoke execute on function public.clear_saved_place() from public, anon;
grant execute on function public.clear_saved_place() to authenticated;

comment on function public.clear_saved_place() is
  'Remove the caller''s saved place and their park_local badges, which hint '
  'where it was. Never gated on the flag (decisions § 2953).';

-- ───────────────────────── the badge awarder ─────────────────────────

-- Complete live body (20280130110000) plus the park_local CTE and branch.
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
  park_local as (
    select count(distinct pe.park_id)::double precision as n
    from private.park_efforts_for(p_user) pe
    join parks pk on pk.id = pe.park_id
    join user_saved_places sp on sp.user_id = p_user
    where private.saved_place_enabled()
      and pk.centroid_lat is not null
      and pk.centroid_lng is not null
      and 2 * 6371000 * asin(sqrt(
            power(sin(radians(pk.centroid_lat - sp.lat::double precision) / 2), 2)
            + cos(radians(sp.lat::double precision)) * cos(radians(pk.centroid_lat))
              * power(sin(radians(pk.centroid_lng - sp.lng::double precision) / 2), 2)
          )) <= 25000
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
  union all
  select 'park_local', t.tier, 'segment', null::uuid, l.n, t.rank
  from park_local l, (values ('bronze',1,1),('silver',3,2),('gold',5,3)) as t(tier,thr,rank)
  where l.n >= t.thr
$$;

revoke execute on function achievement_tiers_met(uuid) from public, anon, authenticated;

-- A saved or moved place re-derives the owner's badges. The awarder lets a
-- caller through only inside a trigger, which is why this is one rather than
-- a call from set_saved_place.
create or replace function private.trigger_award_saved_place()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform award_achievements_for_user(new.user_id);
  return null;
end;
$$;

revoke execute on function private.trigger_award_saved_place() from public, anon, authenticated;

create trigger user_saved_places_award_achievements
  after insert or update on public.user_saved_places
  for each row execute function private.trigger_award_saved_place();
