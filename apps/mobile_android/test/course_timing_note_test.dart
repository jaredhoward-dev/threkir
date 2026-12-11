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

  test('a fresh run with no stamp is still waiting', () {
    expect(
      courseTimeTreatedAsScored(
        metadata: const {'course_timing': 'finished'},
        endedAt: ended,
        now: ended.add(const Duration(minutes: 5)),
      ),
      isFalse,
    );
    expect(
      courseTimeTreatedAsScored(
        metadata: null,
        endedAt: ended,
        now: ended.add(kCourseTimePendingWindow - const Duration(seconds: 1)),
      ),
      isFalse,
    );
  });

  test('the web scorer stamp, the window or an unknown end stops the wait', () {
    expect(
      courseTimeTreatedAsScored(
        metadata: const {'global_segments_scored_count': 0},
        endedAt: ended,
        now: ended.add(const Duration(minutes: 5)),
      ),
      isTrue,
    );
    expect(
      courseTimeTreatedAsScored(
        metadata: null,
        endedAt: ended,
        now: ended.add(kCourseTimePendingWindow),
      ),
      isTrue,
    );
    expect(
      courseTimeTreatedAsScored(metadata: null, endedAt: null, now: ended),
      isTrue,
    );
  });
}
