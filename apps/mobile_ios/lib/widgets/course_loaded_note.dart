import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';
import '../live_course_timing.dart' show FollowedCourse;
import 'course_ends_card.dart' show courseDirectionsLabel, openCourseDirections;
import 'park_course_map.dart' show courseBoxInstruction;

/// What the Run page's route card adds when the route is a park course
/// (issue #1584): one sentence that the course is loaded, the course page's
/// own start-box sentence, and the way to the start by the one directions
/// rule (decisions § 2937), so a runner sent here by Run this course can
/// still get there.
class CourseLoadedNote extends StatelessWidget {
  final FollowedCourse course;

  /// Test seam; production opens the link in the maps app.
  final Future<bool> Function(Uri uri)? launch;

  const CourseLoadedNote({super.key, required this.course, this.launch});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final start = course.geometry.startGate;
    final finish = course.geometry.endGate;
    final boxes = start == null || finish == null
        ? null
        : courseBoxInstruction(
            l10n,
            (start: start, finish: finish),
            hasTurn: course.hasTurn,
            laps: course.laps,
          );
    final directions = course.directions;
    return Column(
      key: const Key('run-course-loaded-note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.check_circle,
              size: 18,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.runCourseLoaded,
                key: const Key('run-course-loaded'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        if (boxes != null) ...[
          const SizedBox(height: 6),
          Text(boxes, key: const Key('run-course-boxes')),
        ],
        if (directions != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('run-course-directions'),
            onPressed: () =>
                openCourseDirections(context, directions.to, launch),
            icon: const Icon(Icons.directions),
            label: Text(
              courseDirectionsLabel(
                l10n,
                directions.end,
                start: l10n.parksEndsGetDirections,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
