import 'recurrence.dart' show EventRecurrence, expandInstances;

// private.event_course_times_after() (migration 20280223100300), the window
// run_chose_global_segment (20280225100000) gives a going runner's start: the
// two must stay in step.
const Duration eventCourseRunAfter = Duration(hours: 2);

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
