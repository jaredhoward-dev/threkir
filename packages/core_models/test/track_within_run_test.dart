import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

/// The cases of `a run cropped on Strava` in the web test
/// `core/run_track_attach.test.ts`.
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
}
