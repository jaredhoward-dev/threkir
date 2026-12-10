import 'dart:math' as math;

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

    test('holds the last heading when fixes are closer than the baseline', () {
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

    test('a fix carrying its own course is believed over the position bearing',
        () {
      final s = HeadingSmoother();
      expect(s.update(lat: 51.5, lng: -0.1, courseDeg: 90), closeTo(90, 0.01));
      s.update(lat: 51.5001, lng: -0.1, courseDeg: 90);
      expect(s.heading, closeTo(90, 0.01));
    });

    test('without a course, the position bearing waits for a 10 m baseline',
        () {
      final s = HeadingSmoother();
      s.update(lat: 51.5, lng: -0.1);
      expect(s.update(lat: 51.50004, lng: -0.1), isNull, reason: '4.4 m');
      expect(s.update(lat: 51.50008, lng: -0.1), isNull, reason: '8.9 m');
      expect(s.update(lat: 51.5001, lng: -0.1), closeTo(0, 0.01),
          reason: '11.1 m');
    });

    test('scattered fixes on a straight road hold the heading within bounds',
        () {
      // 1 Hz at 3 m/s due north with about 3 m of scatter per axis on each
      // fix, from a fixed-seed generator so the run is the same every time.
      var seed = 12345;
      double noise() {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        return (seed / 0x7fffffff - 0.5) * 2 * 3 * 1.7320508;
      }

      final byPosition = HeadingSmoother();
      final byCourse = HeadingSmoother();
      var worstPosition = 0.0;
      var worstCourse = 0.0;
      for (var i = 0; i < 240; i++) {
        final north = i * 3.0 + noise();
        final east = noise();
        final lat = 51.5 + north / 111_320;
        final lng = -0.1 + east / 69_300;
        final a = byPosition.update(lat: lat, lng: lng, speedMps: 3);
        if (a != null) worstPosition = math.max(worstPosition, headingDelta(0, a).abs());
        final c = byCourse.update(
            lat: lat, lng: lng, speedMps: 3, courseDeg: 360 + noise());
        if (c != null) worstCourse = math.max(worstCourse, headingDelta(0, c).abs());
      }
      expect(worstPosition, lessThan(30), reason: '$worstPosition');
      expect(worstCourse, lessThan(6), reason: '$worstCourse');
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
