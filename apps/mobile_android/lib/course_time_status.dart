import 'package:core_models/core_models.dart' show MetadataKeys;

import 'l10n/gen/app_localizations.dart';
import 'park_courses.dart' show RunParkCourseTime;

// The one line run detail shows the owner about a park course time that is
// not there yet (issue #1584, decisions § 2922). Pure, and a parity pair with
// `apps/web/src/lib/parks/course_time_status.ts`.

const List<String> kCourseTimingValues = ['not_started', 'started', 'finished'];

enum CourseTimeStatus { none, pending, notStarted }

/// `runs.metadata.course_timing`, or null when absent or not a known value.
String? readCourseTiming(Object? metadata) {
  if (metadata is! Map) return null;
  final value = metadata[MetadataKeys.courseTiming];
  return kCourseTimingValues.contains(value) ? value as String : null;
}

/// [timing] is what the recorder wrote when the run stopped, null for a run
/// on no course; [read] that the run's park course times and attempts have
/// been read; [scored] that the matcher has scored the run. A time in [times]
/// that is `unclaimed`, or that the runner added to the board, is on a course
/// the run did not choose, so it never answers for the one it did (§ 3172,
/// § 3404).
CourseTimeStatus courseTimeStatus({
  required String? timing,
  required bool read,
  required bool scored,
  required List<RunParkCourseTime> times,
  required int attempts,
}) {
  if (timing == null || !read) return CourseTimeStatus.none;
  if (times.any((t) => !t.unclaimed && !t.addedByRunner) || attempts > 0) {
    return CourseTimeStatus.none;
  }
  if (timing == 'not_started') return CourseTimeStatus.notStarted;
  return scored ? CourseTimeStatus.none : CourseTimeStatus.pending;
}

String? courseTimeLine(CourseTimeStatus status, AppLocalizations l10n) =>
    switch (status) {
      CourseTimeStatus.pending => l10n.runDetailCourseTimePending,
      CourseTimeStatus.notStarted => l10n.runDetailCourseTimeNotStarted,
      CourseTimeStatus.none => null,
    };

/// What tells a finished re-score from a queued one: `server_matched_at` on
/// the run's efforts, by effort id. Every pass rewrites it on each effort it
/// times again and deletes the efforts it refuses, while `counts_on_boards`
/// reads the run's live activity type and turns true before the pass has run
/// (decisions § 3369).
bool courseStampsChanged(
  Map<String, String?> before,
  Map<String, String?> now,
) =>
    before.length != now.length ||
    before.keys.any((id) => !now.containsKey(id) || now[id] != before[id]);
