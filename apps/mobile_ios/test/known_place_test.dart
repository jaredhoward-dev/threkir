import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/known_place.dart';
import '../lib/map_view_memory.dart';

Position _fix(double lat, double lng) => Position(
  latitude: lat,
  longitude: lng,
  timestamp: DateTime.utc(2026, 1, 1),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  const key = 'known_place_test_view';

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the remembered map view wins over a fix and a run start', () async {
    SharedPreferences.setMockInitialValues({key: '37.5,-77.4,12'});
    final place = await bestKnownPlace(
      memory: const MapViewMemory(key),
      quietFix: () => Stream.value(_fix(51.5, -0.1)),
      runStart: () => const LatLng(40.7, -74.0),
    );
    expect(place, (lat: 37.5, lng: -77.4));
  });

  test('without a remembered view the first quiet fix is the place',
      () async {
    final place = await bestKnownPlace(
      memory: const MapViewMemory(key),
      quietFix: () => Stream.fromIterable([_fix(51.5, -0.1), _fix(1, 1)]),
      runStart: () => const LatLng(40.7, -74.0),
    );
    expect(place, (lat: 51.5, lng: -0.1));
  });

  test('with no fix the newest run start is the place', () async {
    final place = await bestKnownPlace(
      memory: const MapViewMemory(key),
      quietFix: () => const Stream.empty(),
      runStart: () => const LatLng(40.7, -74.0),
    );
    expect(place, (lat: 40.7, lng: -74.0));
  });

  test('a failing rung falls through, and nothing known is null', () async {
    final place = await bestKnownPlace(
      memory: const MapViewMemory(key),
      quietFix: () => Stream.error(StateError('no plugin')),
      runStart: () => throw StateError('no store'),
    );
    expect(place, isNull);
  });

  test('each rung names itself as the source', () async {
    SharedPreferences.setMockInitialValues({key: '37.5,-77.4,12'});
    final view = await bestKnownPlaceWithSource(
      memory: const MapViewMemory(key),
      quietFix: () => Stream.value(_fix(51.5, -0.1)),
    );
    expect(view, (
      place: (lat: 37.5, lng: -77.4),
      source: KnownPlaceSource.mapView,
    ));
    SharedPreferences.setMockInitialValues({});
    final fix = await bestKnownPlaceWithSource(
      memory: const MapViewMemory(key),
      quietFix: () => Stream.value(_fix(51.5, -0.1)),
      runStart: () => const LatLng(40.7, -74.0),
    );
    expect(fix?.source, KnownPlaceSource.fix);
    final run = await bestKnownPlaceWithSource(
      memory: const MapViewMemory(key),
      quietFix: () => const Stream.empty(),
      runStart: () => const LatLng(40.7, -74.0),
    );
    expect(run, (
      place: (lat: 40.7, lng: -74.0),
      source: KnownPlaceSource.runStart,
    ));
  });
}
