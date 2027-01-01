/// Live park course timing during a recording (#1446): "Timing started" when
/// the runner leaves the start box going forward, "Finished!" with the course
/// time when the board would time the run. Pure: no clock, no I/O, no
/// Flutter.
///
/// The finish is never decided here. When a fix enters the finish box, the
/// recording so far is scored by [computeGlobalSegmentEffort], the matcher the
/// server's segment-match function bundles (the `segments` pair), so the
/// phone says "Finished!" only for a run the board would time: checkpoints in
/// order, the 25% length guard, the box slack and the gap rule all come from
/// that one function, and the effort must then pass the physics check
/// segment-match applies before it writes one
/// ([globalSegmentEffortPhysicsRefusal]). The start is the matcher's own
/// start rule (the start box's exit edge crossed forward, or a first fix
/// within the slack past it), read with the same [GateCrossingDetector].
/// "Timing started" is said once, and again only after the runner went
/// further than [kLiveCourseRestartSaidM] and came back into the start box.
///
/// While timing, the tracker also walks the course's checkpoints by the
/// matcher's own rule ([advanceCheckpointWalk]) for the live map's ticks,
/// and measures the runner against the course line for the off-course
/// warning, which names the next checkpoint. It follows the runner along the
/// course line by the attempt diagnosis's own rule ([CourseLinePlacer]) and
/// warns once when they get past a checkpoint they have not passed, so they
/// know before the finish that the board will not time the run (#1438). It
/// measures as the diagnosis does: every fix of the run's line
/// ([trackLine]) at its line position, at the distance the diagnosis's own
/// index gives it (a fix the timer skips still counts towards it), and the
/// finish entered by [attemptFinishEntry], measured from the interpolated
/// start crossing to the interpolated finish crossing.
/// [LiveCourseDetector] follows the courses near a run that chose none, and
/// tells the run screen nothing (#1661).
library;

import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';

import 'course_gates.dart'
    show GateBoxLayout, GateTimingEdges, bearingDelta, gateTimingEdges;
import 'gate_crossing.dart';
import 'park_courses.dart'
    show
        checkpointMarks,
        courseEnds,
        courseOffersWayfinding,
        parseCourseCheckpoints;
import 'route_snap.dart' show snapToPolyline;
import 'run_stats.dart' show haversineMetres;
import 'segments.dart';
import 'walk_in.dart' show DirectionsEnd, courseDirections, parseWalkIn;

/// Further than this from the course line, a runner can pass the next
/// checkpoint outside its circle and the board will not time the run, so the
/// run screen says "You're off the course" (#1446). The matcher's own
/// checkpoint tolerance.
const double kLiveCourseOffCourseM = kGlobalSegmentToleranceM;

/// Back within this of the line, the warning clears. Ten metres inside the
/// tolerance, so GPS jitter at the edge does not flick the warning on and off
/// and re-say it.
const double kLiveCourseBackOnCourseM = kGlobalSegmentToleranceM - 10;

/// The course line survey's station step (`course_line_survey`, issue
/// #1588): one station every 10 m of the line.
const double kLineSurveyStationM = 10;

/// The most a station's spread widens the off-course warning. Past this,
/// a wide spread says more about the line than about GPS, and the warning
/// would stop guarding the checkpoints at all (decisions § 2952).
const double kLiveCourseSpreadCapM = 15;

/// Per station of a course line, how widely runners' GPS spreads sideways
/// of it (the survey's interquartile range, `park_course_line_spread`).
/// Where it is wide (trees, a canyon), the off-course warning allows that
/// much more, up to [kLiveCourseSpreadCapM], before it speaks. A point with
/// no surveyed station within half a step gets nothing extra, so a course
/// with no survey warns exactly as before.
class CourseLineSpread {
  CourseLineSpread(Iterable<({int stationM, double iqrM})> stations) {
    final sorted = [
      for (final s in stations)
        if (s.stationM >= 0 && s.iqrM.isFinite && s.iqrM >= 0) s,
    ]..sort((a, b) => a.stationM.compareTo(b.stationM));
    for (final s in sorted) {
      _stationM.add(s.stationM);
      _iqrM.add(s.iqrM);
    }
  }

  final List<int> _stationM = [];
  final List<double> _iqrM = [];

  bool get isEmpty => _stationM.isEmpty;

