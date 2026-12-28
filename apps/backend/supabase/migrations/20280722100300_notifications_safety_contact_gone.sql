-- Tell a runner that one of their safety contacts is no longer available
-- (decisions § 3508). The trigger that says it is 20280722100500.
--
-- notifications_kind_check is the full list from 20280629150000 plus one kind.
-- notifications is a high-volume table (docs/backend/migration_locks.md), so
-- the widened CHECK is added NOT VALID and validated alone in 20280722100400.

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
      'data_export_failed',
      'policy_notice',
      'data_export_expired',
      'strava_run_removed',
      'payment_returned',
      'safety_contact_gone'
    )
  )
  not valid;
