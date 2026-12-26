-- park_course_group_runs orders by, and cuts on, each run's next occurrence
-- (decisions § 3365, docs/features/park_courses.md § Group runs on a course).
--
-- 20280614100000 ordered by `starts_at`, a series' first start, and stopped at
-- 100, so a series running for years, or one that had used up its
-- `recurrence_count`, took a place before a one-off tomorrow.
--
-- `private.public_event_next_occurrence` (20280202120000), which Explore's
-- Events layer already orders and caps by, answers the next occurrence here
-- too, over the called-off occurrences from now on (`event_exceptions`, read
-- under the caller's row security). A run with none left is not returned. The
-- horizon is the clients' own ten years (`nextInstanceAfter`), so a run is
-- never dropped here that they would still list.
--
-- A legacy series (`timezone` null) expands in each reader's own zone, which
-- the server does not know. It is placed by its UTC expansion, and one with no
-- UTC occurrence left is returned after every run that has one instead of
-- being dropped: the client decides, and it takes no other run's place.
--
-- The CTE is MATERIALIZED so the expansion runs once per candidate; inlined,
-- it would run again for the ORDER BY. Everything else is 20280614100000's:
-- the signature, the columns, SECURITY INVOKER, the posted-run and block
-- predicates and the bounds. CREATE OR REPLACE keeps the grants.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL and COMMENT only: no lock on any table. No index: the
-- candidates come through `events_park_course_id` (20280223100200) and their
-- exceptions through the `event_exceptions` primary key (event_id first).

set search_path = public, extensions;

create or replace function park_course_group_runs(p_course_ids uuid[])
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
  with candidates as materialized (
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
      jsonb_build_object('name', c.name, 'slug', c.slug, 'kind', c.kind) as clubs,
      private.public_event_next_occurrence(
        e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_until,
        e.recurrence_count, coalesce(e.timezone, 'UTC'), now(),
        now() + interval '87600 hours',
        (select array_agg(x.instance_start)
           from event_exceptions x
          where x.event_id = e.id
            and x.instance_start >= now())
      ) as next_at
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
  )
  select
    k.id, k.title, k.starts_at, k.timezone, k.recurrence_freq, k.recurrence_byday,
    k.recurrence_until, k.recurrence_count, k.park_course_id, k.clubs
  from candidates k
  where k.next_at is not null
     or (k.recurrence_freq is not null and k.timezone is null)
  order by k.next_at asc nulls last, k.id asc
  limit 100;
$$;

comment on function park_course_group_runs(uuid[]) is
  'The upcoming group runs naming any of up to 100 park courses, for the park '
  'and course pages: events the caller''s row security shows that have an '
  'occurrence not called off in the next ten years, soonest next occurrence '
  'first, at most 100. A series with no timezone is placed by its UTC '
  'expansion and, with none left there, comes last rather than being dropped. '
  'A posted run (host club) is left out while clubless_group_runs is off and '
  'when the caller and its host are blocked either way (private.viewer_blocks). '
  'clubs is {name, slug, kind}. SECURITY INVOKER.';