  /// The metres the warning widens by at [alongM] along the course line.
  double extraAt(double alongM) {
    if (_stationM.isEmpty || !alongM.isFinite) return 0;
    var lo = 0;
    var hi = _stationM.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_stationM[mid] < alongM) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var best = -1;
    var bestGap = double.infinity;
    for (final k in [lo - 1, lo]) {
      if (k < 0 || k >= _stationM.length) continue;
      final gap = (_stationM[k] - alongM).abs();
      if (gap < bestGap) {
        bestGap = gap;
        best = k;
      }
    }
    if (best < 0 || bestGap > kLineSurveyStationM / 2) return 0;
    return math.min(_iqrM[best], kLiveCourseSpreadCapM);
  }
}

/// A runner back in the start box who got no further than this from the
/// start line was jitter across it, or a stride out and back, so leaving the
/// box again restarts the timing without saying "Timing started" twice. The
/// matcher's own tolerance, past any GPS wander at a standing start.
const double kLiveCourseRestartSaidM = kGlobalSegmentToleranceM;

/// The geometry a park course is timed by, read as the server reads it: the
/// segment's polyline, length and lines, and the course's checkpoints. Null
/// when the course has no usable pair of lines (it is then matched by the
/// circles, which this does not follow live) or checkpoints the parser
/// refuses (the server does not score it at all).
GlobalSegmentGeometry? liveCourseGeometry(ParkCourseListing listing) {
  final segment = listing.segment;
  final checkpoints = parseCourseCheckpoints(listing.course.checkpoints);
  if (checkpoints == null) return null;
  Gate? gate(double? lat, double? lng, double? bearing, double? halfWidth) {
    if (lat == null || lng == null || bearing == null || halfWidth == null) {
      return null;
    }
    final g =
        Gate(lat: lat, lng: lng, bearingDeg: bearing, halfWidthM: halfWidth);
    return gateUsable(g) ? g : null;
  }

  final start = gate(segment.startGateLat, segment.startGateLng,
      segment.startGateBearingDeg, segment.startGateHalfWidthM);
  final end = gate(segment.endGateLat, segment.endGateLng,
      segment.endGateBearingDeg, segment.endGateHalfWidthM);
  final points = ApiClient.globalSegmentGeometry(segment);
  if (start == null || end == null || points.length < 2) return null;
  if (!(segment.distanceM > 0)) return null;
  return GlobalSegmentGeometry(
    points: points,
    distanceM: segment.distanceM,
    checkpoints: [
      for (final c in checkpoints) Waypoint(lat: c.lat, lng: c.lng),
    ],
    startGate: start,
    endGate: end,
  );
}

/// A followed route's park course as the Run page holds it: what the course
/// is timed by, and the stored walk to its start line, which the map draws
/// and the distance to the start is read along (`CourseWalkLeft`). It is no
/// part of [geometry], so the tracker, the off-course warning and the run's
/// own distance never see it.
class FollowedCourse {
  const FollowedCourse({
    required this.geometry,
    this.walkIn,
    this.directions,
    this.hasTurn = false,
    this.laps,
    this.courseId,
    this.name,
  });

  final GlobalSegmentGeometry geometry;

  /// The course's name, for the to-go chip and "Timing started".
  final String? name;

  /// The park course's id, for its line spread ([CourseLineSpread]).
  final String? courseId;
  final List<({double lat, double lng})>? walkIn;

  /// Where the Run page's course card sends the runner for directions
  /// ([followedCourseDirections]); null when it offers none.
  final ({({double lat, double lng}) to, DirectionsEnd end})? directions;

  /// For the card's start-box sentence, as the course page says it: whether
  /// the course marks a Turn around, and its laps.
  final bool hasTurn;
  final int? laps;
}

/// Where directions to a followed course end, by the one rule every
/// directions button reads ([courseDirections], decisions § 2937), from the
/// same start the course page gives it: the centre of the start line the
/// Run page's map draws its box on. Null for a closed course, which invites
/// nobody to its start, as on its page.
({({double lat, double lng}) to, DirectionsEnd end})? followedCourseDirections(
  ParkCourseRow course,
  GlobalSegmentGeometry geometry,
) {
  if (!courseOffersWayfinding(course.status)) return null;
  final start = geometry.startGate;
  final finish = geometry.endGate;
  final ends = courseEnds(
    line: [for (final w in geometry.points) (lat: w.lat, lng: w.lng)],
    gates: start == null || finish == null
        ? null
        : (start: start, finish: finish),
  );
  if (ends == null) return null;
  return courseDirections(ends.start, parseWalkIn(course.walkIn));
}

