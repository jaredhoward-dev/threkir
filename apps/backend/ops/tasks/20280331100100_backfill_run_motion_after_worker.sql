-- Queue the moving time and splits backfill again (decisions § 3164).
-- backend@1.0.57 ran 20280320100500 while the deployed worker had no
-- `run_motion` handler, so its first page failed as an unknown kind and the
-- walk never started. The body is that task's.
--
-- The walk reads every run with a track and passes over one whose figures
-- already describe it, so it also covers the runs saved, and the tracks
-- uploaded again, since that release. It awards and announces nothing.
--
-- `runs` is how many have a track; `stored` how many already have figures.
select private.set_ops_task_result(jsonb_build_object(
  'runs', (select count(*) from public.runs r where r.track_url <> ''),
  'stored', (select count(*) from public.run_motion),
  'queued', public.enqueue_run_motion_backfill()
));
