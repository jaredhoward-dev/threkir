-- Count the runs a catalogue effort re-score would queue (issue #1455,
-- decisions § 2621). WRITES NOTHING: it calls
-- private.requeue_catalogue_effort_rescore in its default dry run, so the
-- release's step summary and private.ops_task_runs carry the number the owner
-- reads before signing off the live run.
--
-- The live run is NOT a task in this tree. It re-queues segment_match for
-- every run holding a catalogue effort, and that pass removes efforts the
-- physics check refuses (board places, records, badge progress people can
-- see), so it lands only as a separate task added in a PR that links the
-- owner's sign-off (docs/ops/catalogue_effort_rescore.md; ops/tasks/README.md
-- "A task gated on a sign-off").
--
-- It reads the function migration 20280108111455 creates, so on a database
-- that migration has not reached the task fails, rolls back and stays pending.
select private.set_ops_task_result(jsonb_build_object(
  'dry_run', true,
  'would_queue', private.requeue_catalogue_effort_rescore(false)
));