/// Whether a followed course's map marks a Turn around, by the course
/// page's own rule ([checkpointMarks]).
bool followedCourseHasTurn(
  ParkCourseRow course,
  GlobalSegmentGeometry geometry,
) =>
    checkpointMarks(
      checkpoints: [
        for (final c in geometry.checkpoints) (lat: c.lat, lng: c.lng),
      ],
      line: [for (final w in geometry.points) (lat: w.lat, lng: w.lng)],
      shape: course.courseShape,
    ).any((m) => m.isTurn);

/// The stored walk to [course]'s start line ([parseWalkIn]), for the Run
/// page's maps. Null when the course stores none, the value cannot be read,
/// or the course is closed and invites nobody to its start, as on its page.
List<({double lat, double lng})>? followedCourseWalk(ParkCourseRow course) =>
    courseOffersWayfinding(course.status)
        ? parseWalkIn(course.walkIn)?.line
        : null;

enum LiveCoursePhase {
  /// Not yet out of the start box going forward.
  waiting,

  /// Out of the start box; the board has not timed the run yet.
  timing,

  /// The board would time the run; [LiveCourseTracker.finishedSeconds] holds
  /// the course time.
  finished,
}

enum LiveCourseEventKind {
  started,
  finished,

  /// Timing, and further than [kLiveCourseOffCourseM] from the course line.
  offCourse,

  /// Back within [kLiveCourseBackOnCourseM] of the line after [offCourse].
  backOnCourse,

  /// Timing, and the matcher's checkpoint walk passed checkpoint
  /// [LiveCourseEvent.checkpoint] of [LiveCourseEvent.checkpointCount]
  /// (#1438). Several passed on one fix say only the last.
  checkpoint,

  /// Timing, and the runner got past checkpoint [LiveCourseEvent.checkpoint]
  /// without passing it in order, or entered the finish box without it: the
  /// diagnosis's `skipped_checkpoint` rule, so the board will not time the
  /// run unless they go back to it (#1438). Said once per checkpoint.
  missedCheckpoint,
}

class LiveCourseEvent {
  const LiveCourseEvent.started()
      : kind = LiveCourseEventKind.started,
        timeSeconds = null,
        checkpoint = null,
        checkpointCount = null;
  const LiveCourseEvent.finished(double this.timeSeconds)
      : kind = LiveCourseEventKind.finished,
        checkpoint = null,
        checkpointCount = null;
  const LiveCourseEvent.offCourse()
      : kind = LiveCourseEventKind.offCourse,
        timeSeconds = null,
        checkpoint = null,
        checkpointCount = null;
  const LiveCourseEvent.backOnCourse()
      : kind = LiveCourseEventKind.backOnCourse,
        timeSeconds = null,
        checkpoint = null,
        checkpointCount = null;
  const LiveCourseEvent.checkpoint(int this.checkpoint, int this.checkpointCount)
      : kind = LiveCourseEventKind.checkpoint,
        timeSeconds = null;
  const LiveCourseEvent.missedCheckpoint(
      int this.checkpoint, int this.checkpointCount)
      : kind = LiveCourseEventKind.missedCheckpoint,
        timeSeconds = null;

  final LiveCourseEventKind kind;

  /// The course time, for [LiveCourseEventKind.finished].
  final double? timeSeconds;

  /// The checkpoint passed, counted from 1, for
  /// [LiveCourseEventKind.checkpoint]; the one missed, for
  /// [LiveCourseEventKind.missedCheckpoint].
  final int? checkpoint;

  /// How many checkpoints the course has, with [checkpoint].
  final int? checkpointCount;
}

/// Where the runner stands on a course.
sealed class LiveCourseProgress {
  const LiveCourseProgress();
}

/// [metres] in a straight line to the start line, standing at [from].
class CourseToStart extends LiveCourseProgress {
  const CourseToStart(this.metres, {required this.from});
  final double metres;
  final ({double lat, double lng}) from;
}

class CourseInStartBox extends LiveCourseProgress {
  const CourseInStartBox();
}

class CourseToFinish extends LiveCourseProgress {
  const CourseToFinish(this.metres);
  final double metres;
}

/// Where ([lat], [lng]) stands before a course is started: in its start box,
/// or how far from its start line. The tracker's own waiting rule, for the
/// page that shows it before a recording exists.
LiveCourseProgress courseApproach(
        Gate start, Gate finish, double lat, double lng) =>
    _approach(gateTimingEdges(start, finish), start, lat, lng);

