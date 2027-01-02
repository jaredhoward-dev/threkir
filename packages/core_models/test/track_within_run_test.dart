import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

/// The cases of `a run cropped on Strava` and `a map is the first track of a
/// file` in the web test `core/run_track_attach.test.ts`.
void main() {
  final start = DateTime.utc(2019, 3, 10, 1, 15);
  Waypoint at(int seconds, [double metres = 0]) => Waypoint(
      lat: metres / 111195,
      lng: 0,
      timestamp: start.add(Duration(seconds: seconds)));
  bool within(List<Waypoint> track, {int? elapsed}) => trackWithinRun(track,
      startedAt: start,
      distanceMetres: 5000,
      duration: const Duration(seconds: 1800),
      elapsed: elapsed == null ? null : Duration(seconds: elapsed));

  test('a track lies within the times of its run', () {
    expect(within([at(0), at(2000)], elapsed: 2000), isTrue);
    expect(within([at(-60), at(2000)], elapsed: 2000), isFalse);
    expect(within([at(0), at(2060)], elapsed: 2000), isFalse);
    expect(within([at(0), at(1800)]), isTrue);
    expect(within([at(-60), at(1800)]), isFalse);
  });

  test('its length says when its times do not', () {
    expect(within([at(0), at(2000, 5000)]), isTrue);
    expect(within([at(0), at(2000, 5100)]), isFalse);
    List<Waypoint> line(double metres, {double? stated}) => [
          const Waypoint(lat: 0, lng: 0),
          Waypoint(
              lat: metres / 111195, lng: 0, cumulativeDistanceMetres: stated),
        ];
    expect(within(line(5005), elapsed: 2000), isTrue);
    expect(within(line(5100), elapsed: 2000), isFalse);
    expect(within(line(1, stated: 5100), elapsed: 2000), isFalse);
  });

  test('a map is the first track of a file only when every point is, at its '
      'place and time (decisions § 3764)', () {
    Waypoint point(int seconds, double lat) => Waypoint(
        lat: lat,
        lng: 8.54,
        timestamp: start.add(Duration(seconds: seconds)));
    final first = [point(0, 47.37), point(60, 47.371), point(120, 47.372)];
    expect(isSameTrack([...first], first), isTrue);
    expect(
        isSameTrack([
          for (final p in first)
            Waypoint(
                lat: p.lat + 5e-8,
                lng: p.lng,
                timestamp: p.timestamp!.toLocal()),
        ], first),
        isTrue,
        reason: 'rounded when it was written, in another zone');
    for (final (what, stored) in [
      ('cropped at its end', first.sublist(0, 2)),
      ('cropped at its start', first.sublist(1)),
      ('the whole file', [...first, point(180, 47.373)]),
      ('a point elsewhere', [first[0], point(60, 47.3711), first[2]]),
      ('a point at another time', [first[0], point(61, 47.371), first[2]]),
      (
        'a point without a time',
        [first[0], const Waypoint(lat: 47.371, lng: 8.54), first[2]],
      ),
      ('nothing', <Waypoint>[]),
    ]) {
      expect(isSameTrack(stored, first), isFalse, reason: what);
    }
    expect(isSameTrack([first[0]], [first[0]]), isFalse,
        reason: 'one point is no line');
    expect(isSameTrack([], []), isFalse);
  });
}
