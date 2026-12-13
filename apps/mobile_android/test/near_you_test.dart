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

  group('pickThisWeekNearYou', () {
    final now = DateTime.parse('2026-12-13T10:30:00Z');
    // Noon on the machine's own clock, for the cases the device's zone
    // decides.
    final localNoon = DateTime(2026, 12, 13, 12);
    final localDay3 = DateTime(2026, 12, 16, 12).toUtc().toIso8601String();

    HappeningNearRow eventAt(String id, String startsAt,
            {String? zone = 'UTC', double distanceM = 1000}) =>
        HappeningNearRow(
          kind: 'event',
          id: id,
          name: id,
          distanceM: distanceM,
          startsAt: DateTime.tryParse(startsAt),
          details: {if (zone != null) 'timezone': zone},
        );

    HappeningNearRow raceOn(String id, String? raceDate,
            {double distanceM = 1000}) =>
        HappeningNearRow(
          kind: 'race',
          id: id,
          name: id,
          distanceM: distanceM,
          details: {if (raceDate != null) 'race_date': raceDate},
        );

    String? pick(List<HappeningNearRow> rows) =>
        pickThisWeekNearYou(rows, now)?.id;
    String? pickLocal(List<HappeningNearRow> rows) =>
        pickThisWeekNearYou(rows, localNoon)?.id;

    test('nothing, or only a fallback row, gives null', () {
      expect(pickThisWeekNearYou(const [], now), isNull);
      expect(pickThisWeekNearYou(const [_fallback], now), isNull);
    });

    test('a result with nothing dated gives null', () {
      final rows = [
        _row('club', 'c1', 10),
        _row('park_course', 'p1', 20),
        _row('route', 't1', 30),
        _row('event', 'e0', 40),
        raceOn('r0', null),
      ];
      expect(pickThisWeekNearYou(rows, now), isNull);
    });

    test('the window is today and the six days after it', () {
      expect(pick([eventAt('today', '2026-12-13T18:00:00Z')]), 'today');
      expect(pick([eventAt('day6', '2026-12-19T23:59:00Z')]), 'day6');
      expect(pick([eventAt('day7', '2026-12-20T00:00:00Z')]), isNull);
    });

    test('an event that has already started is not picked', () {
      expect(pick([eventAt('gone', '2026-12-13T10:29:00Z')]), isNull);
      expect(pick([eventAt('bad', 'not a date')]), isNull);
    });

    test("the day is counted in the event's own timezone", () {
      const at = '2026-12-19T11:30:00Z';
      expect(pick([eventAt('akl', at, zone: 'Pacific/Auckland')]), isNull);
      expect(pick([eventAt('lax', at, zone: 'America/Los_Angeles')]), 'lax');
    });

    test('an unknown or missing timezone still counts mid-window days', () {
      expect(pickLocal([eventAt('odd', localDay3, zone: 'Mars/Olympus')]),
          'odd');
      expect(pickLocal([eventAt('none', localDay3, zone: null)]), 'none');
    });

    test('a race is picked by its date', () {
      expect(pickLocal([raceOn('today', '2026-12-13')]), 'today');
      expect(pickLocal([raceOn('day6', '2026-12-19')]), 'day6');
      expect(pickLocal([raceOn('day7', '2026-12-20')]), isNull);
      expect(pickLocal([raceOn('past', '2026-12-12')]), isNull);
    });

    test('the earliest day wins, then the nearest, then an event, then the id',
        () {
      final far =
          eventAt('far-soon', '2026-12-14T09:00:00Z', distanceM: 40000);
      final near =
          eventAt('near-late', '2026-12-17T09:00:00Z', distanceM: 500);
      expect(pick([near, far]), 'far-soon');

      final sameDayFar =
          eventAt('same-far', '2026-12-17T07:00:00Z', distanceM: 900);
      expect(pick([sameDayFar, near]), 'near-late');

      final race = raceOn('race', '2026-12-16', distanceM: 500);
      final event =
          eventAt('event', localDay3, zone: null, distanceM: 500);
      expect(pickLocal([race, event]), 'event');

      final b = eventAt('b', '2026-12-16T12:00:00Z', distanceM: 500);
      final a = eventAt('a', '2026-12-16T15:00:00Z', distanceM: 500);
      expect(pick([b, a]), 'a');
    });

    test('a row with no id, or a fallback-flagged row, is skipped', () {
      final noId = HappeningNearRow(
        kind: 'event',
        startsAt: DateTime.parse('2026-12-14T09:00:00Z'),
        details: const {'timezone': 'UTC'},
      );
      final flagged = HappeningNearRow(
        kind: 'event',
        id: 'y',
        fallback: true,
        startsAt: DateTime.parse('2026-12-14T09:00:00Z'),
        details: const {'timezone': 'UTC'},
      );
      expect(pickThisWeekNearYou([noId, flagged], now), isNull);
    });
  });
}