LiveCourseProgress _approach(
    GateTimingEdges edges, Gate start, double lat, double lng) {
  final exit = edges.startExit;
  final at = gateProjection(exit, lat, lng);
  if (at.s <= 0 && at.s >= -edges.depthM && at.u.abs() <= exit.halfWidthM) {
    return const CourseInStartBox();
  }
  return CourseToStart(haversineMetres(lat, lng, start.lat, start.lng),
      from: (lat: lat, lng: lng));
}

/// Fed the recorder's line ([offer]) as it grows. One start and one finish
/// per recording: after the finish it says nothing more, so a runner going
/// round a loop again is not told a slower lap's time over the one that
/// already counts.
///
/// [activityType] is the recording's `runs.activity_type`, which the physics
/// check reads (a ride is held to its own ceiling).
class LiveCourseTracker {
  LiveCourseTracker(GlobalSegmentGeometry segment, {String? activityType})
      : this._(segment, gateTimingEdges(segment.startGate!, segment.endGate!),
            activityType);

  LiveCourseTracker._(this.segment, this._edges, this.activityType)
      // An out-and-back finishes back through the start box's exit edge, so
      // re-entering there is the finish, not a restart.
      : _finishesThroughStartExit = _edges.layout == GateBoxLayout.shared &&
            bearingDelta(segment.startGate!.bearingDeg,
                    segment.endGate!.bearingDeg) >
                90 {
    _startDetector = GateCrossingDetector(_edges.startExit);
    _entryDetector = GateCrossingDetector(_edges.finishEntry);
    _courseCoords = [
      for (final p in segment.points) [p.lng, p.lat],
    ];
  }

  /// A tracker for [segment], or null when it has no usable pair of lines.
  static LiveCourseTracker? forSegment(GlobalSegmentGeometry segment,
      {String? activityType}) {
    final s = segment.startGate;
    final e = segment.endGate;
    if (s == null || e == null || !gateUsable(s) || !gateUsable(e)) {
      return null;
    }
    if (segment.points.length < 2 || !(segment.distanceM > 0)) return null;
    return LiveCourseTracker(segment, activityType: activityType);
  }

  final GlobalSegmentGeometry segment;
  final String? activityType;
  final GateTimingEdges _edges;
  final bool _finishesThroughStartExit;
  late GateCrossingDetector _startDetector;
  late GateCrossingDetector _entryDetector;
  late final List<List<double>> _courseCoords;

  LiveCoursePhase _phase = LiveCoursePhase.waiting;
  LiveCoursePhase get phase => _phase;

  double? _finishedSeconds;
  double? get finishedSeconds => _finishedSeconds;

  DateTime? _finishedStartedAt;

  /// When the time in [finishedSeconds] started: the effort's `started_at`.
  DateTime? get finishedStartedAt => _finishedStartedAt;

  int _seen = 0;
  double _prevMs = double.negativeInfinity;

  /// "Timing started" has been said and no return to the start box since
  /// has gone further than [kLiveCourseRestartSaidM], so a restart is
  /// silent.
  bool _startSaid = false;

  /// The furthest this attempt has got from the start line's centre.
  double _attemptReachM = 0;

  /// The distance covered at the latest fix the timer reads.
  double _coveredM = 0;
  Waypoint? _prevFix;

  /// The index in [_line] of the latest fix the timer reads; -1 before one.
  int _prevIdx = -1;
  bool _wasInFinish = false;
  GateProjection _prevEntry = (s: double.nan, u: double.nan);

  /// The run's line so far ([trackLine]: every fix but the off-track ones),
  /// in order: what the checkpoint walk and the course line placer read,
  /// index for index as the diagnosis reads it.
  final List<Waypoint> _line = [];

  /// The distance covered at each of [_line], summed over every fix of it
  /// as the diagnosis's distance index sums it.
  final List<double> _cum = [];

  /// Follows the runner along the course line while timing; null otherwise.
  CourseLinePlacer? _placer;

  /// The next index of [_line] the placer is to place.
  int _placeFrom = 0;

  /// The highest checkpoint the missed warning has named this attempt; 0
  /// when none.
  int _missedWarned = 0;

  /// This fix entered the finish box while timing, untimed, having covered
  /// the length guard's lower bound: the diagnosis's `entered`.
  bool _enteredUntimed = false;

  /// The checkpoint the runner got past without passing, 1-based, while it
  /// is still not passed; null otherwise.
  int? get missedCheckpoint =>
      _missedWarned > _checkpointsPassed && _phase == LiveCoursePhase.timing
          ? _missedWarned
          : null;

  int _checkpointsPassed = 0;
  int _walkFrom = 0;

