-- A page of a results list stops at its rows (decisions § 3511).
--
-- Web and phone read a race's results from event_results_redacted a page at a
-- time, `where event_id = $1 and instance_start = $2 [and id > $3] order by id
-- limit 1000`. No index held that order: the three that start with
-- (event_id, instance_start) go on to rank, user_id and bib. So each page read
-- every result after its cursor, sorted them, and ran the row policy and
-- private.event_result_withheld_columns on each before the limit applied. This
-- index returns the rows in page order, so the limit ends the scan.
--
-- Not redundant: no index of the table has this one as a prefix. None is
-- dropped: (…, user_id) and (…, bib) are unique constraints and the upserts'
-- arbiters, and (…, rank) is not a prefix of this one.
--
-- Lock: SHARE on event_results for one pass over the table, alone in its file
-- (docs/backend/migration_locks.md). Results cannot be filed during the build;
-- they can be read. CONCURRENTLY cannot run in the transaction a migration is
-- applied in.

create index if not exists event_results_instance_walk
  on public.event_results (event_id, instance_start, id);
