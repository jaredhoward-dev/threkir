import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/near_you.dart';

/// `pickNearYouRows` is the Dart side of a parity pair with web
/// `apps/web/src/lib/explore/near_you.ts`; the cases match its suite.
HappeningNearRow _row(String kind, String id, double distanceM) =>
    HappeningNearRow(kind: kind, id: id, name: id, distanceM: distanceM);

const _fallback = HappeningNearRow(kind: 'fallback', fallback: true);

List<String?> _ids(List<HappeningNearRow> rows) =>
    [for (final r in rows) r.id];

void main() {
  test('empty input gives nothing', () {
    expect(pickNearYouRows(const []), isEmpty);
  });

  test('only a fallback row gives nothing', () {
    expect(pickNearYouRows(const [_fallback]), isEmpty);
  });

  test('one row of each kind plus extras gives the five firsts in kind order',
      () {
    final rows = [
      _row('route', 'route1', 100),
      _row('route', 'route2', 50),
      _row('park_course', 'course1', 300),
      _row('race', 'race1', 9000),
      _row('club', 'club1', 700),
      _row('club', 'club2', 10),
      _row('event', 'event1', 20000),
      _row('event', 'event2', 5),
    ];
    expect(_ids(pickNearYouRows(rows)),
        ['event1', 'club1', 'race1', 'course1', 'route1']);
  });

  test('three park courses and two routes fill the rest by distance', () {
    final rows = [
      _row('park_course', 'course1', 900),
      _row('park_course', 'course2', 400),
      _row('park_course', 'course3', 100),
      _row('route', 'route1', 800),
      _row('route', 'route2', 250),
    ];
    expect(_ids(pickNearYouRows(rows, limit: 5)),
        ['course1', 'route1', 'course3', 'route2', 'course2']);
  });

  test('limit 3 with all five kinds gives the first three kinds', () {
    final rows = [
      _row('route', 'route1', 1),
      _row('park_course', 'course1', 2),
      _row('race', 'race1', 3),
      _row('club', 'club1', 4),
      _row('event', 'event1', 5),
    ];
    expect(_ids(pickNearYouRows(rows, limit: 3)),
        ['event1', 'club1', 'race1']);
  });

  test('equal distances break by kind order, then id', () {
    final rows = [
      _row('route', 'route1', 10),
      _row('route', 'b', 500),
      _row('route', 'a', 500),
      _row('club', 'club1', 10),
      _row('club', 'z', 500),
    ];
    expect(_ids(pickNearYouRows(rows)), ['club1', 'route1', 'z', 'a', 'b']);
  });

  test('a fallback row beside real rows is dropped', () {
    expect(_ids(pickNearYouRows([_fallback, _row('route', 'route1', 10)])),
        ['route1']);
  });

  test('a limit of zero or less gives nothing', () {
    final rows = [_row('route', 'route1', 10), _row('club', 'club1', 20)];
    expect(pickNearYouRows(rows, limit: 0), isEmpty);
    expect(pickNearYouRows(rows, limit: -1), isEmpty);
  });
}
