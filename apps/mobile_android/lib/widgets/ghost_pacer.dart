import 'package:core_models/core_models.dart';
import 'package:run_recorder/run_recorder.dart' show WorkoutStep;

/// The structured-workout pace dot: where a runner holding the step's target
/// pace would be on the followed route.
///
/// It sets off from [fromM], the runner's own place on the route when the step
/// began, and goes the way they are going ([sense]: 1 as the line is drawn, -1
/// against it). Measured from the route's first point, as it used to be, the
/// dot of a rep that started three kilometres in was drawn back at the start
/// line (issue #1636 § 9).
///
/// Null when there is no dot to draw: nothing elapsed yet, no pace, or the
/// dot has run off the end of an open line. A closed line is run round again.
Waypoint? ghostPacerPosition({
  required RouteLine line,
  required double fromM,
  required Duration elapsed,
  required int targetPaceSecPerKm,
  int sense = 1,
}) {
  if (elapsed.inMilliseconds <= 0) return null;
  if (targetPaceSecPerKm <= 0) return null;
  if (!fromM.isFinite) return null;
  final ahead = 1000.0 / targetPaceSecPerKm * elapsed.inMilliseconds / 1000.0;
  var at = fromM + (sense < 0 ? -ahead : ahead);
  if (at < 0 || at > line.totalM) {
    if (!line.closed) return null;
    at %= line.totalM;
  }
  final p = line.pointAt(at);
  return Waypoint(lat: p.lat, lng: p.lng);
}

/// The dot for the current workout [step], or null when the step has no pace
/// for it to follow. Every step of a walk-run session is unpaced
/// ([WorkoutStep.paced] is false): its `targetPaceSecPerKm` is the plan's easy
/// pace, kept only for the distance estimate, and a dot moving at it would
/// pace a walk at a run. Nor has a step whose pace nobody could read one
/// ([WorkoutStep.gradesPace]). No walking pace is invented in its place, because
/// the plan prescribes the walk by time alone.
Waypoint? workoutGhostPosition({
  required RouteLine line,
  required WorkoutStep step,
  required GhostAnchor anchor,
  required Duration stepElapsed,
}) {
  final fromM = anchor.fromM;
  if (!step.gradesPace || fromM == null) return null;
  return ghostPacerPosition(
    line: line,
    fromM: fromM,
    sense: anchor.sense,
    elapsed: stepElapsed - anchor.stepElapsed,
    targetPaceSecPerKm: step.targetPaceSecPerKm,
  );
}

/// Where on the route the workout step being run began, and which way the
/// runner was going. A step that begins before the route is joined has no
/// place on it: the dot then sets off from where the runner joins, at the
/// moment they do.
class GhostAnchor {
  int? _step;

  /// The place on the line the dot sets off from; null until the runner is on
  /// the route during this step.
  double? fromM;
  int sense = 1;

  /// How far into the step the runner was when [fromM] was taken.
  Duration stepElapsed = Duration.zero;

  void note({
    required int step,
    required double? alongM,
    required bool reverse,
    required Duration stepElapsed,
  }) {
    if (step != _step) {
      _step = step;
      fromM = null;
    }
    if (fromM != null || alongM == null) return;
    fromM = alongM;
    sense = reverse ? -1 : 1;
    this.stepElapsed = stepElapsed;
  }

  void reset() {
    _step = null;
    fromM = null;
    sense = 1;
    stepElapsed = Duration.zero;
  }
}
