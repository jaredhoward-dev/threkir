import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/last_browse_fix.dart';

Position _fix(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.utc(2026, 12, 1, 8),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('nothing stored reads as null', () async {
    expect(await loadLastBrowseFix(), isNull);
  });

  test('a saved fix reads back with where and when', () async {
    await saveLastBrowseFix(_fix(37.5, -77.5));
    final fix = await loadLastBrowseFix();
    expect(fix?.lat, 37.5);
    expect(fix?.lng, -77.5);
    expect(fix?.at, DateTime.utc(2026, 12, 1, 8));
    expect(
      jsonDecode((await SharedPreferences.getInstance())
          .getString(kLastBrowseFixKey)!),
      {'lat': 37.5, 'lng': -77.5, 'at': '2026-12-01T08:00:00.000Z'},
    );
  });

  test('a later save replaces the earlier one', () async {
    await saveLastBrowseFix(_fix(37.5, -77.5));
    await saveLastBrowseFix(_fix(38.5, -78.5));
    expect((await loadLastBrowseFix())?.lat, 38.5);
  });

  test('a corrupt or out-of-range value reads as null, never throws',
      () async {
    for (final raw in [
      'not json',
      '[]',
      '{"lat": 37.5}',
      '{"lat": 91, "lng": 0, "at": "2026-12-01T08:00:00.000Z"}',
      '{"lat": 0, "lng": -181, "at": "2026-12-01T08:00:00.000Z"}',
      '{"lat": 0, "lng": 0, "at": "yesterday"}',
    ]) {
      SharedPreferences.setMockInitialValues({kLastBrowseFixKey: raw});
      expect(await loadLastBrowseFix(), isNull, reason: raw);
    }
  });
}
