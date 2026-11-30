-- run_park_course_times says whether each time counts on the boards
-- (issue #1455, decisions § 2629).
--
-- Run detail tells the runner why a time is off the board. The places alone
-- cannot say it: a null month or season place means either "not in the top
-- 100" or "not counted at all", and the clients were re-deriving the boards'
-- rule (the on-foot allowlist and the import provenance) from copies of its
-- lists. The function now returns `counts_on_boards`, the very call every
-- BOARD_READER makes (private.effort_counts_on_boards(run_id, state)), so the
-- rule lives only in SQL. Otherwise 20280108154723's body unchanged.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only: no table lock, no scan. The return type changes, so the
-- function is dropped and recreated and its grants restated.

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
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, ord)
      where l.effort_id = e.id
    ),
    s.month,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season, s.month)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, ord)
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
revoke execute on function public.run_park_course_times(uuid) from public, anon;
grant execute on function public.run_park_course_times(uuid) to authenticated, service_role;

