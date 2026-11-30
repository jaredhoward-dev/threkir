-- The verified tier on park course boards (issue #1455, decisions § 2639).
--
-- A board time is "verified" when the server can say, from what it already
-- keeps, that it was recorded live by the phone or a watch, that no source
-- marked it as an import, that the server scored it with the mocked-fix check,
-- and that the owner has not rewritten the scored track. The flag is derived
-- on read, never stored and never written by a client:
--
-- 1. private.effort_is_verified(effort_id) is true when every one of these
--    holds, false otherwise (a missing row is false):
--      - the effort holds a board place
--        (private.effort_counts_on_boards(run_id, state): `ok`, on foot, no
--        manual / trainer / flagged import provenance);
--      - runs.source is `app` or `watch` (recorded live by the phone or a
--        watch; every import source, parkrun and race results are not);
--      - runs.metadata carries no `import_provenance` key at all, so an import
--        that a source called `recorded` competes but is not verified;
--      - a segment-match pass scored the run's track since the scored-track
--        hash shipped (a private.run_track_scored_hash row, 20280108180000),
--        which is the same release that made segment-match refuse an effort
--        whose timing window holds a mocked fix (decisions § 2624): a stored
--        effort therefore has no mocked fix in its window. An effort scored
--        before then is unverified until the owner-approved re-score
--        (decisions § 2621) passes over it;
--      - the owner never rewrote that scored track (rewritten_after_scoring_at
--        is null, decisions § 2631), even if an admin restored the time;
--      - the effort row existed when that pass ran (created_at <= scored_at),
--        so a web-fallback row written after the server's pass, which the
--        server never matched, is not verified. Trigger 2 makes created_at
--        the server's clock on a client insert.
--    App attestation (Play Integrity / App Attest) does not exist yet:
--    runs.source is what the client declared at insert, so this tier means
--    "no signal against it", and attestation is the recorded follow-up.
--
-- 2. private.global_segment_efforts_server_created_at(), BEFORE INSERT on
--    global_segment_efforts (attached by 20280111100001): a client insert
--    (the web fallback writer) gets created_at = now(), so the fallback cannot
--    backdate a row to look as if a server pass had matched it.
--
-- 3. global_segment_leaderboard returns `verified` as a new last column,
--    computed by (1) for each returned row. Otherwise 20280108154723's body
--    unchanged. The return type changes, so it is dropped and re-created and
--    its grants restated.
--
-- 4. run_park_course_times reads the leaderboard WITH ORDINALITY under a
--    column alias list; with one more column its `ord` alias would land on
--    `verified` (a boolean, which casts to 0/1 without an error). It is
--    re-created with `verified` in both alias lists. Otherwise
--    20280108190002's body unchanged.
--
-- Redefined here: public.global_segment_leaderboard,
-- public.run_park_course_times. New: private.effort_is_verified,
-- private.global_segment_efforts_server_created_at.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only in this file: no table lock, no scan. The trigger is
-- attached in its own file.

-- ─── 1. the rule ──────────────────────────────────────────────────────────

create or replace function private.effort_is_verified(p_effort_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select private.effort_counts_on_boards(e.run_id, e.state)
            and r.source in ('app', 'watch')
            and not (coalesce(r.metadata, '{}'::jsonb) ? 'import_provenance')
            and h.rewritten_after_scoring_at is null
            and e.created_at <= x.scored_at
       from public.global_segment_efforts e
       join public.runs r on r.id = e.run_id
       join private.run_track_scored_hash h on h.run_id = e.run_id
       join public.run_track_extents x on x.run_id = e.run_id
      where e.id = p_effort_id),
    false
  );
$$;
revoke execute on function private.effort_is_verified(uuid) from public, anon, authenticated;
grant execute on function private.effort_is_verified(uuid) to service_role;

comment on function private.effort_is_verified(uuid) is
  'True when a catalogue effort holds a board place, was recorded live by the app or a watch (no import provenance), was scored by a mocked-fix-aware segment-match pass that saw the row, and its scored track was never rewritten by the owner. Decisions § 2639.';

-- ─── 2. a client insert takes the server's clock ──────────────────────────

create or replace function private.global_segment_efforts_server_created_at()
returns trigger
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  if current_user in ('anon', 'authenticated') then
    new.created_at := now();
  end if;
  return new;
end;
$$;
revoke execute on function private.global_segment_efforts_server_created_at() from public, anon, authenticated;

-- ─── 3. the board returns the flag ────────────────────────────────────────

drop function public.global_segment_leaderboard(uuid, text, text, integer, uuid, integer, integer);

create function public.global_segment_leaderboard(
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
revoke execute on function public.global_segment_leaderboard(uuid, text, text, integer, uuid, integer, integer) from public;
grant execute on function public.global_segment_leaderboard(uuid, text, text, integer, uuid, integer, integer)
  to anon, authenticated, service_role;

-- ─── 4. run_park_course_times names the new column ────────────────────────

create or replace function public.run_park_course_times(p_run_id uuid)
returns table (
  effort_id uuid,
  global_segment_id uuid,
  course_name text,
  course_slug text,
  park_name text,
  park_slug text,
  region_code text,
  time_seconds integer,
  started_at timestamptz,
  season integer,
  season_rank integer,
  month integer,
  month_rank integer,
  state text,
  state_reason text,
  counts_on_boards boolean
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    e.id,
    e.global_segment_id,
    gs.name,
    pc.slug,
    pk.name,
    pk.slug,
    pk.region_code,
    round(e.time_seconds)::integer,
    e.started_at,
    s.season,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, verified, ord)
      where l.effort_id = e.id
    ),
    s.month,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season, s.month)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, verified, ord)
      where l.effort_id = e.id
    ),
    e.state,
    e.state_reason,
    private.effort_counts_on_boards(e.run_id, e.state)
  from public.global_segment_efforts e
  join public.park_courses pc on pc.global_segment_id = e.global_segment_id
  join public.parks pk on pk.id = pc.park_id
  join public.global_segments gs on gs.id = e.global_segment_id
  cross join lateral (
    select
      extract(year from (e.started_at at time zone pk.timezone))::integer as season,
      extract(month from (e.started_at at time zone pk.timezone))::integer as month
  ) s
  where e.run_id = p_run_id
    and e.user_id = (select auth.uid())
  order by e.started_at, gs.name;
$$;
