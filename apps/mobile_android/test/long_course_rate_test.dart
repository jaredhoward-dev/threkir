// Long-course mode (#1446): the receiver rate decision and its setting.

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/gate_crossing.dart' show Gate;
import '../lib/live_course_timing.dart' show LiveCoursePhase;
import '../lib/long_course_rate.dart';
import '../lib/preferences.dart';
import '../lib/segments.dart' show GlobalSegmentGeometry;

const _lat = 38.0;
const _lng = -78.0;
// Metres per degree of latitude, near enough for test placement.
const _mPerDegLat = 111195.0;

double _north(double metres) => _lat + metres / _mPerDegLat;

/// A straight course due north: start at 0 m, checkpoint at 3000 m, finish at
/// 6000 m.
GlobalSegmentGeometry _course({double halfWidthM = 8}) => GlobalSegmentGeometry(
      points: [
        Waypoint(lat: _north(0), lng: _lng),
        Waypoint(lat: _north(6000), lng: _lng),
      ],
      distanceM: 6000,
      checkpoints: [Waypoint(lat: _north(3000), lng: _lng)],
      startGate:
          Gate(lat: _north(0), lng: _lng, bearingDeg: 0, halfWidthM: halfWidthM),
      endGate: Gate(
          lat: _north(6000), lng: _lng, bearingDeg: 0, halfWidthM: halfWidthM),
    );

LongCourseRate _rateAt(
  double metresNorth, {
  LiveCoursePhase? phase = LiveCoursePhase.timing,
  bool offCourse = false,
  LongCourseRate current = LongCourseRate.full,
  GlobalSegmentGeometry? course,
}) =>
    longCourseRate(
      phase: phase,
      offCourse: offCourse,
      lat: _north(metresNorth),
      lng: _lng,
      densePoints: longCourseDensePoints(course ?? _course()),
      current: current,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('longCourseDensePoints', () {
    test('lists the start, the finish and every checkpoint', () {
      final points = longCourseDensePoints(_course());
      expect(points, hasLength(3));
      // A checkpoint counts a fix within the matcher's 35 m tolerance.
      expect(points.last.reachM, 35);
    });

    test('a gate reaches the box depth plus slack, or its half-width', () {
      // 10 m box + 5 m slack along, plus 5 m slack.
      expect(longCourseDensePoints(_course(halfWidthM: 8)).first.reachM, 20);
      expect(longCourseDensePoints(_course(halfWidthM: 40)).first.reachM, 45);
    });
  });

  group('longCourseRate', () {
    test('is sparse mid-course, between the zones', () {
      expect(_rateAt(1500), LongCourseRate.sparse);
      expect(_rateAt(4500), LongCourseRate.sparse);
    });

    test('is full near the start, the finish and the checkpoint', () {
      for (final m in [0.0, 100.0, 300.0, 2800.0, 3000.0, 3200.0, 5800.0]) {
        expect(_rateAt(m), LongCourseRate.full, reason: '$m m');
      }
    });

    test('the zone edge is reach + 300 m, with 50 m more to leave full rate',
        () {
      // Checkpoint at 3000 m, reach 35 m: the full-rate edge is 335 m out.
      expect(_rateAt(3000 - 330, current: LongCourseRate.sparse),
          LongCourseRate.full);
      expect(_rateAt(3000 - 340, current: LongCourseRate.sparse),
          LongCourseRate.sparse);
      // From full rate it stays full until 385 m out.
      expect(_rateAt(3000 - 360, current: LongCourseRate.full),
          LongCourseRate.full);
      expect(_rateAt(3000 - 400, current: LongCourseRate.full),
          LongCourseRate.sparse);
    });

    test('is full whenever the course is not being timed', () {
      for (final phase in [
        null,
        LiveCoursePhase.waiting,
        LiveCoursePhase.finished,
      ]) {
        expect(_rateAt(1500, phase: phase), LongCourseRate.full,
            reason: '$phase');
      }
    });

    test('is full off the course', () {
      expect(_rateAt(1500, offCourse: true), LongCourseRate.full);
    });

    test('is full on an unusable fix or with no points', () {
      for (final lat in [double.nan, double.infinity]) {
        expect(
          longCourseRate(
            phase: LiveCoursePhase.timing,
            offCourse: false,
            lat: lat,
            lng: _lng,
            densePoints: longCourseDensePoints(_course()),
            current: LongCourseRate.sparse,
          ),
          LongCourseRate.full,
        );
      }
      expect(
        longCourseRate(
          phase: LiveCoursePhase.timing,
          offCourse: false,
          lat: _north(1500),
          lng: _lng,
          densePoints: const [],
          current: LongCourseRate.sparse,
        ),
        LongCourseRate.full,
      );
    });

    test('the radius covers the switch-over bound in its comment', () {
      // v_max * (sparse interval + the 13 s worst wait for a 1 s fix).
      const vMaxMps = 10.0;
      final boundM =
          vMaxMps * (kLongCourseSparseInterval.inSeconds + 13);
      expect(kLongCourseFullRateRadiusM, greaterThanOrEqualTo(boundM));
      expect(kLongCourseSparseInterval, const Duration(seconds: 5));
      expect(kLongCourseFullInterval, const Duration(seconds: 1));
    });
  });

  group('Preferences.longCourseSparseFixes', () {
    test('defaults to false', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      expect(prefs.longCourseSparseFixes, isFalse);
    });

    test('round-trips through SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await prefs.setLongCourseSparseFixes(true);
      expect(prefs.longCourseSparseFixes, isTrue);

      final reloaded = Preferences();
      await reloaded.init();
      expect(reloaded.longCourseSparseFixes, isTrue);
    });
  });
}
