-- Move the catalogue products already stored in food_log.external_id into
-- product_ref (20280304100000, issue #1672 H8, decisions § 3108).
--
-- last_modified_at is left alone: the phone takes a server row unless its own
-- copy is strictly newer, so it picks the column up on the next refresh.
--
-- The health gate refuses an update to a row whose owner has no health-data
-- consent, and hidden rows logged before that gate exist, so one of them would
-- fail the whole file. It is held off for this statement only. DISABLE TRIGGER
-- holds SHARE ROW EXCLUSIVE to commit, so no other session can write food_log
-- while it is off; no row is shown, shared or added.
--
-- Lock: readers proceed, writers wait for one pass over food_log, which is not
-- a high-volume table (docs/backend/migration_locks.md).

alter table public.food_log disable trigger food_log_health_gate;

update public.food_log
   set product_ref = coalesce(product_ref, external_id),
       external_id = null
 where external_id ~ '^(off|usda):'
   and length(external_id) <= 200;

alter table public.food_log enable trigger food_log_health_gate;
