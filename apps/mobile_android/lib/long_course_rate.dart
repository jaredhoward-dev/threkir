/// Long-course mode (#1446): how often the satellite receiver is asked for a
/// fix while a park course is being timed. Full rate near the start, the
/// finish and every checkpoint, sparse between them. Pure: no clock, no I/O,
/// no Flutter. The run screen hands every fix to a [LongCourseRateSwitch],
/// which asks [longCourseRate] and passes a changed answer to
/// `RunRecorder.setReceiverFixInterval`, which only Android's receiver stream
/// honours; the fused stream stays at 1 s.
///
/// The battery saving has no measured result yet, so the mode is off by
/// default (`long_course_sparse_fixes`). Every recording's `metadata.battery`
/// carries the seconds it spent sparse, which is what measures it (issue
/// #1446). See docs/features/long_course_recording.md.
library;

import 'course_gates.dart' show kCourseGateBoxDepthM;
import 'live_course_timing.dart' show LiveCoursePhase, LiveCourseTracker;
import 'run_stats.dart' show haversineMetres;
import 'segments.dart'
    show
        GlobalSegmentGeometry,
        kGlobalSegmentBoxSlackM,
        kGlobalSegmentToleranceM;

enum LongCourseRate { full, sparse }

const Duration kLongCourseFullInterval = Duration(seconds: 1);

/// The receiver interval between gates and checkpoints. The research doc's
/// recommendation (10 s only if a device measurement shows it saves more than
/// 5 s), and the longest the recorder accepts: the run screen's GPS-lost
/// banner is 10 s, two sparse fixes.
const Duration kLongCourseSparseInterval = Duration(seconds: 5);

/// Full rate within this of any point's reach (below). The bound: the rate is
/// decided on each fix, so the runner can be just outside the zone at one
/// sparse fix, travel one sparse interval T to the next fix, which switches,
/// and then wait L for the reopened receiver's first 1 s fix. Nothing may be
/// missed if the runner cannot reach a circle or box in that time:
///
///     N >= v_max * (T + L)
///
/// v_max = 10 m/s, the estimator's `maxSpeedMps` (world-record marathon pace
/// is about 5.9 m/s). T = 5 s. L is unmeasured, but bounded: a receiver
/// silent past the recorder's stale window (12 s at full rate) hands the run
/// to the fused stream, which never leaves 1 s, so L <= 13 s. That needs
/// 10 * (5 + 13) = 180 m; 300 m leaves 120 m of margin for a slower switch.
/// Distance is the straight line, which is never longer than the way along
/// the course, so the runner reaches the zone no later than the bound says.
const double kLongCourseFullRateRadiusM = 300;

/// Back to sparse only this much further out, so GPS jitter at the edge does
/// not reopen the receiver fix after fix.
const double kLongCourseHysteresisM = 50;

/// A place the course times by, and how far from its centre a fix can still
/// count there.
typedef LongCourseDensePoint = ({double lat, double lng, double reachM});

/// The start line, the finish line and every checkpoint of [segment]. A
/// checkpoint counts a fix within [kGlobalSegmentToleranceM]; a gate's box
/// reaches its half-width across and the box depth plus slack along, so the
/// reach is the larger of the two.
List<LongCourseDensePoint> longCourseDensePoints(
    GlobalSegmentGeometry segment) {
  const along = kCourseGateBoxDepthM + kGlobalSegmentBoxSlackM;
  double gateReach(double halfWidthM) =>
      (halfWidthM.isFinite && halfWidthM > along ? halfWidthM : along) +
      kGlobalSegmentBoxSlackM;
  return [
    for (final g in [segment.startGate, segment.endGate])
      if (g != null) (lat: g.lat, lng: g.lng, reachM: gateReach(g.halfWidthM)),
    for (final c in segment.checkpoints)
      (lat: c.lat, lng: c.lng, reachM: kGlobalSegmentToleranceM),
  ];
}

/// The receiver rate for a fix at ([lat], [lng]). Sparse only while timing a
/// course, on it, with a usable fix more than [kLongCourseFullRateRadiusM]
/// beyond the reach of every dense point ([kLongCourseHysteresisM] more to
/// leave full rate). Everything else, including no course, a course not yet
/// started or already finished, off the course, or no points, is full rate.
LongCourseRate longCourseRate({
  required LiveCoursePhase? phase,
  required bool offCourse,
  required double lat,
  required double lng,
  required List<LongCourseDensePoint> densePoints,
  required LongCourseRate current,
}) {
  if (phase != LiveCoursePhase.timing || offCourse) return LongCourseRate.full;
  if (!lat.isFinite || !lng.isFinite || densePoints.isEmpty) {
    return LongCourseRate.full;
  }
  final margin = current == LongCourseRate.sparse
      ? kLongCourseFullRateRadiusM
      : kLongCourseFullRateRadiusM + kLongCourseHysteresisM;
  for (final p in densePoints) {
    final d = haversineMetres(lat, lng, p.lat, p.lng);
    if (!d.isFinite || d <= p.reachM + margin) return LongCourseRate.full;
  }
  return LongCourseRate.sparse;
}

/// The run screen's long-course wiring: remembers the rate it last asked the
/// receiver for and asks again only when [longCourseRate] changes its answer.
/// Takes the recorder's `setReceiverFixInterval` as a function so the wiring
/// is tested without a phone's receiver stream.
class LongCourseRateSwitch {
  LongCourseRateSwitch({void Function(String message)? log}) : _log = log;

  final void Function(String message)? _log;
  LongCourseRate _rate = LongCourseRate.full;

  /// The rate last asked for.
  LongCourseRate get rate => _rate;

  /// A new recorder opens its receiver at full rate.
  void reset() => _rate = LongCourseRate.full;

  /// After every fix. [setInterval] is null without a receiver stream (iOS,
  /// or a phone without one), which leaves everything alone. Full rate unless
  /// [enabled] (the setting is on and the run is not stopping), a [course] is
  /// being timed and [last] is the newest fix. Any failure puts the receiver
  /// back to full rate.
  void onFix({
    required void Function(Duration interval)? setInterval,
    required bool enabled,
    required LiveCourseTracker? course,
    required ({double lat, double lng})? last,
  }) {
    if (setInterval == null) return;
    try {
      final want = enabled && course != null && last != null
          ? longCourseRate(
              phase: course.phase,
              offCourse: course.offCourse,
              lat: last.lat,
              lng: last.lng,
              densePoints: longCourseDensePoints(course.segment),
              current: _rate,
            )
          : LongCourseRate.full;
      if (want == _rate) return;
      _rate = want;
      setInterval(want == LongCourseRate.sparse
          ? kLongCourseSparseInterval
          : kLongCourseFullInterval);
    } catch (e) {
      _log?.call('long-course rate failed: $e');
      restoreFull(setInterval);
    }
  }

  /// Back to full rate: the course was cleared, or something failed.
  void restoreFull(void Function(Duration interval)? setInterval) {
    _rate = LongCourseRate.full;
    try {
      setInterval?.call(kLongCourseFullInterval);
    } catch (e) {
      _log?.call('long-course full-rate restore failed: $e');
    }
  }
}
