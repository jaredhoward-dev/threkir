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
  double lat = 40.7,
  double lng = -73.9,
}) =>
    cm.PublicEventPin(
      id: id,
      title: 'Run $id',
      startsAt: startsAt ?? DateTime.utc(2026, 12, 14, 18),
      timezone: timezone,
      recurrenceFreq: freq,
      recurrenceByday: byday,
      recurrenceCount: count,
      clubId: clubId,
      clubName: clubName,
      clubSlug: clubId,
      lat: lat,
      lng: lng,
    );

void main() {
  test('one pin per club at the club point, its events soonest first', () {
    final pins = groupClubEvents([
      _row(id: 'late', startsAt: DateTime.utc(2026, 12, 20, 9)),
      _row(id: 'soon', startsAt: DateTime.utc(2026, 12, 13, 9)),
      _row(
          id: 'other',
          clubId: 'c2',
          clubName: 'Hills',
          lat: 41,
          lng: -74,
          startsAt: DateTime.utc(2026, 12, 15, 9)),
    ], now: _now);
    expect([for (final p in pins) p.clubId], ['c1', 'c2']);
    expect([for (final e in pins.first.events) e.id], ['soon', 'late']);
    expect(pins.first.lat, 40.7);
    expect(pins.last.lng, -74);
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
}
