-- Course records require verified, behind a gate that is off (issue #1455,
-- the verified tier's "course records require verified"; decisions § 2702).
--
-- § 2639 put a "Verified" marker on every board row and left the season
-- record on the board rule: every effort stored before the verified tier is
-- unstamped until the owner-approved re-score (§ 2621) passes over it, so a
-- verified-only record turned on today would empty every season record. This
-- builds the rule and keeps it off until the verified share has been read:
--
-- 1. Gate: `park_course_records_verified` in private.feature_flags, seeded
--    off (and declared off in apps/backend/ops/prod_config.json), read by
--    public.park_course_records_verified().
-- 2. global_segment_leaderboard gains `p_verified_only boolean default false`
--    as its last parameter. True, each athlete's best is their fastest
--    VERIFIED effort (private.effort_is_verified inside the per-athlete
--    reduction, not a filter on its output, so an athlete whose fastest time
--    is unverified still holds the record with a slower verified one). False,
--    the board is exactly 20280111100000's. Every existing caller passes at
--    most seven arguments, so the default keeps each one's meaning. The
--    argument list changes, so the function is dropped and re-created and its
--    grants restated (the same grants: anon may call it and gets 42501).
-- 3. park_course_records passes the gate as p_verified_only, so with it on
--    the record is the season's fastest verified time, and a course whose
--    times are all unverified has no record row ("no time yet").
--
-- Only the season record follows the gate. The boards keep every counted time
-- and mark the verified ones, and awards and month notices stay on the board
-- rule: none of them names a record or a rank.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL and one insert into the small feature_flags table: no lock on
-- a populated table, no scan. run_park_course_times calls the leaderboard
-- positionally with six and seven arguments in a string body, so dropping the
-- seven-argument form leaves it resolving to the new one through the default.

-- ─── 1. the gate ──────────────────────────────────────────────────────────

insert into private.feature_flags (name, enabled)
values ('park_course_records_verified', false)
on conflict (name) do nothing;

create or replace function public.park_course_records_verified()
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_records_verified'),
    false
  );
$$;

revoke execute on function public.park_course_records_verified() from public, anon;
grant execute on function public.park_course_records_verified() to authenticated, service_role;

comment on function public.park_course_records_verified() is
  'True when the park_course_records_verified gate is on: park_course_records() then returns each course''s fastest verified time this season. Decisions § 2702.';

-- ─── 2. the board can rank verified times only ────────────────────────────

drop function public.global_segment_leaderboard(uuid, text, text, integer, uuid, integer, integer);

create function public.global_segment_leaderboard(
  p_segment_id uuid,
  p_gender text default null,
  p_age_band text default null,
  p_limit integer default 50,
  p_club_id uuid default null,
  p_season integer default null,
  p_month integer default null,
  p_verified_only boolean default false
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
  age integer,
  verified boolean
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
      and private.effort_counts_on_boards(se.run_id, se.state)
      -- A verified-only read (the season record while
      -- park_course_records_verified is on) ranks each athlete's fastest
      -- VERIFIED effort, so a faster unverified time of theirs cannot hide a
      -- slower verified one.
      and (not p_verified_only or private.effort_is_verified(se.id))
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
    end                                                        as age,
    private.effort_is_verified(b.effort_id)                    as verified
  from best_per_athlete b
  join public.user_profiles up on up.id = b.user_id
  order by b.time_seconds asc, b.started_at asc
  limit p_limit;
end;
$$;
revoke execute on function public.global_segment_leaderboard(uuid, text, text, integer, uuid, integer, integer, boolean) from public;
grant execute on function public.global_segment_leaderboard(uuid, text, text, integer, uuid, integer, integer, boolean)
  to anon, authenticated, service_role;

comment on function public.global_segment_leaderboard(uuid, text, text, integer, uuid, integer, integer, boolean) is
  'A catalogue segment''s board: each athlete''s fastest counted effort the caller may see, with a derived verified flag; p_verified_only ranks each athlete''s fastest verified effort instead. Decisions § 2639, § 2702.';

-- ─── 3. the season record follows the gate ────────────────────────────────

create or replace function public.park_course_records()
returns table (
  course_id uuid,
  season integer,
  user_id uuid,
  display_name text,
  time_seconds integer
)
language sql
stable
security invoker
set search_path = public
as $$
  select pc.id, public.park_season(p), b.user_id, b.display_name, b.time_seconds
  from public.park_courses pc
  join public.parks p on p.id = pc.park_id
  cross join lateral public.global_segment_leaderboard(
    pc.global_segment_id, null, null, 1, null, public.park_season(p), null,
    public.park_course_records_verified()
  ) b;
$$;

revoke execute on function public.park_course_records() from public, anon;
grant  execute on function public.park_course_records() to authenticated, service_role;
