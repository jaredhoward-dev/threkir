import 'package:flutter_test/flutter_test.dart';

import '../lib/course_time_status.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/park_courses.dart' show RunParkCourseTime;

RunParkCourseTime _time(String state, {bool addedByRunner = false}) => RunParkCourseTime.fromRow({
  'effort_id': 'effort-$state',
  'course_name': 'Beaver Lake Trail',
  'course_slug': 'beaver-lake-trail',
  'park_name': 'Pocahontas State Park',
  'park_slug': 'pocahontas',
  'region_code': 'US-VA',
  'time_seconds': 1302,
  'season': 2026,
  'season_rank': null,
  'month': 11,
  'month_rank': null,
  'state': state,
  'state_reason': null,
  'counts_on_boards': state == 'ok',
  'appeal_status': null,
  'added_by_runner': addedByRunner,
});

CourseTimeStatus _status({
  String? timing = 'finished',
  bool read = true,
  bool scored = false,
  List<RunParkCourseTime> times = const [],
  int attempts = 0,
}) => courseTimeStatus(
  timing: timing,
  read: read,
  scored: scored,
  times: times,
  attempts: attempts,
);

void main() {
  final ok = _time('ok');
  final unclaimed = _time('unclaimed');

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
    expect(_status(times: [ok]), CourseTimeStatus.none);
    expect(_status(timing: 'started', times: [ok, _time('under_review')]), CourseTimeStatus.none);
    expect(_status(timing: 'not_started', times: [_time('excluded')]), CourseTimeStatus.none);
  });

  test('a time on a course the run did not choose leaves the line for the chosen one', () {
    expect(_status(times: [unclaimed]), CourseTimeStatus.pending);
    expect(_status(timing: 'started', times: [unclaimed, unclaimed]), CourseTimeStatus.pending);
    expect(_status(timing: 'not_started', times: [unclaimed]), CourseTimeStatus.notStarted);
    expect(_status(times: [unclaimed], scored: true), CourseTimeStatus.none);
    expect(_status(times: [unclaimed], attempts: 1), CourseTimeStatus.none);
    expect(_status(times: [unclaimed, ok]), CourseTimeStatus.none);
  });

  test('a time the runner added to the board leaves the line for the chosen course', () {
    final added = _time('ok', addedByRunner: true);
    expect(_status(times: [added]), CourseTimeStatus.pending);
    expect(_status(times: [_time('under_review', addedByRunner: true)]), CourseTimeStatus.pending);
    expect(_status(timing: 'not_started', times: [added]), CourseTimeStatus.notStarted);
    expect(_status(times: [added], scored: true), CourseTimeStatus.none);
    expect(_status(times: [added, ok]), CourseTimeStatus.none);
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

  test('a re-score shows as a rewritten stamp, an effort gone or an effort added', () {
    expect(courseStampsChanged({'a': '1', 'b': null}, {'a': '2', 'b': null}), isTrue);
    expect(courseStampsChanged({'a': '1', 'b': null}, {'a': '1', 'b': '2'}), isTrue);
    expect(courseStampsChanged({'a': '1', 'b': '1'}, {'a': '1'}), isTrue);
    expect(courseStampsChanged({'a': '1'}, {}), isTrue);
    expect(courseStampsChanged({'a': '1'}, {'a': '1', 'b': '1'}), isTrue);
    expect(courseStampsChanged({'a': null}, {'b': null}), isTrue);
  });

  test('the same stamps are a re-score still waiting', () {
    expect(courseStampsChanged({'a': '1', 'b': null}, {'b': null, 'a': '1'}), isFalse);
    expect(courseStampsChanged({}, {}), isFalse);
  });
}
