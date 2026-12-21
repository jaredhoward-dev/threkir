-- Store the moving time and splits of every run saved before run_motion
-- existed (issue #1672 B7, decisions § 3123): queues the first page of the
-- run_motion backfill, which the job worker then walks 50 runs at a time.
--
-- The worker that handles `run_motion` must be deployed before this runs: an
-- older one fails the job as an unknown kind and the walk never starts
-- (docs/ops/releasing.md has the order). It calls a function migration
-- 20280320100300 creates, so before that migration the task fails, rolls back
-- and stays pending.
--
-- A run whose stored figures already describe its track is passed over
-- without a download, so a walk that stopped can be started again from the
-- beginning by a new task with this same body.
--
-- `runs` is how many have a track; `stored` how many already have figures.
select private.set_ops_task_result(jsonb_build_object(
  'runs', (select count(*) from public.runs r where r.track_url <> ''),
  'stored', (select count(*) from public.run_motion),
  'queued', public.enqueue_run_motion_backfill()
));
