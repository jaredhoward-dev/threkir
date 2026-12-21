-- The `run_motion` job kind (issue #1672 B7, decisions § 3123): the worker
-- reads a run's stored track and stores its moving time and per-km and
-- per-mile splits in run_motion.
--
-- `drop` + `add ... not valid` with no same-file validate, as 20280303100000:
-- `jobs` is a guarded table and a strict-superset widen can only confirm what
-- the narrower CHECK enforced (docs/backend/migration_locks.md). Alone in its
-- file so no other table's lock is held with it.

alter table public.jobs
  drop constraint jobs_kind_chk;
alter table public.jobs
  add constraint jobs_kind_chk
  check (
    kind in (
      'map_match', 'token_refresh', 'strava_event', 'photo_process',
      'notification_email', 'lifecycle_email', 'safety_email', 'web_push',
      'weekly_digest', 'native_push', 'lifecycle_drip', 'route_photo_process',
      'club_photo_process', 'safety_sms', 'data_export', 'export_blob_reap',
      'distance_recompute', 'security_email', 'route_photo_orphan_sweep',
      'segment_match', 'club_verification_email', 'dm_image_process',
      'dm_image_orphan_sweep', 'duration_repair', 'health_hr_erase',
      'course_line_survey', 'club_logo_orphan_sweep', 'run_climb', 'run_motion'
    )
  )
  not valid;
