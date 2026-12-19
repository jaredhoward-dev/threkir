-- Tell someone when the export they asked for could not be made (issue #1638,
-- decisions § 3017).
--
-- Only a finished export was announced. Someone who was told "you can close the
-- app" and whose build then failed heard nothing, and found out by going back
-- to look. The notice points at the Account page, which says why.
--
-- notifications_kind_check is the full list from 20280108170000 plus one kind.
-- notifications is a high-volume table (docs/backend/migration_locks.md), so
-- the widened CHECK is added NOT VALID and validated alone in 20280223100001.

alter table notifications drop constraint notifications_kind_check;
alter table notifications
  add constraint notifications_kind_check
  check (
    kind in (
      'kudos', 'comment', 'comment_reply', 'follow',
      'event_rsvp', 'event_cancel', 'plan_update', 'message',
      'club_post', 'run_completed', 'event_reminder', 'plan_assigned',
      'achievement', 'challenge_complete', 'content_hidden',
      'data_export_ready', 'refund_failed', 'event_waitlist_slot',
      'follow_request',
      'reaction', 'comment_like', 'mention',
      'workout_reminder',
      'plan_ai_edit',
      'personal_record',
      'club_join_request', 'club_join_approved', 'event_updated',
      'plan_change_request', 'plan_change_decision',
      'club_verification',
      'race_starting_soon', 'race_start_moved',
      'course_alert',
      'organiser_dispute',
      'park_course_report',
      'group_invite',
      'park_course_month_closed',
      'effort_off_board', 'effort_back_on_board',
      'data_export_failed'
    )
  )
  not valid;

-- The failed half of notify_data_export_ready (20270607_001), with the same
-- stamp, so a redelivered job cannot say it twice.
create or replace function notify_data_export_failed(p_export_job_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row data_export_jobs;
begin
  select * into v_row
  from data_export_jobs
  where id = p_export_job_id
  for update;

  if not found
     or v_row.status <> 'failed'
     or v_row.notified_at is not null then
    return false;
  end if;

  insert into notifications (user_id, kind)
  values (v_row.user_id, 'data_export_failed');

  update data_export_jobs
  set notified_at = now()
  where id = p_export_job_id;

  return true;
end;
$$;

revoke execute on function notify_data_export_failed(uuid) from public, anon, authenticated;
grant execute on function notify_data_export_failed(uuid) to service_role;

comment on function notify_data_export_failed(uuid) is
  'Announce an export that could not be made to the person who asked: one '
  'notifications row of kind data_export_failed, stamped notified_at in the '
  'same statement. Refuses a row that has not failed or was already announced. '
  'service_role only, like notify_data_export_ready.';
