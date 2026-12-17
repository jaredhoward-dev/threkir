-- Re-check the route attempts recorded before the route coverage measure
-- (issue #1636 § 11, decisions § 3011): queue every route that has a linked
-- run with a stored track, so segment-match scores how much of the route each
-- of those runs covered and times the route's segments by position, one
-- batch of runs per job.
--
-- It must run after the segment-match function that reads the
-- `{coverage_route_id}` payload is live. It calls
-- private.enqueue_route_coverage_backfill(), which migration 20280216110000
-- creates, so on a database that migration has not reached the task fails,
-- rolls back and stays pending; the release that applies the migration
-- deploys the functions before its sync runs this. A job worker that predates
-- the payload refuses the jobs, and finish_job queues them again until a newer
-- one takes them; docs/ops/releasing.md has the order (worker first).
--
-- No run loses its link. Until a run is scored it ranks on no route; once
-- scored, a run that did not cover its route stays linked and stops ranking,
-- and a segment time the run did not earn by position is removed. The
-- catalogue efforts are not touched. A route already queued is returned
-- rather than queued twice, so the task is safe to follow a dry run.
select private.set_ops_task_result(jsonb_build_object(
  'routes', private.enqueue_route_coverage_backfill()
));
