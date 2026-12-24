-- What `jobs` needs for runs in Recently deleted (issue #1684 P3.6, decisions
-- § 3224): the `run_file_erase` kind, and the trigger that keeps a restore from
-- queueing work.
--
-- In a file of its own because a live run save holds `runs` while its triggers
-- insert into `jobs`: a transaction holding this ACCESS EXCLUSIVE lock and then
-- asking for `runs` deadlocks with it (docs/backend/migration_locks.md § One
-- table per migration). The wider CHECK is NOT VALID here and validated in
-- 20280501090100.

alter table public.jobs drop constraint jobs_kind_chk;
alter table public.jobs add constraint jobs_kind_chk check (
  kind in (
    'map_match', 'token_refresh', 'strava_event', 'photo_process',
    'notification_email', 'lifecycle_email', 'safety_email', 'web_push',
    'weekly_digest', 'native_push', 'lifecycle_drip', 'route_photo_process',
    'club_photo_process', 'safety_sms', 'data_export', 'export_blob_reap',
    'distance_recompute', 'security_email', 'route_photo_orphan_sweep',
    'segment_match', 'club_verification_email', 'dm_image_process',
    'dm_image_orphan_sweep', 'duration_repair', 'health_hr_erase',
    'course_line_survey', 'club_logo_orphan_sweep', 'run_climb', 'run_motion',
    'run_file_erase'
  )
) not valid;

-- From 20280331110000_requeue_lost_jobs.sql, plus run_file_erase: it reads its
-- list again each time, so a second run finds only what is left.
create or replace function private.job_repeatable(p_kind text)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select case
    when p_kind in (
      'map_match', 'token_refresh', 'strava_event',
      'photo_process', 'route_photo_process', 'club_photo_process',
      'notification_email', 'lifecycle_email', 'safety_email', 'safety_sms',
      'security_email', 'club_verification_email', 'web_push', 'native_push',
      'data_export', 'export_blob_reap', 'route_photo_orphan_sweep',
      'dm_image_process', 'dm_image_orphan_sweep', 'club_logo_orphan_sweep',
      'distance_recompute', 'duration_repair', 'run_climb', 'run_motion',
      'health_hr_erase', 'segment_match', 'course_line_survey', 'run_file_erase'
    ) then true
    when p_kind in ('weekly_digest', 'lifecycle_drip') then false
    else false
  end;
$$;

-- One gate on each table instead of a check in every function that announces
-- something, so one written later is quiet too.
create or replace function private.skip_while_restoring_run()
returns trigger
language plpgsql
set search_path = ''
as $$ begin return null; end; $$;

revoke execute on function private.skip_while_restoring_run() from public, anon, authenticated, service_role;

create trigger jobs_a_quiet_restore
  before insert on public.jobs
  for each row when (current_setting('threkir.restoring_run', true) in ('on', 'rows'))
  execute function private.skip_while_restoring_run();
