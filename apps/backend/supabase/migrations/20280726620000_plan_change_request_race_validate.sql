-- Validates 20280726610000's CHECK in its own transaction (decisions § 3543):
-- SHARE UPDATE EXCLUSIVE, so reads and writes of plan_change_requests carry on.

set local lock_timeout = '5s';

alter table public.plan_change_requests validate constraint plan_change_requests_race_check;
