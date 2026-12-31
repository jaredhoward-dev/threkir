import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

void main() {
  Run run(Map<String, dynamic>? metadata) => Run(
        id: 'run-1',
        startedAt: DateTime.utc(2026, 5, 10, 8),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        track: const [Waypoint(lat: 1, lng: 1), Waypoint(lat: 1.01, lng: 1)],
        routeId: 'route-1',
        source: RunSource.strava,
        externalId: 'strava:1',
        metadata: metadata,
        createdAt: DateTime.utc(2026, 5, 11),
      );

  test('a run leaves the phone without a track held back, and with everything '
      'else (decisions § 3626)', () {
    final held = run({'title': 'Morning', MetadataKeys.trackHeldBack: true});
    final leaving = runLeavingPhone(held);
    expect(leaving.track, isEmpty);
    expect(leaving.toJson()..remove('track'), held.toJson()..remove('track'));
  });

  test('any other run leaves as it is', () {
    for (final metadata in [
      null,
      {'title': 'Morning'},
    ]) {
      final r = run(metadata);
      expect(runLeavingPhone(r), same(r));
    }
  });
}
