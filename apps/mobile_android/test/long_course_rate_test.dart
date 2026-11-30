// Long-course mode (#1446): the receiver rate decision, the run screen's
// wiring of it to the recorder, and its setting.

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/gate_crossing.dart' show Gate;
import '../lib/live_course_timing.dart'
    show LiveCoursePhase, LiveCourseTracker;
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

/// A runner on [_course], fed to a real [LiveCourseTracker] one fix at a
/// time as the recorder's line grows: 5 m a second, from inside the start box.
class _Runner {
  final tracker = LiveCourseTracker.forSegment(_course())!;
  final line = <Waypoint>[];
  double _at = -10;

  /// Runs on to [metresNorth]; the newest fix is there.
  _Runner runTo(double metresNorth) {
    for (; _at <= metresNorth; _at += 5) {
      line.add(Waypoint(
        lat: _north(_at),
        lng: _lng,
        timestamp:
            DateTime.utc(2026, 11, 20, 8).add(Duration(seconds: line.length)),
      ));
      tracker.offer(line);
    }
    return this;
  }

  ({double lat, double lng}) get last =>
      (lat: line.last.lat, lng: line.last.lng);
}

/// A tracker whose phase cannot be read: the decision itself fails.
class _ThrowingTracker extends LiveCourseTracker {
  _ThrowingTracker() : super(_course());

  @override
  LiveCoursePhase get phase => throw StateError('tracker is broken');
}

/// The recorder's `setReceiverFixInterval`, recorded; throws on the intervals
/// in [throwOn].
class _Receiver {
  _Receiver({this.throwOn = const {}});

  final Set<Duration> throwOn;
  final asked = <Duration>[];

  void setInterval(Duration interval) {
    asked.add(interval);
    if (throwOn.contains(interval)) throw StateError('receiver is gone');
  }
}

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

  // The run screen hands every fix to a LongCourseRateSwitch with the
  // recorder's setReceiverFixInterval, the setting, the live course and the
  // newest fix (run_screen.dart `_updateLongCourseRate`).
  group('LongCourseRateSwitch', () {
    const sparse = kLongCourseSparseInterval;
    const full = kLongCourseFullInterval;

    test('the course is timing mid-course in these cases', () {
      final runner = _Runner().runTo(1500);
      expect(runner.tracker.phase, LiveCoursePhase.timing);
      expect(runner.tracker.offCourse, isFalse);
    });

    test('with the setting off the receiver stays at full rate', () {
      final runner = _Runner();
      final receiver = _Receiver();
      final rates = LongCourseRateSwitch();
      for (final m in <double>[100, 1500, 2700, 4500]) {
        runner.runTo(m);
        rates.onFix(
          setInterval: receiver.setInterval,
          enabled: false,
          course: runner.tracker,
          last: runner.last,
        );
      }
      expect(receiver.asked, isEmpty);
      expect(rates.rate, LongCourseRate.full);
    });

    test('on, it goes sparse mid-course and back to full near a checkpoint',
        () {
      final runner = _Runner();
      final receiver = _Receiver();
      final rates = LongCourseRateSwitch();
      void fixAt(double m) {
        runner.runTo(m);
        rates.onFix(
          setInterval: receiver.setInterval,
          enabled: true,
          course: runner.tracker,
          last: runner.last,
        );
      }

      fixAt(100);
      expect(receiver.asked, isEmpty, reason: 'near the start: full rate');
      fixAt(1500);
      expect(receiver.asked, [sparse]);
      expect(rates.rate, LongCourseRate.sparse);
      fixAt(1600);
      expect(receiver.asked, [sparse], reason: 'asked only on a change');
      // 300 m beyond the checkpoint's 35 m reach.
      fixAt(2700);
      expect(receiver.asked, [sparse, full]);
      expect(rates.rate, LongCourseRate.full);
      fixAt(4500);
      expect(receiver.asked, [sparse, full, sparse]);
      fixAt(5700);
      expect(receiver.asked, [sparse, full, sparse, full],
          reason: 'near the finish');
    });

    test('the run stopping puts the receiver back to full rate', () {
      final runner = _Runner().runTo(1500);
      final receiver = _Receiver();
      final rates = LongCourseRateSwitch();
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: runner.tracker,
        last: runner.last,
      );
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: false,
        course: runner.tracker,
        last: runner.last,
      );
      expect(receiver.asked, [sparse, full]);
      expect(rates.rate, LongCourseRate.full);
    });

    test('with no course, no fix or no receiver stream nothing goes sparse',
        () {
      final runner = _Runner().runTo(1500);
      final receiver = _Receiver();
      final rates = LongCourseRateSwitch();
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: null,
        last: runner.last,
      );
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: runner.tracker,
        last: null,
      );
      expect(receiver.asked, isEmpty);
      // iOS, or a phone without a receiver stream: no interval to set.
      rates.onFix(
        setInterval: null,
        enabled: true,
        course: runner.tracker,
        last: runner.last,
      );
      expect(receiver.asked, isEmpty);
      expect(rates.rate, LongCourseRate.full);
    });

    test('a receiver that fails to go sparse is put back to full rate', () {
      final runner = _Runner().runTo(1500);
      final receiver = _Receiver(throwOn: {sparse});
      final logged = <String>[];
      final rates = LongCourseRateSwitch(log: logged.add);
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: runner.tracker,
        last: runner.last,
      );
      expect(receiver.asked, [sparse, full]);
      expect(rates.rate, LongCourseRate.full);
      expect(logged, hasLength(1));
    });

    test('a failure deciding the rate puts the receiver back to full rate',
        () {
      final runner = _Runner().runTo(1500);
      final receiver = _Receiver();
      final rates = LongCourseRateSwitch();
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: runner.tracker,
        last: runner.last,
      );
      expect(rates.rate, LongCourseRate.sparse);
      // A fix whose decision throws: the receiver is asked for full rate.
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: _ThrowingTracker(),
        last: runner.last,
      );
      expect(receiver.asked, [sparse, full]);
      expect(rates.rate, LongCourseRate.full);
    });

    test('a failed restore is swallowed and still reads full rate', () {
      final runner = _Runner().runTo(1500);
      final logged = <String>[];
      final rates = LongCourseRateSwitch(log: logged.add);
      rates.onFix(
        setInterval: _Receiver().setInterval,
        enabled: true,
        course: runner.tracker,
        last: runner.last,
      );
      expect(rates.rate, LongCourseRate.sparse);
      final broken = _Receiver(throwOn: {full});
      expect(() => rates.restoreFull(broken.setInterval), returnsNormally);
      expect(broken.asked, [full]);
      expect(rates.rate, LongCourseRate.full);
      expect(logged, hasLength(1));
    });

    test('reset forgets the rate a previous recorder was asked for', () {
      final runner = _Runner().runTo(1500);
      final receiver = _Receiver();
      final rates = LongCourseRateSwitch();
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: runner.tracker,
        last: runner.last,
      );
      rates.reset();
      expect(rates.rate, LongCourseRate.full);
      // The new recorder opened at full rate, so mid-course asks again.
      rates.onFix(
        setInterval: receiver.setInterval,
        enabled: true,
        course: runner.tracker,
        last: runner.last,
      );
      expect(receiver.asked, [sparse, sparse]);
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
