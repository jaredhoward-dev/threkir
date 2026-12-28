-- Finds a decider inside runs in Recently deleted, so deleting any account does
-- not read every trashed run (decisions § 3538). Only a run that held a decision
-- is in it.
--
-- Alone in its file: CREATE INDEX takes SHARE on deleted_items for one pass
-- over at most 29 days of rows (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create index deleted_items_effort_deciders
  on public.deleted_items
  using gin ((internal -> 'private.segment_effort_state_log') jsonb_path_ops)
  where item_kind = 'run' and internal ? 'private.segment_effort_state_log';
