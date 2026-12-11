import 'package:flutter_test/flutter_test.dart';

import '../lib/course_time_status.dart';
import '../lib/l10n/gen/app_localizations_en.dart';

CourseTimeStatus _status({
  String? timing = 'finished',
  bool read = true,
  bool scored = false,
  int times = 0,
  int attempts = 0,
}) => courseTimeStatus(
  timing: timing,
  read: read,
  scored: scored,
  times: times,
  attempts: attempts,
);

void main() {
  test('readCourseTiming reads the three known values', () {
    expect(readCourseTiming({'course_timing': 'not_started'}), 'not_started');
    expect(readCourseTiming({'course_timing': 'started'}), 'started');
    expect(readCourseTiming({'course_timing': 'finished'}), 'finished');
  });

  test('readCourseTiming answers null for an absent, unknown or malformed value', () {
    expect(readCourseTiming(null), isNull);
    expect(readCourseTiming(<String, dynamic>{}), isNull);
    expect(readCourseTiming({'course_timing': 'paused'}), isNull);
    expect(readCourseTiming({'course_timing': 1}), isNull);
    expect(readCourseTiming(['finished']), isNull);
    expect(readCourseTiming('finished'), isNull);
  });

  test('a run on no course says nothing', () {
    expect(_status(timing: null), CourseTimeStatus.none);
    expect(_status(timing: null, scored: true), CourseTimeStatus.none);
  });

  test('nothing shows before the times and attempts have been read', () {
    expect(_status(read: false), CourseTimeStatus.none);
    expect(_status(read: false, timing: 'not_started'), CourseTimeStatus.none);
  });

  test('a finished or started course is pending until the run is scored', () {
    expect(_status(timing: 'finished'), CourseTimeStatus.pending);
    expect(_status(timing: 'started'), CourseTimeStatus.pending);
  });

  test('a scored run with no time and no attempt says nothing', () {
    expect(_status(timing: 'finished', scored: true), CourseTimeStatus.none);
    expect(_status(timing: 'started', scored: true), CourseTimeStatus.none);
  });

  test('timing that never started says so, scored or not', () {
    expect(_status(timing: 'not_started'), CourseTimeStatus.notStarted);
    expect(_status(timing: 'not_started', scored: true), CourseTimeStatus.notStarted);
  });

  test('a time on the run wins over every line', () {
    expect(_status(times: 1), CourseTimeStatus.none);
    expect(_status(timing: 'started', times: 2), CourseTimeStatus.none);
    expect(_status(timing: 'not_started', times: 1), CourseTimeStatus.none);
  });

  test('an attempt card wins over every line', () {
    expect(_status(attempts: 1), CourseTimeStatus.none);
    expect(_status(timing: 'started', attempts: 1), CourseTimeStatus.none);
    expect(_status(timing: 'not_started', attempts: 1), CourseTimeStatus.none);
  });

  test('each shown status has its own sentence and none has no line', () {
    final l10n = AppLocalizationsEn();
    expect(courseTimeLine(CourseTimeStatus.none, l10n), isNull);
    final pending = courseTimeLine(CourseTimeStatus.pending, l10n);
    final notStarted = courseTimeLine(CourseTimeStatus.notStarted, l10n);
    expect(pending, l10n.runDetailCourseTimePending);
    expect(notStarted, l10n.runDetailCourseTimeNotStarted);
    expect(pending, isNotEmpty);
    expect(notStarted, isNotEmpty);
    expect(pending, isNot(notStarted));
  });
}
