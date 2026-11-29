-- One-off scrub of jobs that were already terminal when the
-- `jobs_scrub_terminal_payload` trigger (20280108121455) was created: an
-- `account_deleted` receipt's plaintext `email` and an orphan sweep's
-- `<user_id>/...` `paths`. A no-op `status = status` update fires that
-- trigger, so the scrub has one definition.
--
-- ── Online safety ──
-- Its own file on purpose. In 20280108121455 this UPDATE ran under the
-- SHARE ROW EXCLUSIVE that CREATE TRIGGER holds until commit, which blocks
-- every enqueue, claim and finish for the whole table read. Here the
-- statement takes ROW EXCLUSIVE only, which conflicts with no other writer's
-- table lock, so inserts, claims and finishes proceed during the scan.
--
-- Row locks: only rows that are already terminal and match the predicate.
-- No worker claims or writes a terminal row; the one thing that can touch
-- them is `private.purge_stale_jobs`' delete, which at worst waits for this
-- statement. A row that turns terminal during the scan is scrubbed by the
-- trigger itself.
--
-- Not batched (docs/backend/migration_locks.md § Large backfills): the
-- apply wraps the file in one transaction, so id-range chunks here would not
-- release anything between batches, and the set is small and bounded:
-- terminal rows of three kinds within the 30-day purge window.

update public.jobs
   set status = status
 where status in ('done', 'failed', 'cancelled')
   and (
     (kind = 'lifecycle_email' and payload -> 'email' is not null)
     or (
       kind in ('route_photo_orphan_sweep', 'dm_image_orphan_sweep')
       and jsonb_typeof(payload -> 'paths') = 'array'
       and jsonb_array_length(payload -> 'paths') > 0
     )
   );
