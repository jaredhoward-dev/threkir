-- Validates 20280727200000's CHECK in its own transaction (decisions § 3555):
-- SHARE UPDATE EXCLUSIVE, so reads and writes of deleted_items carry on.

set local lock_timeout = '5s';

alter table public.deleted_items validate constraint deleted_items_item_kind_check;
