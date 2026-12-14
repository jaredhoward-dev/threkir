-- The parks a runner has done, independent of collections (issue #1629,
-- decisions § 2986).
--
-- A park card, the full parks list, the Parks map and Explore's park pins
-- drew their done tick from park_collection_ticks(), so a park in no
-- collection (a rail trail: "Virginia parks" is kind `park` only) never ticked
-- however many of its courses the runner had a board time on.
--
-- public.park_ticks() is the caller's own parks with a course time that
-- counts: an effort private.park_efforts_for returns (the one rule the park
-- badges, the collection ticks and the park challenges share: a counted
-- source, not a DNF, an effort that counts on boards, an active park) on a
-- course that is not closed, as the collection ticks and park badges read it.
-- done_at is the earliest such effort's start. Computed on read; nothing is
-- stored. Collections keep their own ticks and counts.
--
-- Owner-only: SECURITY INVOKER, takes no user argument and passes only
-- auth.uid(), so row-level security on runs and efforts applies as it does to
-- park_collection_ticks().
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- One new function. Nothing populated is touched.

create function public.park_ticks()
returns table (
  park_id uuid,
  done_at timestamptz
)
language sql
stable
security invoker
set search_path = public
as $$
  select pe.park_id, min(pe.effort_started_at)
    from private.park_efforts_for((select auth.uid())) pe
   where pe.course_status <> 'closed'
   group by pe.park_id;
$$;

comment on function public.park_ticks() is
  'The caller''s own done parks: one row per park with an effort that counts (private.park_efforts_for: a counted '
  'source, not a DNF, counts on boards, an active park) on a course that is not closed, with the earliest such '
  'effort''s start. Independent of collections; the tick on a park card, list row and map pin. Takes no user '
  'argument (decisions § 2986).';

revoke execute on function public.park_ticks() from public, anon;
grant execute on function public.park_ticks() to authenticated, service_role;
