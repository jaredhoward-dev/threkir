import 'package:flutter_test/flutter_test.dart';

import '../lib/board_prompt.dart';
import '../lib/park_courses.dart' show RunParkCourseTime;

RunParkCourseTime _time({
  String id = 'a',
  String state = 'ok',
  bool counts = true,
}) => RunParkCourseTime.fromRow({
  'effort_id': id,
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
  'counts_on_boards': counts,
  'appeal_status': null,
});

RunParkCourseTime? _ask({
  bool owner = true,
  bool isPrivate = true,
  bool dismissed = false,
  required List<RunParkCourseTime> times,
}) => boardPromptTime(
  owner: owner,
  isPrivate: isPrivate,
  dismissed: dismissed,
  times: times,
);

void main() {
  final counted = _time();

  test('the owner of a private run with a counted time is asked, about that time', () {
    expect(_ask(times: [counted]), same(counted));
  });

  test('the first time is the one named when the run holds several', () {
    expect(_ask(times: [counted, _time(id: 'b')]), same(counted));
  });

  test('nobody but the owner is asked', () {
    expect(_ask(owner: false, times: [counted]), isNull);
  });

  test('a run that is not private, or whose audience is unknown, is not asked about', () {
    expect(_ask(isPrivate: false, times: [counted]), isNull);
  });

  test('a run answered "Not now" is not asked about again', () {
    expect(_ask(dismissed: true, times: [counted]), isNull);
  });

  test('a run with no course time is not asked about', () {
    expect(_ask(times: const []), isNull);
  });

  test('a time off the board for another reason leaves the prompt out, whatever else the run holds', () {
    for (final off in [
      _time(id: 'x', counts: false),
      _time(id: 'x', state: 'excluded', counts: false),
      _time(id: 'x', state: 'under_review', counts: false),
      _time(id: 'x', state: 'a_state_from_later'),
    ]) {
      expect(_ask(times: [off]), isNull, reason: off.state);
      expect(_ask(times: [counted, off]), isNull, reason: off.state);
    }
  });

  test('an unclaimed time neither blocks the prompt nor is named by it', () {
    final unclaimed = _time(id: 'u', state: 'unclaimed', counts: false);
    final held = _time(id: 'x', state: 'under_review', counts: false);
    expect(_ask(times: [unclaimed, counted]), same(counted));
    expect(_ask(times: [counted, unclaimed]), same(counted));
    expect(_ask(times: [unclaimed]), isNull);
    expect(_ask(times: [unclaimed, counted, held]), isNull);
  });

  test('the stored list keeps run ids only, each once', () {
    expect(parseDismissedRuns(['a', 'b', 'a', '', 7, null]), ['a', 'b']);
    for (final junk in [null, 'a', {'a': true}, 3]) {
      expect(parseDismissedRuns(junk), isEmpty);
    }
  });

  test('a dismissed run goes last, once, and the oldest drop past the cap', () {
    expect(withDismissedRun(['a', 'b'], 'c'), ['a', 'b', 'c']);
    expect(withDismissedRun(['a', 'b'], 'a'), ['b', 'a']);
    final full = [for (var i = 0; i < kBoardPromptDismissedMax; i++) 'r$i'];
    final next = withDismissedRun(full, 'new');
    expect(next.length, kBoardPromptDismissedMax);
    expect(next.first, 'r1');
    expect(next.last, 'new');
    expect(parseDismissedRuns([...full, 'new']).length, kBoardPromptDismissedMax);
  });
}
