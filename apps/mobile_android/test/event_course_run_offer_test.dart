// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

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

  group("the server's window", () {
    final sql = [
      for (final f in Directory('../backend/supabase/migrations')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.sql'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path)))
        f.readAsStringSync(),
    ];

    /// The body of the newest definition of private.[name].
    String newest(String name) {
      final definition = RegExp(
        r'create (?:or replace )?function private\.' +
            name +
            r'\(.*?\$\$(.*?)\$\$',
        dotAll: true,
      );
      return [for (final s in sql) ...definition.allMatches(s)].last.group(1)!;
    }

    Duration interval(String name) {
      final m = RegExp(r"interval '(\d+) (minutes?|hours?)'")
          .firstMatch(newest(name))!;
      final n = int.parse(m.group(1)!);
      return m.group(2)!.startsWith('hour')
          ? Duration(hours: n)
          : Duration(minutes: n);
    }

    test('has the bounds the phone holds', () {
      expect(eventCourseRunBefore, interval('event_course_times_before'));
      expect(eventCourseRunAfter, interval('event_course_times_after'));
    });

    test('takes its first instant and not its last, as the phone does', () {
      final rule = newest('run_chose_global_segment')
          .replaceAll(RegExp(r'\s+'), ' ');
      expect(
          rule,
          contains('>= a.instance_start - '
              'private.event_course_times_before()'));
      expect(
          rule,
          contains('< a.instance_start + '
              'private.event_course_times_after()'));
      expect(rule, contains("a.status = 'going'"));
    });

    test('leaves out a run called off before the time, as the going list does',
        () {
      final rule = newest('run_chose_global_segment')
          .replaceAll(RegExp(r'\s+'), ' ');
      expect(
          rule,
          contains('and not exists ( select 1 from public.event_exceptions x '
              'where x.event_id = a.event_id '
              'and x.instance_start = a.instance_start '
              'and x.cancelled_at <= coalesce(p_started_at, r.started_at) )'));
    });
  });

  group('GoingCourseRuns.counts', () {
    const tick = Duration(milliseconds: 1);
    bool? counts(DateTime startedAt,
            {DateTime? readAt, String courseId = 'c1'}) =>
        GoingCourseRuns(
          userId: 'u1',
          readAt: readAt ?? start.subtract(const Duration(hours: 1)),
          runs: [(courseId: 'c1', start: start)],
        ).counts(courseId: courseId, startedAt: startedAt);

    test('from 30 minutes before the start, to the instant', () {
      final opens = start.subtract(const Duration(minutes: 30));
      expect(counts(opens), isTrue);
      expect(counts(opens.subtract(tick)), isFalse);
    });

    test('until 2 hours after it, that instant left out', () {
      final closes = start.add(const Duration(hours: 2));
      expect(counts(closes.subtract(tick)), isTrue);
      expect(counts(closes, readAt: start.add(const Duration(hours: 1))),
          isFalse);
    });

    test('another course is no group run time', () {
      expect(counts(start, courseId: 'c2'), isFalse);
    });

    test('a time in either time zone is the same instant', () {
      expect(counts(start.toLocal()), isTrue);
    });

    test('a read that does not reach the time cannot tell', () {
      final readAt = start.subtract(const Duration(hours: 1));
      final reach = readAt.add(const Duration(minutes: 90));
      expect(counts(reach, courseId: 'c2'), isFalse);
      expect(counts(reach.add(tick), courseId: 'c2'), isNull);
      expect(counts(readAt.subtract(tick), courseId: 'c2'), isNull);
    });
  });
}
