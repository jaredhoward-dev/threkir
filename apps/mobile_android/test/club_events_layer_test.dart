import 'package:core_models/core_models.dart' as cm;
import 'package:flutter_test/flutter_test.dart';

import '../lib/club_events_layer.dart';

final _now = DateTime.utc(2026, 12, 12, 12); // a Saturday

cm.PublicEventPin _row({
  String id = 'e1',
  String clubId = 'c1',
  String clubName = 'Riverside',
  DateTime? startsAt,
  String? timezone = 'UTC',
  String? freq,
  List<String>? byday,
  int? count,
  List<DateTime> cancelled = const [],
  double lat = 40.7,
  double lng = -73.9,
  bool hostRun = false,
  Object? parkCourse,
}) =>
    cm.PublicEventPin(
      id: id,
      title: 'Run $id',
      startsAt: startsAt ?? DateTime.utc(2026, 12, 14, 18),
      timezone: timezone,
      recurrenceFreq: freq,
      recurrenceByday: byday,
      recurrenceCount: count,
      cancelledStarts: cancelled,
      clubId: clubId,
      clubName: clubName,
      clubSlug: clubId,
      lat: lat,
      lng: lng,
      hostRun: hostRun,
      parkCourse: parkCourse,
    );

void main() {
  test('one pin per club at the club point, its events soonest first', () {
    final pins = groupClubEvents([
      _row(id: 'late', startsAt: DateTime.utc(2026, 12, 20, 9)),
      _row(
          id: 'soon',
          startsAt: DateTime.utc(2026, 12, 13, 9),
          parkCourse: const {
            'id': 'pc1',
            'slug': 'lake-loop',
            'status': 'open',
            'season_reopens_on': null,
            'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5000},
            'parks': {
              'name': 'Pocahontas State Park',
              'slug': 'pocahontas',
              'region_code': 'US-VA',
            },
          }),
      _row(
          id: 'other',
          clubId: 'c2',
          clubName: 'Hills',
          lat: 41,
          lng: -74,
          startsAt: DateTime.utc(2026, 12, 15, 9),
          hostRun: true),
    ], now: _now);
    expect([for (final p in pins) p.clubId], ['c1', 'c2']);
    expect([for (final e in pins.first.events) e.id], ['soon', 'late']);
    expect(pins.first.lat, 40.7);
    expect(pins.last.lng, -74);
    // A posted group run's host club (decisions § 2982) keeps its mark.
    expect([for (final p in pins) p.hostRun], [false, true]);
    // An event on a park course names it (issue #1627); one naming none does not.
    expect([for (final e in pins.first.events) e.courseName],
        ['Lake Loop 5 km', null]);
  });

  test('a weekly series shows as its next occurrence on its own clock', () {
    final pins = groupClubEvents([
      _row(
        id: 'sat',
        startsAt: DateTime.utc(2025, 12, 6, 13), // Saturday 08:00 New York
        timezone: 'America/New_York',
        freq: 'weekly',
        byday: ['SA'],
      ),
    ], now: _now);
    final next = pins.single.events.single;
    expect(next.next.toUtc(), DateTime.utc(2026, 12, 12, 13));
    expect(next.recurring, isTrue);
  });

  test(
      'a past one-off and an ended series are dropped, and a club left with none is not pinned',
      () {
    final pins = groupClubEvents([
      _row(id: 'past', startsAt: DateTime.utc(2026, 12, 1, 9)),
      _row(
          id: 'ended',
          startsAt: DateTime.utc(2026, 1, 3, 9),
          freq: 'weekly',
          count: 3),
      _row(
          id: 'kept',
          clubId: 'c2',
          clubName: 'Hills',
          startsAt: DateTime.utc(2026, 12, 13, 9)),
    ], now: _now);
    expect([for (final p in pins) p.clubId], ['c2']);
  });

  test('a cancelled occurrence is skipped: the series shows its next date left',
      () {
    final pins = groupClubEvents([
      _row(
        id: 'sat',
        startsAt: DateTime.utc(2025, 12, 6, 13), // Saturday 08:00 New York
        timezone: 'America/New_York',
        freq: 'weekly',
        byday: ['SA'],
        cancelled: [
          DateTime.utc(2026, 12, 12, 13),
          DateTime.utc(2026, 12, 19, 13)
        ],
      ),
    ], now: _now);
    expect(pins.single.events.single.next.toUtc(),
        DateTime.utc(2026, 12, 26, 13));
  });

  test('an event whose every remaining occurrence is cancelled is dropped',
      () {
    final pins = groupClubEvents([
      _row(
          id: 'off',
          startsAt: DateTime.utc(2026, 12, 14, 18),
          cancelled: [DateTime.utc(2026, 12, 14, 18)]),
      _row(
          id: 'block',
          startsAt: DateTime.utc(2026, 12, 5, 9),
          freq: 'weekly',
          count: 3,
          cancelled: [
            DateTime.utc(2026, 12, 19, 9),
            DateTime.utc(2026, 12, 12, 9)
          ]),
    ], now: _now);
    expect(pins, isEmpty);
  });
}