  /// How many of the course's checkpoints this attempt has passed, in order,
  /// by the matcher's own rule ([advanceCheckpointWalk]). Zero until timing
  /// starts; all of them once finished.
  int get checkpointsPassed => _phase == LiveCoursePhase.finished
      ? segment.checkpoints.length
      : _checkpointsPassed;

  /// The checkpoint to head for, 1-based; null when every one is passed.
  int? get nextCheckpoint => checkpointsPassed < segment.checkpoints.length
      ? checkpointsPassed + 1
      : null;

  double? _offsetM;

  /// How far the latest fix is from the course line, while timing; null
  /// otherwise.
  double? get offsetFromLineM => _offsetM;

  bool _offCourse = false;

  /// The spread allowance in force when the runner went off course. The
  /// back-on test uses it rather than the allowance where the runner stands
  /// now: the allowance changes station to station by up to
  /// [kLiveCourseSpreadCapM], more than the 10 m between the two thresholds,
  /// so reading it fresh lets one steady offset flap off and on, and each
  /// flip is spoken.
  double _offExtraM = 0;

  /// The course line's measured spread; null until read, and on any course
  /// with no survey. Read after the tracker exists, so it is settable.
  CourseLineSpread? lineSpread;

  /// Timing and off the course line: the run screen's warning.
  bool get offCourse => _offCourse;

  /// The distance covered at the start: at the interpolated start crossing,
  /// or at the first fix when the run starts just past the line.
  double _coveredAtStartM = 0;

  /// Where the latest fix stands on the course; null before the first fix
  /// and once finished. Counted along the run rather than snapped to the
  /// course line, so a loop's shared start and finish, or a lapped course
  /// passing the same ground twice, cannot jump it.
  LiveCourseProgress? get progress {
    switch (_phase) {
      case LiveCoursePhase.finished:
        return null;
      case LiveCoursePhase.timing:
        final left = segment.distanceM - (_coveredM - _coveredAtStartM);
        return CourseToFinish(left < 0 ? 0 : left);
      case LiveCoursePhase.waiting:
        final fix = _prevFix;
        if (fix == null) return null;
        return _approach(_edges, segment.startGate!, fix.lineLat, fix.lineLng);
    }
  }

  /// Reads the fixes [line] gained since the last call. [line] is the
  /// recorder's line ([RunSnapshot.track]), which only grows; a shorter one
  /// is a new recording and starts over. Returns what changed, oldest first.
  List<LiveCourseEvent> offer(List<Waypoint> line) {
    if (line.length < _seen) _reset();
    final events = <LiveCourseEvent>[];
    for (var i = _seen; i < line.length; i++) {
      if (_phase == LiveCoursePhase.finished) break;
      final p = line[i];
      if (p.offTrack) continue;
      final at = _line.length;
      final prev = at > 0 ? _line[at - 1] : null;
      _line.add(p);
      _cum.add(prev == null
          ? 0
          : _cum[at - 1] +
              haversineMetres(prev.lineLat, prev.lineLng, p.lineLat, p.lineLng));
      _offerFix(line, i, at, events);
    }
    _seen = line.length;
    return events;
  }

  /// Whether stopping now leaves a course started and not timed: out of the
  /// start box, and the recording so far is not one the board would time
  /// (a recording that ends in the finish box counts, by the matcher's tail
  /// rule).
  bool stopsShort(List<Waypoint> line) {
    if (_phase != LiveCoursePhase.timing) return false;
    return _boardEffort(line) == null;
  }

  /// The effort the board keeps for [line]: the matcher's, unless the
  /// physics check refuses it, since segment-match then writes no time
  /// (decisions § 2616). A refused effort is not "Finished!".
  GlobalSegmentEffortResult? _boardEffort(List<Waypoint> line) {
    final effort = computeGlobalSegmentEffort(line, segment);
    if (effort == null) return null;
    final refusal = globalSegmentEffortPhysicsRefusal(
        line, effort, segment.distanceM, activityType);
    return refusal == null ? effort : null;
  }

  /// The recording stopped on [line]: a run still timing that the board
  /// times as it ends is finished here, at the board's time, and returned.
  /// That is a recording whose last stretch is in the finish box, or up to
  /// [kGlobalSegmentBoxSlackM] short of it, without having entered: the
  /// matcher's tail rule, which no live fix can decide, since the runner may
  /// yet cross the line and be timed at the crossing. The watches settle the
  /// same way. Null when nothing more is finished.
  LiveCourseEvent? settle(List<Waypoint> line) {
    if (_phase != LiveCoursePhase.timing) return null;
    final effort = _boardEffort(line);
    if (effort == null) return null;
    _phase = LiveCoursePhase.finished;
    _finishedSeconds = effort.timeSeconds;
    _finishedStartedAt = effort.startedAt;
    _clearAttempt();
    return LiveCourseEvent.finished(effort.timeSeconds);
  }

