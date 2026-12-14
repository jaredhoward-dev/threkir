-- The runner's own best counted time per park course segment, for the Look
-- around map's "Your best" (issue #1630, decisions § 2992, amends § 2988).
--
-- The sheet read the runner's `ok` catalogue efforts straight off the table,
-- so a ride, a DNF or an imported run showed as "Your best" while the same
-- course's done tick (park_ticks()) and the boards left it out. The best now
-- comes through the one rule those share: an effort private.park_efforts_for
-- returns (a counted source, not a DNF, an effort that counts on boards: on
-- foot, recorded rather than imported, `ok`; an active park), with that
-- effort's own time. A closed course keeps its best, as its board does; the
-- sheet lists no closed course anyway. Computed on read; nothing is stored.
--
-- Owner-only: SECURITY INVOKER, takes no user argument and passes only
-- auth.uid(), so row-level security on runs and efforts applies as it does to
-- park_ticks().
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- One new function. Nothing populated is touched.

create function public.my_course_bests(p_segment_ids uuid[])
returns table (
  global_segment_id uuid,
  best_seconds numeric
)
language sql
stable
security invoker
set search_path = public
as $$
  select pe.global_segment_id, min(e.time_seconds)
    from private.park_efforts_for((select auth.uid())) pe
    join global_segment_efforts e on e.id = pe.effort_id
   where pe.global_segment_id = any(p_segment_ids)
   group by pe.global_segment_id;
$$;

comment on function public.my_course_bests(uuid[]) is
  'The caller''s own fastest time on each of the given park course segments, counting only an effort '
  'private.park_efforts_for returns (a counted source, not a DNF, counts on boards, an active park): the rule the '
  'boards and park_ticks() read. A segment with no such effort has no row. Takes no user argument (decisions § 2992).';

revoke execute on function public.my_course_bests(uuid[]) from public, anon;
grant execute on function public.my_course_bests(uuid[]) to authenticated, service_role;
