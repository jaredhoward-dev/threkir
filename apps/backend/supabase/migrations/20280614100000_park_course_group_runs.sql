-- The group runs a park page and a course page list come from one server read
-- that applies blocks both ways (decisions § 3339,
-- docs/features/park_courses.md § Group runs on a course).
--
-- The pages read `events` with a plain select (decisions § 3028) and dropped a
-- posted run whose host the reader had blocked from the reader's own
-- `user_blocks` rows. The other direction, a host who blocked the reader, is a
-- row the reader cannot read, so that run stayed listed. `user_blocks` is not
-- opened to the blocked party to close it: `park_course_group_runs` asks
-- `private.viewer_blocks`, the SECURITY DEFINER wrapper anon may execute
-- (20270402000001), as the three discovery reads do (20280214150000).
--
-- The function itself is SECURITY INVOKER, like `search_public_events` and
-- `public_events_in_bbox`: which events a reader may see stays the `events`
-- and `clubs` policies' answer (a signed-out reader gets a public event of a
-- public club, a member also gets their club's members-only ones), so the
-- function restates no visibility rule and cannot widen one. It adds the two
-- discovery rules the client used to repeat, in the predicates discovery
-- uses: a posted run (host club) is listed only while
-- `private.clubless_group_runs_enabled()` is true, and only when the caller and
-- its host are not blocked either way. A club event is the club's listing and
-- is not filtered by its author's blocks (decisions § 2993). A signed-out
-- caller has a null auth.uid(), holds no blocks and sees every run.
--
-- It returns the candidates, not the list: a one-off still ahead or a series
-- not past its until-date, soonest start first, at most 100, with the club in
-- the shape the select's `clubs(name, slug, kind)` embed had, so the clients'
-- `upcomingCourseGroupRuns` reads either. The next occurrence is still picked
-- on the client from `event_exceptions` (`nextLiveInstance`).
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL, COMMENT, REVOKE and GRANT only: no lock on any table.

set search_path = public, extensions;

create function park_course_group_runs(p_course_ids uuid[])
returns table (
  id uuid,
  title text,
  starts_at timestamptz,
  timezone text,
  recurrence_freq text,
  recurrence_byday text[],
  recurrence_until timestamptz,
  recurrence_count integer,
  park_course_id uuid,
  clubs jsonb
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  select
    e.id,
    e.title,
    e.starts_at,
    e.timezone,
    e.recurrence_freq,
    e.recurrence_byday,
    e.recurrence_until,
    e.recurrence_count,
    e.park_course_id,
    jsonb_build_object('name', c.name, 'slug', c.slug, 'kind', c.kind) as clubs
  from events e
  join clubs c
    on c.id = e.club_id
   and (c.kind = 'club' or private.clubless_group_runs_enabled())
   and (c.kind = 'club' or not private.viewer_blocks(c.owner_id))
  where e.park_course_id = any (p_course_ids[1:100])
    and (
      e.starts_at >= now()
      or (
        e.recurrence_freq is not null
        and (e.recurrence_until is null or e.recurrence_until >= now())
      )
    )
  order by e.starts_at asc, e.id asc
  limit 100;
$$;

comment on function park_course_group_runs(uuid[]) is
  'The candidate group runs naming any of up to 100 park courses, for the park '
  'and course pages: events the caller''s row security shows, a one-off still '
  'ahead or a series not past its until-date, soonest start first, at most 100. '
  'A posted run (host club) is left out while clubless_group_runs is off and '
  'when the caller and its host are blocked either way (private.viewer_blocks). '
  'clubs is {name, slug, kind}. SECURITY INVOKER.';

revoke execute on function park_course_group_runs(uuid[]) from public;
grant execute on function park_course_group_runs(uuid[]) to anon, authenticated;
