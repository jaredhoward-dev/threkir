-- Work out again the splits stored before a row named the distance they are
-- scaled to (decisions § 3262, migration 20280525100000). The body is
-- 20280331100100's: the walk reads every run with a track and passes over one
-- whose figures already describe its track and distance. When that task ran in
-- the same release its first page is still queued, `queued` is false here and
-- the one walk covers both.
--
-- `unread` is how many stored rows name no distance and need one.
select private.set_ops_task_result(jsonb_build_object(
  'stored', (select count(*) from public.run_motion),
  'unread', (select count(*) from public.run_motion m join public.runs r on r.id = m.run_id
              where r.source in ('app', 'watch') and m.axis_distance_m is null),
  'queued', public.enqueue_run_motion_backfill()
));
