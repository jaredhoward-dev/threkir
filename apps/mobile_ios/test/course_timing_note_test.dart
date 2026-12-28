import 'package:flutter_test/flutter_test.dart';

import '../lib/course_timing_note.dart';

void main() {
  test('no course loaded writes nothing', () {
    expect(
      liveCourseTimingValue(loaded: false, started: true, finished: true),
      isNull,
    );
  });

  test('a loaded course is not_started, started or finished', () {
    expect(
      liveCourseTimingValue(loaded: true, started: false, finished: false),
      'not_started',
    );
    expect(
      liveCourseTimingValue(loaded: true, started: true, finished: false),
      'started',
    );
    expect(
      liveCourseTimingValue(loaded: true, started: true, finished: true),
      'finished',
    );
    expect(
      liveCourseTimingValue(loaded: true, started: false, finished: true),
      'finished',
    );
  });

  final ended = DateTime.utc(2027, 3, 1, 9);

  test('a fresh run the server has not scored is still waiting', () {
    expect(
      courseTimeTreatedAsScored(
        serverScored: false,
        endedAt: ended,
        now: ended.add(const Duration(minutes: 5)),
      ),
      isFalse,
    );
    expect(
      courseTimeTreatedAsScored(
        serverScored: false,
        endedAt: ended,
        now: ended.add(kCourseTimePendingWindow - const Duration(seconds: 1)),
      ),
      isFalse,
    );
  });

  test('the window or an unknown end stops the wait', () {
    expect(
      courseTimeTreatedAsScored(
        serverScored: false,
        endedAt: ended,
        now: ended.add(kCourseTimePendingWindow),
      ),
      isTrue,
    );
    expect(
      courseTimeTreatedAsScored(
        serverScored: null,
        endedAt: null,
        now: ended,
      ),
      isTrue,
    );
  });

  test('the server saying scored ends the wait at once', () {
    expect(
      courseTimeTreatedAsScored(
        serverScored: true,
        endedAt: ended,
        now: ended.add(const Duration(seconds: 30)),
      ),
      isTrue,
    );
  });

  test(
    'an unread or failed server answer is not "not scored" and not "scored"',
    () {
      expect(
        courseTimeTreatedAsScored(
          serverScored: null,
          endedAt: ended,
          now: ended.add(const Duration(minutes: 5)),
        ),
        isFalse,
      );
      expect(
        courseTimeTreatedAsScored(
          serverScored: null,
          endedAt: ended,
          now: ended.add(kCourseTimePendingWindow),
        ),
        isTrue,
      );
    },
  );

  test('only a run the recorder timed asks the server', () {
    expect(courseTimeNeedsScoredRead('started'), isTrue);
    expect(courseTimeNeedsScoredRead('finished'), isTrue);
    expect(courseTimeNeedsScoredRead('not_started'), isFalse);
    expect(courseTimeNeedsScoredRead(null), isFalse);
  });

  test('the run ended at its last fix when pauses make start plus duration early', () {
    final started = DateTime.utc(2027, 3, 1, 8);
    final lastFix = DateTime.utc(2027, 3, 1, 9, 20);
    expect(
      courseRunEndedAt(
        startedAt: started,
        duration: const Duration(hours: 1),
        lastFixAt: lastFix,
      ),
      lastFix,
    );
  });

  test('with no fix time, or an earlier one, the run ended at start plus duration', () {
    final started = DateTime.utc(2027, 3, 1, 8);
    final byDuration = DateTime.utc(2027, 3, 1, 9);
    expect(
      courseRunEndedAt(startedAt: started, duration: const Duration(hours: 1)),
      byDuration,
    );
    expect(
      courseRunEndedAt(
        startedAt: started,
        duration: const Duration(hours: 1),
        lastFixAt: DateTime.utc(2027, 3, 1, 8, 50),
      ),
      byDuration,
    );
  });

  test('after a link, only times read after a yes from the server settle them',
      () {
    CourseLinkCheck after(bool scored, bool timesRead, int checks) =>
        courseLinkCheckAfter(
            scored: scored, timesRead: timesRead, checks: checks);
    expect(after(true, true, 1), CourseLinkCheck.settled);
    expect(after(false, true, 1), CourseLinkCheck.checking);
    expect(after(true, false, 1), CourseLinkCheck.checking);
  });

  test('the checks after a link end at the cap, and the last can still settle',
      () {
    const last = kCourseLinkRecheckCap;
    CourseLinkCheck after(bool scored, bool timesRead, int checks) =>
        courseLinkCheckAfter(
            scored: scored, timesRead: timesRead, checks: checks);
    expect(after(false, true, last - 1), CourseLinkCheck.checking);
    expect(after(false, true, last), CourseLinkCheck.slow);
    expect(after(true, false, last), CourseLinkCheck.slow);
    expect(after(true, true, last), CourseLinkCheck.settled);
  });
}
