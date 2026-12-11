import 'package:core_models/core_models.dart' show MetadataKeys;

import 'l10n/gen/app_localizations.dart';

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
/// been read; [scored] that the matcher has scored the run.
CourseTimeStatus courseTimeStatus({
  required String? timing,
  required bool read,
  required bool scored,
  required int times,
  required int attempts,
}) {
  if (timing == null || !read) return CourseTimeStatus.none;
  if (times > 0 || attempts > 0) return CourseTimeStatus.none;
  if (timing == 'not_started') return CourseTimeStatus.notStarted;
  return scored ? CourseTimeStatus.none : CourseTimeStatus.pending;
}

String? courseTimeLine(CourseTimeStatus status, AppLocalizations l10n) =>
    switch (status) {
      CourseTimeStatus.pending => l10n.runDetailCourseTimePending,
      CourseTimeStatus.notStarted => l10n.runDetailCourseTimeNotStarted,
      CourseTimeStatus.none => null,
    };
