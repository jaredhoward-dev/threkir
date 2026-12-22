// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';

import '../lib/event_course_run_offer.dart';
import '../lib/recurrence.dart';

void main() {
  final start = DateTime.utc(2026, 12, 15, 23, 30);
  final oneOff = EventRecurrence(startsAt: start, timezone: 'America/New_York');
  final weekly = EventRecurrence(
    startsAt: start,
    freq: RecurrenceFreq.weekly,
    timezone: 'America/New_York',
  );

  test('the window after the start is the two hours the server counts', () {
    expect(eventCourseRunAfter, const Duration(hours: 2));
  });

  group('eventCourseStartedOccurrence', () {
    test('none before the start', () {
      expect(
        eventCourseStartedOccurrence(
            oneOff, start.subtract(const Duration(minutes: 1))),
        isNull,
      );
    });

    test('the occurrence from its start until the window closes', () {
      expect(eventCourseStartedOccurrence(oneOff, start), start);
      expect(
        eventCourseStartedOccurrence(
            oneOff, start.add(const Duration(minutes: 10))),
        start,
      );
      expect(
        eventCourseStartedOccurrence(
            oneOff, start.add(const Duration(minutes: 119))),
        start,
      );
    });

    test('none once the window has closed, to the instant', () {
      expect(
        eventCourseStartedOccurrence(
            oneOff, start.add(const Duration(hours: 2))),
        isNull,
      );
      expect(
        eventCourseStartedOccurrence(oneOff, start.add(const Duration(days: 9))),
        isNull,
      );
    });

    test("a weekly run's occurrence that started ten minutes ago", () {
      final second = start.add(const Duration(days: 7));
      expect(
        eventCourseStartedOccurrence(
            weekly, second.add(const Duration(minutes: 10))),
        second,
      );
      expect(
        eventCourseStartedOccurrence(
            weekly, second.add(const Duration(hours: 3))),
        isNull,
      );
    });
  });

  group('eventCourseRunOffered', () {
    final now = DateTime.utc(2026, 12, 15, 12);

    bool offered({
      DateTime? nextLive,
      bool goingNext = false,
      DateTime? started,
      bool goingStarted = false,
    }) =>
        eventCourseRunOffered(
          nextLive: nextLive,
          goingNext: goingNext,
          started: started,
          goingStarted: goingStarted,
          now: now,
        );

    test('going to an occurrence still ahead', () {
      final next = now.add(const Duration(days: 3));
      expect(offered(nextLive: next, goingNext: true), isTrue);
      expect(offered(nextLive: next), isFalse);
    });

    test('going to the occurrence that started inside the window', () {
      final started = now.subtract(const Duration(minutes: 10));
      expect(offered(started: started, goingStarted: true), isTrue);
      expect(offered(started: started), isFalse);
    });

    test('a late arrival going only to next week is still offered it', () {
      expect(
        offered(
          nextLive: now.add(const Duration(days: 7)),
          goingNext: true,
          started: now.subtract(const Duration(minutes: 10)),
        ),
        isTrue,
      );
    });

    test("a finished one-off is not offered: its start is the fallback "
        "'next' and its window has closed", () {
      expect(
        offered(
            nextLive: now.subtract(const Duration(days: 30)), goingNext: true),
        isFalse,
      );
      expect(offered(goingNext: true), isFalse);
      expect(offered(goingStarted: true), isFalse);
    });
  });

  group('eventCourseOfferedOnIdleRun', () {
    final start = DateTime.utc(2026, 12, 21, 18);
    bool offered(Duration fromStart, {String status = 'open'}) =>
        eventCourseOfferedOnIdleRun(
            start: start, courseStatus: status, now: start.add(fromStart));

    test('from two hours before the start until two hours after', () {
      expect(offered(const Duration(hours: -2, minutes: -1)), isFalse);
      expect(offered(const Duration(hours: -2)), isTrue);
      expect(offered(Duration.zero), isTrue);
      expect(offered(const Duration(hours: 1, minutes: 59)), isTrue);
      expect(offered(const Duration(hours: 2)), isFalse);
    });

    test('an open course only', () {
      expect(offered(Duration.zero, status: 'seasonal'), isFalse);
      expect(offered(Duration.zero, status: 'closed'), isFalse);
    });
  });
}
