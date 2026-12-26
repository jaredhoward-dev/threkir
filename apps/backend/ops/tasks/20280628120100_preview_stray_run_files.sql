-- What the stray run file pass would erase, before `run_file_stray_sweep` is
-- armed (decisions § 3408). WRITES NOTHING: private.stray_run_file_counts only
-- counts, so the release's step summary carries the numbers the owner reads
-- before turning the flag on in prod_config.json. The nightly pass writes the
-- same counts to private.stray_run_file_passes from then on.
--
-- runs and photos are the runs and photos nothing names, files their objects,
-- accounts the runners they belong to. The left_* numbers are never touched.
select private.set_ops_task_result(
  jsonb_build_object('dry_run', true) || private.stray_run_file_counts()
);
