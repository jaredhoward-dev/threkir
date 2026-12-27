-- A Strava revoke that was asked for and not confirmed is kept on the
-- disconnected link (decisions § 3380).
--
-- A Disconnect drops our tokens whether or not Strava answers, so when Strava
-- does not confirm the revoke, only the runner can end the app's access. The
-- answer that says so used to reach nobody if the tab or the app that asked had
-- closed. `strava-import` stamps the row; both Integrations pages read it, and
-- it is cleared once the runner has closed the notice, or connects again.
--
-- The table-level grants (20270408_001) and the owner-only policy already cover
-- a new column: the runner reads and clears their own.
--
-- Lock: a nullable column with no default, so ACCESS EXCLUSIVE on
-- `integrations` for a catalogue change only (docs/backend/migration_locks.md).

alter table public.integrations
  add column if not exists revoke_unconfirmed_at timestamptz;

comment on column public.integrations.revoke_unconfirmed_at is
  'When a disconnect dropped our tokens without the provider confirming it '
  'ended the app''s access. NULL once the runner has been told, or connects '
  'again. Decisions § 3380.';
