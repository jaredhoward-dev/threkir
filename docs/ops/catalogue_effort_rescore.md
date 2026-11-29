# Runbook: re-scoring stored catalogue efforts under the physics check

Migration `20280108111455` (issue #1455, decisions § 2621) created
`private.requeue_catalogue_effort_rescore(p_apply boolean default false,
p_batch_size int default 1000)`. It queues one `segment_match` job for every
run that has a track and holds a catalogue effort (`global_segment_efforts`),
so the `segment-match` Edge Function scores the run again with the physics
check (`globalSegmentEffortPhysicsRefusal`, decisions § 2616) under the run's
current activity type.

Two sets of efforts need it, and nothing else reaches them:

- every effort scored before the physics check existed;
- the ride-checked efforts of a run whose owner changed its activity type
  before `20280108081455` started queueing a job on that change. The on-foot
  boards (§ 2617) count those efforts without the on-foot check ever having
  read them.

**This takes efforts off the boards.** Every pass of `record_segment_match`
deletes the run's effort on any candidate the pass did not time, so a refused
effort is removed, and with it a board place, a season record or badge
progress someone can see. That is why it waits on the owner. Nothing calls the
function on `db push`, no API role can execute it, and its pgTAP suite
(`catalogue_effort_rescore_test.sql`) fails if any function, trigger or cron
job in the database starts calling it.

## What the function does

- Walks the runs that hold an effort by run id, in keyset batches of
  `p_batch_size` (1 to 10000), so no single statement reads or inserts more
  than one batch.
- **Dry run (the default):** writes nothing and returns how many jobs a live
  run would queue. A run that already has a `segment_match` job queued is not
  counted.
- **Live run (`p_apply => true`):** inserts the jobs the triggers insert: kind
  `segment_match`, payload `{run_id}`, the owner's tier-aware
  `job_scheduled_at_for_user`, `on conflict do nothing`. The
  `jobs_dedupe_segment_match` index absorbs a run already queued, so a second
  live run while the jobs wait queues nothing. Returns the number queued.
- A run with no track is skipped: the job would score nothing and leave its
  efforts as they are.
- An effort on a closed course stays as it was: no writer touches one
  (decisions § 2465).

## Order of operations

1. **Preview.** The committed task
   `apps/backend/ops/tasks/20280108111455_preview_catalogue_effort_rescore.sql`
   calls the dry run and records `{"dry_run": true, "would_queue": N}` in
   `private.ops_task_runs` and the release's step summary. It runs once, on
   the first backend release that carries the migration (a `dry_run` dispatch
   of Release Backend shows the same number without recording it).
2. **Sign-off.** The owner reads `would_queue` and approves on the #1455
   thread. Each job downloads one track and runs the matcher, so N jobs is N
   worker passes; the worker drains them at its usual pace.
3. **Live run.** Open a PR that adds a new task, for example
   `apps/backend/ops/tasks/<YYYYMMDDHHMMSS>_rescore_catalogue_efforts.sql`,
   with the sign-off link in the PR body:

   ```sql
   -- Re-score every run holding a catalogue effort under the physics check
   -- (decisions § 2621). Signed off: <link to the owner's approval>.
   select private.set_ops_task_result(jsonb_build_object(
     'queued', private.requeue_catalogue_effort_rescore(true)
   ));
   ```

   Merging it is what runs it: the next backend release's "Sync production
   state" step runs the task once, in its own transaction, and records the
   count (apps/backend/ops/tasks/README.md, "A task gated on a sign-off").
   Do not paste the call into the SQL Editor (decisions § 2430).
4. **Check.** The worker drains the jobs. The count still queued:

   ```sql
   select count(*) from jobs where kind = 'segment_match' and status = 'queued';
   ```

   A refused effort's reason is in the `segment-match` function log.

## Undo

There is none, and none is wanted: a removed effort is one the physics check
refuses today, and the next pass would refuse it again. An effort removed in
error points at the check, not at this run; fix the rule (the `segments` pair
and its fixture) and re-score the affected runs, by this function or by the
one-run rebuild in
[derived_state.md](../backend/derived_state.md#global_segment_efforts-catalogue-efforts-and-run_track_extents).
