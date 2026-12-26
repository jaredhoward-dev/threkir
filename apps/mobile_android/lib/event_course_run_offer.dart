import 'recurrence.dart' show EventRecurrence, expandInstances;

// private.event_course_times_after() (migration 20280223100300), the window
// run_chose_global_segment (20280628130000) gives a going runner's start: the
// two must stay in step.
const Duration eventCourseRunAfter = Duration(hours: 2);

// private.event_course_times_before(), the same window's lower bound.
const Duration eventCourseRunBefore = Duration(minutes: 30);

/// The occurrence a runner arriving at [now] would be running: the one that
/// has started and whose window is still open. Null when there is none.
DateTime? eventCourseStartedOccurrence(EventRecurrence event, DateTime now) {
  final recent = expandInstances(event, now.subtract(eventCourseRunAfter), now);
  for (final at in recent.reversed) {
    if (now.isBefore(at.add(eventCourseRunAfter))) return at;
  }
  return null;
}

/// Whether an event on a park course offers Run this course (issue #1627):
/// to a runner going to an occurrence, from before its start until the
/// window closes after it. [nextLive] is the next occurrence not called off
/// and [goingNext] the runner's answer for it; [started] is
/// [eventCourseStartedOccurrence] and [goingStarted] whether the runner is
/// going to it and it was not called off.
bool eventCourseRunOffered({
  required DateTime? nextLive,
  required bool goingNext,
  required DateTime? started,
  required bool goingStarted,
  required DateTime now,
}) {
  if (started != null && goingStarted) return true;
  return goingNext &&
      nextLive != null &&
      now.isBefore(nextLive.add(eventCourseRunAfter));
}

/// The idle Run page offers a going runner the group run's course from this
/// long before the start. The event page offers it any time before, because
/// loading it there is the runner's own act, often the day before; the Run
/// page offers it unasked, so only once the next run started is plausibly
/// this one: the travel and warm-up before it, and not a solo run earlier in
/// the day.
const Duration eventCourseRunIdleLead = Duration(hours: 2);

/// Whether the idle Run page offers the course of the occurrence at [start]
/// that the runner is going to: an open course, from [eventCourseRunIdleLead]
/// before the start until the server's window closes after it.
bool eventCourseOfferedOnIdleRun({
  required DateTime start,
  required String courseStatus,
  required DateTime now,
}) =>
    courseStatus == 'open' &&
    !now.isBefore(start.subtract(eventCourseRunIdleLead)) &&
    now.isBefore(start.add(eventCourseRunAfter));

/// The group runs on park courses the runner is going to, as one read of
/// `SocialService.fetchGoingOccurrences` found them: every occurrence that
/// starts from [eventCourseRunAfter] before [readAt] to
/// [eventCourseRunIdleLead] after it, less those called off by then, which
/// the server does not count either (decisions § 3409). Held from the idle Run
/// page so the finished-run summary can answer with no signal.
class GoingCourseRuns {
  const GoingCourseRuns({
    required this.userId,
    required this.readAt,
    required this.runs,
  });

  final String? userId;
  final DateTime readAt;
  final List<({String courseId, DateTime start})> runs;

  /// Whether the server counts a time on [courseId] that [startedAt] as
  /// chosen through a group run (`private.run_chose_global_segment`): the
  /// time started from [eventCourseRunBefore] before an occurrence, that
  /// instant included, to [eventCourseRunAfter] after it, excluded. Null
  /// when this read cannot tell: none in it matches, and it does not reach
  /// every occurrence whose window could hold the time.
  bool? counts({required String courseId, required DateTime startedAt}) {
    for (final run in runs) {
      if (run.courseId == courseId &&
          !startedAt.isBefore(run.start.subtract(eventCourseRunBefore)) &&
          startedAt.isBefore(run.start.add(eventCourseRunAfter))) {
        return true;
      }
    }
    final reached = !startedAt.isBefore(readAt) &&
        !startedAt
            .add(eventCourseRunBefore)
            .isAfter(readAt.add(eventCourseRunIdleLead));
    return reached ? false : null;
  }
}
