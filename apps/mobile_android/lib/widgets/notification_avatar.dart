import 'package:core_models/core_models.dart' show NotificationView;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show IdentityAvatar;

/// What a notification is about, for one with nobody behind it.
IconData notificationKindIcon(String kind) => switch (kind) {
      'achievement' => Icons.military_tech,
      'challenge_complete' => Icons.emoji_events_outlined,
      'personal_record' => Icons.timer,
      'workout_reminder' ||
      'plan_update' ||
      'plan_assigned' ||
      'plan_ai_edit' ||
      'plan_adjusted' ||
      'plan_adjustment_reverted' ||
      'plan_change_request' ||
      'plan_change_decision' =>
        Icons.event_note,
      'event_rsvp' ||
      'event_cancel' ||
      'event_updated' ||
      'event_reminder' ||
      'event_waitlist_slot' =>
        Icons.event,
      'race_starting_soon' || 'race_start_moved' => Icons.flag_outlined,
      'course_alert' => Icons.warning_amber_rounded,
      'club_join_request' ||
      'club_join_approved' ||
      'club_verification' ||
      'organiser_dispute' ||
      'club_post' ||
      'group_invite' =>
        Icons.groups_outlined,
      'park_course_report' || 'park_course_month_closed' => Icons.park_outlined,
      'effort_off_board' || 'effort_back_on_board' => Icons.leaderboard_outlined,
      'data_export_ready' => Icons.download_outlined,
      'data_export_failed' => Icons.error_outline,
      'data_export_expired' => Icons.history,
      'strava_run_removed' => Icons.auto_delete_outlined,
      'refund_failed' || 'payment_returned' => Icons.payments_outlined,
      'safety_contact_gone' => Icons.health_and_safety,
      'policy_notice' => Icons.policy_outlined,
      _ => Icons.notifications_none,
    };

/// The circle at the head of a notification row: the person it came from, or
/// an icon for its kind when no person did it (a badge earned, a reminder) or
/// their account is gone. An [IdentityAvatar] with no name would draw "?".
class NotificationAvatar extends StatelessWidget {
  final NotificationView item;
  final double size;

  const NotificationAvatar({super.key, required this.item, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final actor = item.actor;
    if (actor != null) {
      return IdentityAvatar(
        seed: actor.id,
        name: actor.displayName,
        size: size,
        imageUrl: actor.avatarUrl,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: scheme.surfaceContainerHighest,
      foregroundColor: scheme.onSurfaceVariant,
      child: Icon(notificationKindIcon(item.row.kind), size: size / 2),
    );
  }
}
