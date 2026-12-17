-- The leader's time and the caller's own place on a catalogue segment's
-- board, for the park course page's leaderboard card and for the row under a
-- board whose first 50 do not include the caller (decisions § 3003).
--
-- It ranks the rows global_segment_leaderboard returns rather than reading
-- efforts itself, so who counts (visibility, blocks, on foot, provenance,
-- consent for an age band, the park's own season and month) is decided in
-- one place and the card can never name a place the board does not show.
-- rank() is the competition ranking the clients give the same rows.
--
-- Always one row: every column but the last reads null when nobody is on
-- the board, and the caller's three read null when they hold no place.
--
-- SECURITY INVOKER: the board it calls is the definer, and raises 42501 for
-- a caller who is not signed in.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- One new function. Nothing populated is touched.

create function public.global_segment_board_standing(
  p_segment_id uuid,
  p_gender text default null,
  p_age_band text default null,
  p_season integer default null,
  p_month integer default null
)
returns table (
  leader_seconds integer,
  my_rank integer,
  my_seconds integer,
  my_verified boolean
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    min(b.time_seconds),
    (min(b.place) filter (where b.user_id = (select auth.uid())))::integer,
    min(b.time_seconds) filter (where b.user_id = (select auth.uid())),
    coalesce(bool_or(b.verified) filter (where b.user_id = (select auth.uid())), false)
  from (
    select l.user_id, l.time_seconds, l.verified,
           rank() over (order by l.time_seconds) as place
      -- A null limit is no limit: a place past the rows a page shows is the
      -- one this function exists to give.
      from public.global_segment_leaderboard(
        p_segment_id, p_gender, p_age_band, null, null, p_season, p_month) l
  ) b;
$$;

comment on function public.global_segment_board_standing(uuid, text, text, integer, integer) is
  'One row: the fastest time on a catalogue segment''s board and the caller''s own place, time and verified flag on it, '
  'ranked over every row global_segment_leaderboard returns for the same filters. Decisions § 3003.';

revoke execute on function public.global_segment_board_standing(uuid, text, text, integer, integer) from public, anon;
grant execute on function public.global_segment_board_standing(uuid, text, text, integer, integer) to authenticated, service_role;