  void _reset() {
    _startDetector = GateCrossingDetector(_edges.startExit);
    _entryDetector = GateCrossingDetector(_edges.finishEntry);
    _phase = LiveCoursePhase.waiting;
    _finishedSeconds = null;
    _finishedStartedAt = null;
    _seen = 0;
    _prevMs = double.negativeInfinity;
    _startSaid = false;
    _attemptReachM = 0;
    _coveredM = 0;
    _coveredAtStartM = 0;
    _prevFix = null;
    _prevIdx = -1;
    _wasInFinish = false;
    _prevEntry = (s: double.nan, u: double.nan);
    _line.clear();
    _cum.clear();
    _clearAttempt();
  }

  void _clearAttempt() {
    _checkpointsPassed = 0;
    _walkFrom = 0;
    _offsetM = null;
    _offCourse = false;
    _offExtraM = 0;
    _placer = null;
    _placeFrom = 0;
    _missedWarned = 0;
    _enteredUntimed = false;
  }

  /// Walks the checkpoints over the line since the last walk, through
  /// [_line] index [at], and measures that fix against the course line,
  /// while timing. Adds what changed to [events].
  void _follow(int at, List<LiveCourseEvent> events) {
    if (_phase != LiveCoursePhase.timing) return;
    final checkpoints = segment.checkpoints;
    final count = checkpoints.length;
    final before = _checkpointsPassed;
    final walk = advanceCheckpointWalk(_line, checkpoints,
        passed: _checkpointsPassed,
        fromIdx: _walkFrom,
        toIdx: at,
        toleranceM: kGlobalSegmentToleranceM);
    _checkpointsPassed = walk.passed;
    _walkFrom = walk.nextIdx;
    if (walk.passed > before) {
      events.add(LiveCourseEvent.checkpoint(walk.passed, count));
    }
    _watchForMissed(at, events);
    final lat = _line[at].lineLat;
    final lng = _line[at].lineLng;
    final snap = snapToPolyline((lng: lng, lat: lat), _courseCoords);
    final offset = snap?.offsetM;
    _offsetM = offset;
    if (snap == null || offset == null) return;
    final extra = lineSpread?.extraAt(snap.alongM) ?? 0;
    if (!_offCourse && offset > kLiveCourseOffCourseM + extra) {
      _offCourse = true;
      _offExtraM = extra;
      events.add(const LiveCourseEvent.offCourse());
    } else if (_offCourse && offset < kLiveCourseBackOnCourseM + _offExtraM) {
      _offCourse = false;
      events.add(const LiveCourseEvent.backOnCourse());
    }
  }

  /// The diagnosis's `skipped_checkpoint` rule, live: the next checkpoint
  /// is not passed and the runner is placed further along the course line
  /// than it (plus the tolerance), or entered the finish box without it.
  /// Said once per checkpoint, so jitter cannot repeat it; going back and
  /// passing it, then missing a later one, warns again for that one.
  /// Every fix of the line since the last call is placed, the ones the
  /// timer skips included, as the diagnosis places its window.
  void _watchForMissed(int at, List<LiveCourseEvent> events) {
    final placer = _placer;
    if (placer == null) return;
    for (var k = _placeFrom; k <= at; k++) {
      placer.place(_line[k].lineLat, _line[k].lineLng, _cum[k]);
    }
    _placeFrom = at + 1;
    final count = segment.checkpoints.length;
    final passed = _checkpointsPassed;
    final entered = _enteredUntimed;
    _enteredUntimed = false;
    if (passed >= count || passed + 1 <= _missedWarned) return;
    final cap = placer.checkpointAlongM(passed) + kGlobalSegmentToleranceM;
    if (entered || placer.furthestM > cap) {
      _missedWarned = passed + 1;
      events.add(LiveCourseEvent.missedCheckpoint(passed + 1, count));
    }
  }

  /// [i] indexes the recorder's [line]; [at] the same fix in [_line].
  void _offerFix(
      List<Waypoint> line, int i, int at, List<LiveCourseEvent> events) {
    final before = _prevIdx;
    final event = _decide(line, i, at);
    if (event != null) events.add(event);
    if (_prevIdx == before || _phase != LiveCoursePhase.timing) return;
    _follow(at, events);
  }

