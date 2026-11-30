import 'dart:convert';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

// A fix the platform reported as mocked (issue #1455,
// docs/features/run_recording.md § Mock-location flag).
void main() {
  group('Waypoint.mocked', () {
    test('defaults to false and is serialised only when true', () {
      const plain = Waypoint(lat: 1, lng: 2);
      expect(plain.mocked, isFalse);
      expect(plain.toJson().containsKey('mocked'), isFalse);

      const spoofed = Waypoint(lat: 1, lng: 2, mocked: true);
      final json = spoofed.toJson();
      expect(json['mocked'], isTrue);
      final back = Waypoint.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );
      expect(back.mocked, isTrue);
      expect(back.offTrack, isFalse);
      expect(back.segmentStart, isFalse);
    });

    test('a stored fix without the key, or carrying anything but true, is not mocked',
        () {
      expect(Waypoint.fromJson(const {'lat': 1.0, 'lng': 2.0}).mocked, isFalse);
      expect(
        Waypoint.fromJson(const {'lat': 1.0, 'lng': 2.0, 'mocked': false})
            .mocked,
        isFalse,
      );
      expect(
        Waypoint.fromJson(const {'lat': 1.0, 'lng': 2.0, 'mocked': 1}).mocked,
        isFalse,
      );
    });

    test('every with* helper, finiteWaypoints and the HR strip keep it', () {
      const w = Waypoint(lat: 1, lng: 2, mocked: true);
      expect(w.withSmoothedPosition(1.00001, 2.00002).mocked, isTrue);
      expect(w.withCumulativeDistance(40).mocked, isTrue);
      expect(w.withOffTrack(true).mocked, isTrue);
      final out = finiteWaypoints(const [
        Waypoint(lat: 1, lng: 2, accuracyMetres: double.nan, mocked: true),
        Waypoint(lat: 1, lng: 2),
      ]);
      expect(out[0].accuracyMetres, isNull);
      expect(out[0].mocked, isTrue);
      expect(out[1].mocked, isFalse);
    });
  });
}
