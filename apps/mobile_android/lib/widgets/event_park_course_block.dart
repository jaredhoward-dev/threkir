import 'package:flutter/material.dart';

import '../event_park_course.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../preferences.dart' show formatDistanceForPref;

/// The park course a group run says it runs (issue #1627) on the event
/// screen: "Runs <course>" opening the course, the course's length when the
/// event gives no distance, and its closure. Mirrors the link, length and
/// closure lines of web `EventParkCourse.svelte`; the course times list is
/// not on the phone yet.
class EventParkCourseBlock extends StatelessWidget {
  final EventParkCourse course;
  final double? ownDistanceM;
  final VoidCallback onOpen;

  const EventParkCourseBlock({
    super.key,
    required this.course,
    required this.ownDistanceM,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final distance = eventCourseDistanceM(ownDistanceM, course.distanceM);
    final closure = eventCourseClosure(course);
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
      ],
    );
  }
}