  LiveCourseEvent? _decide(List<Waypoint> line, int i, int at) {
    final p = line[i];
    final ts = p.timestamp;
    if (ts == null) return null;
    final tMs = ts.millisecondsSinceEpoch.toDouble();
    final lat = p.lineLat;
    final lng = p.lineLng;
    if (!lat.isFinite || !lng.isFinite || tMs <= _prevMs) return null;
    final gapS = (tMs - _prevMs) / 1000;
    final prevIdx = _prevIdx;
    _coveredM = _cum[at];
    _prevFix = p;
    _prevMs = tMs;
    _prevIdx = at;
    final first = prevIdx < 0;
    if (_phase == LiveCoursePhase.timing) {
      final start = segment.startGate!;
      _attemptReachM = math.max(
          _attemptReachM, haversineMetres(lat, lng, start.lat, start.lng));
    }

    final fix = GateFix(lat: lat, lng: lng, tMs: tMs, coveredM: _coveredM);
    final startCrossing = _startDetector.offer(fix);
    final entryCrossing = _entryDetector.offer(fix);

    final entry = _edges.finishEntry;
    final inFinish = gateProjection(entry, lat, lng);
    final nowInFinish = inFinish.s >= 0 &&
        inFinish.s <= _edges.depthM &&
        inFinish.u.abs() <= entry.halfWidthM;
    final enteredFinish = (nowInFinish && !_wasInFinish) ||
        entryCrossing?.direction == GateDirection.forward;
    _wasInFinish = nowInFinish;
    // The finish as the attempt diagnosis reads it, for the warning.
    final entered = attemptFinishEntry(
      endCrossing: entryCrossing,
      hasPrev: prevIdx >= 0,
      gapS: gapS,
      prevEntry: _prevEntry,
      inFinish: inFinish,
      halfWidthM: entry.halfWidthM,
      prevCoveredM: prevIdx >= 0 ? _cum[prevIdx] : 0,
      coveredM: _coveredM,
      tMs: tMs,
    );
    _prevEntry = inFinish;

    if (_phase == LiveCoursePhase.timing && enteredFinish) {
      final effort = _boardEffort(line.sublist(0, i + 1));
      if (effort != null) {
        _phase = LiveCoursePhase.finished;
        _finishedSeconds = effort.timeSeconds;
        _finishedStartedAt = effort.startedAt;
        _clearAttempt();
        return LiveCourseEvent.finished(effort.timeSeconds);
      }
    }
    if (_phase == LiveCoursePhase.timing && entered != null) {
      _enteredUntimed = entered.coveredM - _coveredAtStartM >=
          segment.distanceM * (1 - kGlobalSegmentLengthTolerance);
    }

    if (startCrossing != null) {
      if (startCrossing.direction == GateDirection.forward) {
        if (_phase == LiveCoursePhase.waiting) {
          _startTiming(prevIdx, startCrossing.coveredM);
          return _sayStarted();
        }
      } else if (_phase == LiveCoursePhase.timing &&
          !_finishesThroughStartExit) {
        // Back into the start box: the start the board reads is the next
        // forward exit. It is said again only after a real restart, not
        // after jitter across the line.
        if (_attemptReachM > kLiveCourseRestartSaidM) _startSaid = false;
        _phase = LiveCoursePhase.waiting;
        _clearAttempt();
      }
    } else if (first && _phase == LiveCoursePhase.waiting) {
      final atStart = gateProjection(_edges.startExit, lat, lng);
      if (atStart.s >= 0 &&
          atStart.s <= kGlobalSegmentBoxSlackM &&
          atStart.u.abs() <= _edges.startExit.halfWidthM) {
        _startTiming(at, _coveredM);
        return _sayStarted();
      }
    }
    return null;
  }

  LiveCourseEvent? _sayStarted() {
    if (_startSaid) return null;
    _startSaid = true;
    return const LiveCourseEvent.started();
  }

  /// Checkpoints count, and the placer places, from [_line] index
  /// [fromIdx]: the fix before the start crossing, as the matcher and the
  /// diagnosis open the attempt. [startCoveredM] is the distance at the
  /// crossing itself.
  void _startTiming(int fromIdx, double startCoveredM) {
    _phase = LiveCoursePhase.timing;
    _clearAttempt();
    _attemptReachM = 0;
    _walkFrom = fromIdx < 0 ? 0 : fromIdx;
    _coveredAtStartM = startCoveredM;
    if (segment.checkpoints.isNotEmpty) {
      _placer = CourseLinePlacer(segment,
          fromCoveredM: _cum[_walkFrom], toleranceM: kGlobalSegmentToleranceM);
      _placeFrom = _walkFrom;
    }
  }
}

