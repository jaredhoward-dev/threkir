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
    final now = DateTime.utc(2026, 12, 13, 15, 30);

    HappeningNearRow event(String id, DateTime? at, {String club = 'c-other'}) =>
        HappeningNearRow(
          kind: 'event',
          id: id,
          name: id,
          startsAt: at,
          details: {'club_id': club},
        );

    HappeningNearRow race(String id, Object? date) => HappeningNearRow(
          kind: 'race',
          id: id,
          name: id,
          details: {'race_date': date},
        );

    String? pick(List<HappeningNearRow> rows,
            [Set<String> clubs = const {}]) =>
        pickThisWeekNearYou(rows, now, clubs)?.id;

    test('empty gives null', () {
      expect(pickThisWeekNearYou(const [], now, const {}), isNull);
    });

    test('an event in 3 days is picked', () {
      expect(pick([event('e1', now.add(const Duration(days: 3)))]), 'e1');
    });

    test('an event exactly 7 days out is not', () {
      expect(pick([event('e1', now.add(const Duration(days: 7)))]), isNull);
      expect(
          pick([
            event('e1',
                now.add(const Duration(days: 7) - const Duration(seconds: 1)))
          ]),
          'e1');
    });

    test('a past event is not, and one starting now is', () {
      expect(pick([event('e1', now.subtract(const Duration(seconds: 1)))]),
          isNull);
      expect(pick([event('e1', now)]), 'e1');
    });

    test("an event of the runner's own club is skipped for the next candidate",
        () {
      final rows = [
        event('mine', now.add(const Duration(days: 1)), club: 'c-mine'),
        event('other', now.add(const Duration(days: 2))),
      ];
      expect(pick(rows, {'c-mine'}), 'other');
      expect(pick(rows), 'mine');
    });

    test('a race today is picked and a race 7 days out is not', () {
      expect(pick([race('r1', '2026-12-13')]), 'r1');
      expect(pick([race('r1', '2026-12-19')]), 'r1');
      expect(pick([race('r1', '2026-12-20')]), isNull);
      expect(pick([race('r1', '2026-12-12')]), isNull);
    });

    test('an event and a race on the same instant gives the event', () {
      final rows = [
        race('a-race', '2026-12-15'),
        event('z-event', DateTime.utc(2026, 12, 15)),
      ];
      expect(pick(rows), 'z-event');
      expect(pick(rows.reversed.toList()), 'z-event');
    });

    test('the earliest wins, then the id by code unit', () {
      final at = now.add(const Duration(days: 2));
      expect(
          pick([
            event('b', at),
            event('B', at),
            event('a', at),
            race('r0', '2026-12-16'),
          ]),
          'B');
      expect(
          pick([event('e1', now.add(const Duration(days: 4))), race('r1', '2026-12-14')]),
          'r1');
    });

    test('a park course and a route never qualify, nor a fallback row', () {
      final soon = now.add(const Duration(days: 1));
      expect(
          pick([
            HappeningNearRow(
                kind: 'park_course', id: 'p1', name: 'p1', startsAt: soon),
            HappeningNearRow(
                kind: 'route',
                id: 'r1',
                name: 'r1',
                startsAt: soon,
                details: const {'race_date': '2026-12-14'}),
            HappeningNearRow(
                kind: 'club', id: 'c1', name: 'c1', startsAt: soon),
            HappeningNearRow(
                kind: 'event', id: 'f1', startsAt: soon, fallback: true),
            _fallback,
          ]),
          isNull);
    });

    test('a row with an unparseable date is skipped', () {
      expect(
          pick([
            event('e0', null),
            race('r0', 'soon'),
            race('r1', '2026-12-32'),
            race('r2', null),
            race('r3', 20261214),
            event('e1', now.add(const Duration(days: 5))),
          ]),
          'e1');
    });

    test('a race dated a day the calendar does not have is skipped', () {
      String? at(DateTime now, String date) =>
          pickThisWeekNearYou([race('r1', date)], now, const {})?.id;
      expect(at(DateTime.utc(2026, 3, 1, 12), '2026-02-31'), isNull);
      expect(at(DateTime.utc(2026, 3, 1, 12), '2026-03-03'), 'r1');
      expect(at(DateTime.utc(2027, 2, 27, 12), '2027-02-29'), isNull);
      expect(at(DateTime.utc(2028, 2, 27, 12), '2028-02-29'), 'r1');
      expect(at(DateTime.utc(2026, 12, 30, 12), '2026-12-32'), isNull);
    });

    test('nothing qualifying gives null', () {
      expect(
          pick([
            event('past', now.subtract(const Duration(days: 1))),
            event('far', now.add(const Duration(days: 8))),
            event('mine', now.add(const Duration(days: 1)), club: 'c-mine'),
            race('gone', '2026-12-12'),
            race('later', '2026-12-20'),
            race('undated', null),
          ], {
            'c-mine'
          }),
          isNull);
    });

    test('the race window is on UTC dates, not local ones', () {
      final late = DateTime.utc(2026, 12, 13, 23, 30);
      String? at(DateTime now, String date) =>
          pickThisWeekNearYou([race('r1', date)], now, const {})?.id;
      expect(at(late, '2026-12-13'), 'r1');
      expect(at(late, '2026-12-20'), isNull);
      // The same instant as a local DateTime reads the same UTC day.
      final local = late.toLocal();
      expect(at(local, '2026-12-13'), 'r1');
      expect(at(local, '2026-12-20'), isNull);
    });
  });
}
