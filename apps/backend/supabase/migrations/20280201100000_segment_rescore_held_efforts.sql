-- A course line that moves re-scores every effort stored on it (issue #1588,
-- decisions § 2944, closing the known gap § 2942 left).
--
-- A catalogue load that changes a course's line queues a `segment_match`
-- backfill for its segment. Two lookups decided which stored efforts that
-- re-score reached, and both went by where the run's track lies against the
-- line as it is NOW:
--
--   1. segment_backfill_runs admitted an already-scored run only when its
--      stored extent overlapped the new line padded 50 m;
--   2. the re-score judged only the segments global_segments_in_bbox found
--      near the run's extent (CANDIDATE_PAD_M, 50 m).
--
-- A line correction moves a line at most 15 m, inside both pads. An
-- OpenStreetMap fix is not capped: a re-fetch that moves a line further left
-- a run timed on the old line outside both, so record_segment_match never saw
-- the segment as a candidate and the `ok` effort stayed on the board, timed on
-- a line the course no longer has.
--
-- The fix is the run's own effort, not a wider pad: no pad is wide enough for
-- every fix, and a wider one costs every backfill and every scoring pass.
--
--   1. segment_backfill_runs also admits every run holding an effort on the
--      segment, whatever its extent or recorded distance.
--   2. global_segments_held_by_run (new) answers the segments a run holds an
--      effort on, under the same filters as the candidate lookup (active, its
--      park course not closed). The segment-match Edge Function and the web
--      fallback scorer add them to the bbox candidates, so the matcher judges
--      them and record_segment_match removes an `ok` effort the new line no
--      longer times. A non-ok effort (held, excluded) is kept by that write as
--      before (§ 2626), and a segment whose course is closed stays out of the
--      candidates, so closing a course still removes nothing.
--
-- Function bodies only: no table, index or constraint changes, so no lock
-- beyond the catalog's. The (global_segment_id, run_id) unique index on
-- global_segment_efforts serves the backfill's read, global_segment_efforts_run
-- the per-run one.

-- ─── 1. the backfill admits every run holding an effort on the segment ──────

-- The next batch of a backfill: runs with a stored track, after
-- `p_after_run_id` in id order, that could hold the segment or already do.
-- A run holding an effort on the segment is always admitted, so a line that
-- moved away from where that run went is still judged against it. Otherwise a
-- run already scored once is admitted only when its stored extent overlaps the
-- segment's extent padded by 50 m; a run never scored has no extent yet and is
-- admitted so its track is read once; and a run whose recorded distance is
-- under half the segment's length is skipped: the matcher needs the covered
-- distance within 25 % of the segment's, and no estimator in the tree halves a
-- distance. `p_limit` is clamped to 1..100.
create or replace function public.segment_backfill_runs(
  p_segment_id uuid,
  p_after_run_id uuid default null,
  p_limit integer default 25
)
returns table (run_id uuid)
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_box box;
  v_distance numeric;
begin
  select private.pad_box(private.waypoints_box(gs.waypoints), 50), gs.distance_m
    into v_box, v_distance
    from global_segments gs
   where gs.id = p_segment_id and gs.is_active;
  if v_box is null then
    return;
  end if;

  return query
  select r.id
    from runs r
    left join run_track_extents x on x.run_id = r.id
   where r.track_url is not null
     and r.track_url <> ''
     and r.id > coalesce(p_after_run_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and (r.id in (select e.run_id
                     from global_segment_efforts e
                    where e.global_segment_id = p_segment_id)
          or (r.distance_m >= v_distance * 0.5
              and (x.run_id is null
                   or box(point(x.min_lng, x.min_lat), point(x.max_lng, x.max_lat)) && v_box)))
   order by r.id
   limit least(greatest(coalesce(p_limit, 25), 1), 100);
end;
$$;

revoke execute on function public.segment_backfill_runs(uuid, uuid, integer) from public, anon, authenticated;
grant execute on function public.segment_backfill_runs(uuid, uuid, integer) to service_role;

-- ─── 2. the segments a run already holds an effort on ───────────────────────

-- The active catalogue segments `p_run_id` holds an effort on, in any state,
-- whose park course (if any) is not closed: the filters global_segments_in_bbox
-- applies, so a scorer that adds these to its bbox candidates judges exactly
-- the segments it would have found had the line not moved. Ordered by id.
--
-- The service role (the segment-match job) reads any run; a signed-in caller
-- (the web fallback, owner only) reads only a run of their own, and gets no
-- rows for anyone else's. auth.uid() is null only for the service role here:
-- anon holds no grant.
create or replace function public.global_segments_held_by_run(p_run_id uuid)
returns setof public.global_segments
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select gs.*
    from public.global_segments gs
   where gs.is_active = true
     and gs.id in (select e.global_segment_id
                     from public.global_segment_efforts e
                    where e.run_id = p_run_id
                      and (auth.uid() is null or e.user_id = auth.uid()))
     and not private.global_segment_course_closed(gs.id)
   order by gs.id;
$$;

revoke execute on function public.global_segments_held_by_run(uuid) from public, anon;
grant execute on function public.global_segments_held_by_run(uuid) to authenticated, service_role;
