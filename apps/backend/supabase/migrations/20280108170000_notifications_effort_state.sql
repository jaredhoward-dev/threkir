-- The runner's notice for an admin effort decision (issue #1455 Phase 2,
-- decisions § 2630): two notification kinds, raised by
-- private.set_segment_effort_state (20280108170100).
--
--   'effort_off_board'      one of the runner's catalogue times left the
--       boards (excluded or held for review). The row carries `run_id`, so it
--       links to the run, whose time card says why (state_reason).
--   'effort_back_on_board'  the time is back on the boards.
--
-- No new columns: `run_id` already exists and the reason is on the effort row
-- the runner reads, not copied into the notice. Bell-only by default, like
-- 'park_course_month_closed': neither kind is in the worker's default sets.
--
-- notifications_kind_check is the full list from 20271226011343 plus the two
-- kinds. notifications is a high-volume table (docs/backend/migration_locks.md),
-- so the widened CHECK is added NOT VALID (brief ACCESS EXCLUSIVE, no scan) and
-- validated alone in 20280108170001.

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
      'effort_off_board', 'effort_back_on_board'
    )
  )
  not valid;
