// The phone-only halves of the run detail course time line (issue #1584,
// decisions § 2922): what the recorder writes, and when "pending" stops being
// believable on a client that cannot see the server's scoring job.

import 'package:core_models/core_models.dart' show MetadataKeys;

/// How long after a run ended its course time can still be called pending.
const Duration kCourseTimePendingWindow = Duration(hours: 24);

/// While run detail says a course time is pending it reads the run's times
/// and attempts again this often, at most [kCourseTimeRecheckCap] times (ten
/// minutes), so the line keeps its promise without reopening the screen.
const Duration kCourseTimeRecheckInterval = Duration(seconds: 30);
const int kCourseTimeRecheckCap = 20;

/// The `metadata.course_timing` value the recorder writes at the final save;
/// null when no course was loaded for live timing.
String? liveCourseTimingValue({
  required bool loaded,
  required bool started,
  required bool finished,
}) {
  if (!loaded) return null;
  if (finished) return 'finished';
  return started ? 'started' : 'not_started';
}

/// Whether to treat the run as scored. The phone has no signal that the
/// server's job ran, so it takes the web scorer's stamp when the run carries
/// one, and otherwise stops waiting [kCourseTimePendingWindow] after the end.
bool courseTimeTreatedAsScored({
  required Map<String, dynamic>? metadata,
  required DateTime? endedAt,
  required DateTime now,
}) {
  if (metadata?[MetadataKeys.globalSegmentsScoredCount] != null) return true;
  if (endedAt == null) return true;
  return now.difference(endedAt) >= kCourseTimePendingWindow;
}

/// When the run ended on the wall clock, for [courseTimeTreatedAsScored].
/// `Run.duration` leaves out the time the recording was paused, so start plus
/// duration is early by the pauses; the last fix's own time is not. The later
/// of the two, since a track may be unloaded or carry no times.
DateTime courseRunEndedAt({
  required DateTime startedAt,
  required Duration duration,
  DateTime? lastFixAt,
}) {
  final byDuration = startedAt.add(duration);
  if (lastFixAt == null || !lastFixAt.isAfter(byDuration)) return byDuration;
  return lastFixAt;
}
