import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show IdentityAvatar;

import '../event_park_course.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../preferences.dart' show formatDistanceForPref, formatEffortTime;
import '../runner_handle.dart';
import 'error_state.dart';

/// The park course a group run says it runs (issue #1627) on the event
/// screen: "Runs <course>" opening the course, the course's length when the
/// event gives no distance, and its closure. Mirrors the link, length and
/// closure lines and the "Course times from this run" list of web
/// `EventParkCourse.svelte`. The screen reads the times and passes them in:
/// null while they load.
class EventParkCourseBlock extends StatelessWidget {
  final EventParkCourse course;
  final double? ownDistanceM;
  final VoidCallback onOpen;

  /// The occurrence's course times with each runner's name and photo as the
  /// screen's profile read returned them; null while they load.
  final List<({EventCourseTime time, String? name, String? avatarUrl})>? times;
  final bool timesFailed;

  /// Reads the course times again after a failed read.
  final VoidCallback onRetryTimes;
  final void Function(String runId)? onOpenRun;

  /// Loads the course into the recorder; the screen passes it for a runner
  /// going to the run. Never offered while the course is closed.
  final VoidCallback? onRun;
  final bool runBusy;

  /// False while the page fills another button, so Run this course is
  /// outlined (issue #1631 rule 6).
  final bool runFilled;

  const EventParkCourseBlock({
    super.key,
    required this.course,
    required this.ownDistanceM,
    required this.onOpen,
    required this.onRetryTimes,
    this.times = const [],
    this.timesFailed = false,
    this.onOpenRun,
    this.onRun,
    this.runBusy = false,
    this.runFilled = true,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final distance = eventCourseDistanceM(ownDistanceM, course.distanceM);
    final closure = eventCourseClosure(course);
    final Widget runIcon = runBusy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.directions_run);
    final muted = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final closureText = switch (closure) {
      null => null,
      EventCourseClosed() => l10n.eventCourseClosed,
      EventCourseSeasonal(reopens: final day?) =>
        l10n.eventCourseSeasonalReopens(
          formatDateMed(
            DateTime(day.year, day.month, day.day),
            localeToTag(Localizations.localeOf(context)),
          ),
        ),
      EventCourseSeasonal() => l10n.eventCourseSeasonal,
    };
    return Column(
      key: const Key('event-park-course'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          key: const Key('event-park-course-link'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.park_outlined),
          title: Text(l10n.eventCourseRuns(course.name)),
          subtitle: Text(course.parkName),
          trailing: const Icon(Icons.chevron_right),
          onTap: onOpen,
        ),
        if (distance != null)
          Text(
            l10n.eventCourseDistance(formatDistanceForPref(distance)),
            key: const Key('event-park-course-distance'),
            style: theme.textTheme.bodyMedium,
          ),
        if (closureText != null) ...[
          const SizedBox(height: 8),
          Text(
            closureText,
            key: const Key('event-park-course-closure'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        if (onRun != null && closure == null) ...[
          const SizedBox(height: 8),
          if (runFilled)
            FilledButton.icon(
              key: const Key('event-park-course-run'),
              onPressed: runBusy ? null : onRun,
              icon: runIcon,
              label: Text(l10n.parksRunThisCourse),
            )
          else
            OutlinedButton.icon(
              key: const Key('event-park-course-run'),
              onPressed: runBusy ? null : onRun,
              icon: runIcon,
              label: Text(l10n.parksRunThisCourse),
            ),
        ],
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text(l10n.eventCourseTimesTitle,
              style: theme.textTheme.titleSmall),
        ),
        const SizedBox(height: 4),
        if (timesFailed)
          AppErrorState.inline(
            key: const Key('event-course-times-failed'),
            message: l10n.eventCourseTimesFailed,
            onRetry: onRetryTimes,
          )
        else if (times == null)
          Text(l10n.eventCourseTimesLoading, style: muted)
        else if (times!.isEmpty)
          Text(l10n.eventCourseTimesEmpty,
              key: const Key('event-course-times-empty'), style: muted)
        else
          for (final (:time, :name, :avatarUrl) in times!)
            _timeRow(context, l10n, time, name, avatarUrl),
      ],
    );
  }

  Widget _timeRow(BuildContext context, AppLocalizations l10n,
      EventCourseTime time, String? name, String? avatarUrl) {
    final shown = name ??
        runnerHandle(time.userId,
            handle: l10n.liveRunnerHandle,
            anonymous: l10n.liveRunnerAnonymous);
    return ListTile(
      key: ValueKey('event-course-time-${time.effortId}'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: IdentityAvatar(
          seed: time.userId, name: shown, imageUrl: avatarUrl, size: 32),
      title: Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text(formatEffortTime(time.seconds.roundToDouble()),
          style: Theme.of(context).textTheme.titleSmall),
      onTap: onOpenRun == null ? null : () => onOpenRun!(time.runId),
    );
  }
}
