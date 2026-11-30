-- Re-document deletion_audit_log.third_party_outcomes for the reordered
-- delete-account.
--
-- 20270714000001 described `not_reached` as an `apple_revoke`-only value. Since
-- then delete-account runs every irreversible third-party call last, after all
-- the abortable cleanup steps and just before the auth-user delete, and every
-- outcome key starts at `not_reached` (functions/delete-account/index.ts,
-- `ThirdPartyOutcomes` in lib.ts). So `not_reached` can appear on any key: an
-- audit row from a deletion that aborted in a cleanup step carries it on all
-- six. Once the calls start nothing returns early, so a row whose calls ran
-- has `ok | skipped | failed` on every key.
--
-- Comment only; no data or behaviour change.
--
-- Locks (docs/backend/migration_locks.md): COMMENT ON COLUMN takes SHARE
-- UPDATE EXCLUSIVE on deletion_audit_log, catalogue-only, held to commit; it
-- doesn't block reads or the audit inserts.

comment on column public.deletion_audit_log.third_party_outcomes is
  'Structured per-third-party cleanup outcomes recorded by delete-account. '
  'Keys: strava_deauth, garmin_deauth, revenuecat_delete, fcm_remove, '
  'stripe_connect_delete, apple_revoke. Values: ok (call succeeded) | '
  'skipped (nothing to clean, no recipient notification needed) | failed '
  '(call raised) | not_reached (the deletion aborted in an earlier cleanup '
  'step, before the third-party calls, which all run last). An aborted '
  'deletion has not_reached on every key; once the calls start, each key '
  'gets ok, skipped or failed. Null, or fewer keys, only on rows written '
  'before those keys existed. Evidence trail for GDPR Art 17(2).';
