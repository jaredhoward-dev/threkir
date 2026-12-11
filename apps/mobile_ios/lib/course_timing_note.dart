// The phone-only halves of the run detail course time line (issue #1584,
// decisions § 2922, § 2927): what the recorder writes, and how the phone
// learns that the server's scoring pass has run.

import 'package:core_models/core_models.dart' show MetadataKeys;

/// The backstop for a run the server never says it scored: one whose track
/// it cannot read, a pass that never ran, or a failed read of the signal.
/// This long after the run ended the line stops saying a time is on its way.
const Duration kCourseTimePendingWindow = Duration(hours: 24);

const Duration kCourseScoredReadTimeout = Duration(seconds: 4);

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

/// Whether to treat the run as scored. [serverScored] is the server's own
/// answer (`run_park_courses_scored`), null when it has not been read or the
/// read failed: true ends the wait. So does the web scorer's stamp, since
/// that pass wrote its times too. Otherwise the run is still waiting until
/// [kCourseTimePendingWindow] after its end.
bool courseTimeTreatedAsScored({
  required bool? serverScored,
  required Map<String, dynamic>? metadata,
  required DateTime? endedAt,
  required DateTime now,
}) {
  if (serverScored == true) return true;
  if (metadata?[MetadataKeys.globalSegmentsScoredCount] != null) return true;
  if (endedAt == null) return true;
  return now.difference(endedAt) >= kCourseTimePendingWindow;
}

/// Whether run detail asks the server if the run was scored: only a run the
/// recorder timed on a course can show the pending line.
bool courseTimeNeedsScoredRead(String? timing) =>
    timing == 'started' || timing == 'finished';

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
