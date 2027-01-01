-- Strava's notices by activity, for private.run_is_news (20280817100300), which
-- asks for one on every imported Strava run. "C" so that a prefix is a range.
--
-- Locks (docs/backend/migration_locks.md): one plain build under SHARE, alone
-- in its file, on a table that keeps 30 days of notices.
create index if not exists webhook_events_strava_activity
  on public.webhook_events (event_id collate "C")
  where provider = 'strava';
