-- run_park_course_times returns the course's short name (issue #1661 § 5,
-- decisions § 3103).
--
-- Run detail's course chips, on the web and the phone, show `course_name`
-- ("Deep Run Park, 10 km (2 laps)") and cut it off. 20280226100100 stored
-- `park_courses.short_name` ("Deep Run 10K"); this read now returns it as
-- `course_short_name`, last in the row so no existing column moves. It is null
-- until the first catalogue sync writes the column and for a course the
-- catalogue does not load; a reader falls back to `course_name`.
--
-- The return type changes, so the function is dropped and created again. The
-- body is 20280115100000's with the one column added; language, volatility,
-- security invoker, search_path and both grant statements are the same.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only, in one transaction: no caller sees the function missing.

drop function public.run_park_course_times(uuid);

create function public.run_park_course_times(p_run_id uuid)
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
  counts_on_boards boolean,
  appeal_status text,
  course_short_name text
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
    private.effort_counts_on_boards(e.run_id, e.state),
    case when e.state <> 'ok' then private.segment_effort_appeal_status(e.id) end,
    pc.short_name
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

revoke execute on function public.run_park_course_times(uuid) from public, anon;
grant execute on function public.run_park_course_times(uuid) to authenticated, service_role;
