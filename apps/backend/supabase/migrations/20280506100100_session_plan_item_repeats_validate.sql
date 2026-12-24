-- Validates the CHECKs from 20280506100000 in their own transaction, so the
-- scan holds no blocking lock (docs/backend/migration_locks.md).
alter table public.session_plan_items validate constraint session_plan_items_repeats_check;
alter table public.session_plan_items validate constraint session_plan_items_rest_s_check;
alter table public.session_plan_items validate constraint session_plan_items_side_order_check;
alter table public.session_plan_items validate constraint session_plan_items_rest_repeats_check;