/// How near the runner a course's start line must be, when the recording
/// starts (or at the second look), for the course to be followed silently.
const double kLiveCourseDetectRadiusM = 400;

/// How far into a recording without a found course the run screen looks once
/// more.
const double kLiveCourseSecondLookM = 200;

/// The box the nearby-course read asks for: [radiusM] (live timing's
/// [kLiveCourseDetectRadiusM] unless said) around ([lat], [lng]). Only this
/// box leaves the phone.
({double minLat, double minLng, double maxLat, double maxLng}) courseSearchBox(
    double lat, double lng,
    {double radiusM = kLiveCourseDetectRadiusM}) {
  const metresPerDeg = 111195.0;
  final dLat = radiusM / metresPerDeg;
  final cosLat = math.cos(lat * math.pi / 180).abs();
  final dLng =
      math.min(180.0, radiusM / (metresPerDeg * math.max(cosLat, 1e-6)));
  return (
    minLat: math.max(-90.0, lat - dLat),
    minLng: math.max(-180.0, lng - dLng),
    maxLat: math.min(90.0, lat + dLat),
    maxLng: math.min(180.0, lng + dLng),
  );
}

/// A park course near the runner that they did not choose: its name and the
/// geometry it is timed by.
class LiveCourseCandidate {
  const LiveCourseCandidate(
      {required this.name,
      required this.segment,
      this.courseId,
      this.segmentId,
      this.routeId});

  /// The course's short name when it has one (#1661 § 5), else its full one.
  final String name;
  final String? courseId;

  /// `global_segments.id`, what `run_park_course_times` names the course by.
  final String? segmentId;

  /// The course's own route: a run that followed it chose the course
  /// (`private.run_chose_global_segment`).
  final String? routeId;
  final GlobalSegmentGeometry segment;
}

/// The courses in [listings] that can be followed live and whose start line
/// is within [kLiveCourseDetectRadiusM] of ([lat], [lng]).
List<LiveCourseCandidate> nearbyCourseCandidates(
  List<ParkCourseListing> listings,
  double lat,
  double lng,
) {
  final out = <LiveCourseCandidate>[];
  for (final listing in listings) {
    if (listing.course.status == 'closed') continue;
    final geometry = liveCourseGeometry(listing);
    final start = geometry?.startGate;
    if (geometry == null || start == null) continue;
    if (haversineMetres(lat, lng, start.lat, start.lng) >
        kLiveCourseDetectRadiusM) {
      continue;
    }
    out.add(LiveCourseCandidate(
        name: listing.course.shortName ?? listing.segment.name,
        segment: geometry,
        courseId: listing.course.id,
        segmentId: listing.segment.id,
        routeId: listing.course.routeId));
  }
  return out;
}

/// Follows every candidate course of a run that chose none, and says
/// nothing: being near a start line is not choosing a course (#1661), so
/// [offer] and [settle] return no events and the trackers' own are dropped
/// here. All it keeps is [times], the courses the board would time the
/// recording on, for the finished summary to read offline.
class LiveCourseDetector {
  LiveCourseDetector(List<LiveCourseCandidate> candidates,
      {String? activityType})
      : _entries = [
          for (final c in candidates)
            if (LiveCourseTracker.forSegment(c.segment,
                    activityType: activityType)
                case final t?)
              (candidate: c, tracker: t),
        ];

  final List<({LiveCourseCandidate candidate, LiveCourseTracker tracker})>
      _entries;

  bool get isEmpty => _entries.isEmpty;

  void offer(List<Waypoint> line) {
    for (final e in _entries) {
      e.tracker.offer(line);
    }
  }

  /// The recording stopped on [line]: a course the board times only as the
  /// recording ends is finished here ([LiveCourseTracker.settle]).
  void settle(List<Waypoint> line) {
    for (final e in _entries) {
      e.tracker.settle(line);
    }
  }

  /// The courses the recording has covered so far, with the board's time and
  /// when it started.
  List<
      ({
        LiveCourseCandidate candidate,
        double timeSeconds,
        DateTime? startedAt,
      })> get times => [
        for (final e in _entries)
          if (e.tracker.finishedSeconds case final s?)
            (
              candidate: e.candidate,
              timeSeconds: s,
              startedAt: e.tracker.finishedStartedAt,
            ),
      ];
}
