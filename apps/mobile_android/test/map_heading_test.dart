import 'package:flutter_test/flutter_test.dart';

import '../lib/map_heading.dart';

void main() {
  group('bearingBetween', () {
    test('cardinal directions', () {
      expect(bearingBetween(51.5, -0.1, 51.6, -0.1), closeTo(0, 0.01));
      expect(bearingBetween(51.5, -0.1, 51.5, 0.0), closeTo(90, 0.1));
      expect(bearingBetween(51.5, -0.1, 51.4, -0.1), closeTo(180, 0.01));
      expect(bearingBetween(51.5, -0.1, 51.5, -0.2), closeTo(270, 0.1));
    });

    test('lands in [0, 360)', () {
      expect(bearingBetween(0, 0, -1, -1), closeTo(225, 0.5));
      expect(normalizeHeading(-90), 270);
      expect(normalizeHeading(360), 0);
      expect(normalizeHeading(725), 5);
    });
  });

  group('headingDelta', () {
    test('takes the short way round the wrap', () {
      expect(headingDelta(350, 10), 20);
      expect(headingDelta(10, 350), -20);
      expect(headingDelta(0, 180), 180);
      expect(headingDelta(90, 90), 0);
    });
  });

  group('HeadingSmoother', () {
    test('north-up until two moving fixes', () {
      final s = HeadingSmoother();
      expect(s.heading, isNull);
      expect(s.update(lat: 51.5, lng: -0.1), isNull);
      expect(s.update(lat: 51.5001, lng: -0.1), closeTo(0, 0.01));
    });

    test('holds the last heading when the fix is slower than the threshold',
        () {
      final s = HeadingSmoother();
      s.update(lat: 51.5, lng: -0.1);
      s.update(lat: 51.5001, lng: -0.1);
      final held = s.heading;
      expect(s.update(lat: 51.5001, lng: -0.0999, speedMps: 0.4), held);
      expect(s.heading, held);
    });

    test('holds the last heading when fixes are closer than 3 m', () {
      final s = HeadingSmoother();
      s.update(lat: 51.5, lng: -0.1);
      s.update(lat: 51.5001, lng: -0.1);
      final held = s.heading;
      expect(s.update(lat: 51.50011, lng: -0.1000001), held);
      expect(s.update(lat: 51.5001, lng: -0.100001), held);
    });

    test('a scatter of close fixes while standing still never turns the map',
        () {
      final s = HeadingSmoother();
      s.update(lat: 51.5, lng: -0.1);
      s.update(lat: 51.5001, lng: -0.1);
      for (var i = 0; i < 50; i++) {
        final j = (i % 7 - 3) * 0.000005;
        s.update(lat: 51.5001 + j, lng: -0.1 - j, speedMps: 0.2);
      }
      expect(s.heading, closeTo(0, 0.01));
    });

    test('smooths across the 359 -> 0 wrap without swinging through south',
        () {
      final s = HeadingSmoother(alpha: 0.5, minChangeDeg: 0);
      s.update(lat: 51.5, lng: -0.1);
      s.update(lat: 51.5001, lng: -0.10002);
      final first = s.heading!;
      expect(first, greaterThan(350));
      s.update(lat: 51.5002, lng: -0.10000);
      final second = s.heading!;
      expect(second > 350 || second < 10, isTrue, reason: '$second');
      expect(headingDelta(first, second).abs(), lessThan(10));
    });

    test('a change below minChangeDeg leaves the applied heading alone', () {
      final s = HeadingSmoother(alpha: 1.0, minChangeDeg: 5);
      s.update(lat: 51.5, lng: -0.1);
      s.update(lat: 51.5001, lng: -0.1);
      expect(s.heading, closeTo(0, 0.01));
      s.update(lat: 51.5002, lng: -0.1 + 0.0000050);
      expect(s.heading, closeTo(0, 0.01));
      s.update(lat: 51.5003, lng: -0.1 + 0.0000050 + 0.0001);
      expect(s.heading, greaterThan(5));
    });

    test('a real turn is followed, lagging by less than minChangeDeg', () {
      final s = HeadingSmoother();
      s.update(lat: 51.5, lng: -0.1);
      s.update(lat: 51.5001, lng: -0.1);
      for (var i = 1; i <= 20; i++) {
        s.update(lat: 51.5001, lng: -0.1 + i * 0.0001);
      }
      expect(s.heading, closeTo(90, 5));
    });

    test('reset forgets everything', () {
      final s = HeadingSmoother();
      s.update(lat: 51.5, lng: -0.1);
      s.update(lat: 51.5001, lng: -0.1);
      s.reset();
      expect(s.heading, isNull);
      expect(s.update(lat: 51.6, lng: -0.1), isNull);
    });
  });

  group('rotationForHeading', () {
    test('counter-rotates the camera so the heading points up', () {
      expect(rotationForHeading(null), 0);
      expect(rotationForHeading(0), 0);
      expect(rotationForHeading(90), 270);
      expect(rotationForHeading(180), 180);
      expect(rotationForHeading(270), 90);
    });
  });
}
