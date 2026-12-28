import 'package:core_models/core_models.dart'
    show PlanWorkoutRow, TrainingPlanRow;
import 'package:flutter/foundation.dart' show debugPrint, listEquals;
import 'package:run_recorder/run_recorder.dart'
    show WorkoutStep, expandWorkoutSteps;

import 'training.dart' show resolveTrainingPaces;
import 'workout_structure.dart' show readWorkoutStructure;

/// The symbolic pace bag that resolves `'easy'`, `'jog'`, `'tempo'`, etc. for
/// [expandWorkoutSteps]. Plans on this codebase don't store an explicit
/// `paces` jsonb — the bag is re-derived from the goal with the same
/// `resolveTrainingPaces` the generator uses, so the running-time bands match
/// what the editor showed.
///
/// One derivation for every surface that executes a workout: the run screen's
/// runner and the step list the phone pushes to a watch. Two copies would let
/// the wrist run a rep at a different pace from the phone.
///
/// Empty on a null plan, and on a plan whose goal cannot be resolved (a NaN
/// goal pace, a zero-distance goal): the expander then falls back to each
/// step's own target, which is a hint degrading rather than a run failing.
Map<String, int> planPaceBag(TrainingPlanRow? plan) {
  if (plan == null) return const {};
  try {
    final tp = resolveTrainingPaces(
      goalDistanceM: plan.goalDistanceM,
      goalTimeSec: plan.goalTimeSeconds,
      recent5kSec: plan.current5kSeconds,
    );
    return <String, int>{
      'easy': tp.easy,
      'jog': tp.easy + 60,
      'marathon': tp.marathon,
      'tempo': tp.tempo,
      'interval': tp.interval,
      'repetition': tp.repetition,
    };
  } catch (e, st) {
    debugPrint('planPaceBag failed for plan ${plan.id}: $e\n$st');
    return const {};
  }
}

/// Whether any paced step of [workout] takes its target from [planPaceBag],
/// so it has no pace to run to when the plan could not be read.
bool workoutUsesPlanPaces(PlanWorkoutRow workout) {
  List<int> targets(Map<String, int> paces) => [
        for (final s in expandPlanWorkoutSteps(workout, paces: paces))
          if (s.paced) s.targetPaceSecPerKm,
      ];
  const marked = {
    'easy': 1,
    'jog': 1,
    'marathon': 1,
    'tempo': 1,
    'interval': 1,
    'repetition': 1,
  };
  return !listEquals(targets(const {}), targets(marked));
}

/// Expand a planned workout into the steps a runner executes, with its own
/// tolerance and its own fallback target for an unstructured session.
///
/// Steps that can't be run (an older row, decisions § 3111) are ignored and
/// the session falls back to its plain targets: its distance, else its
/// duration, else one open step, so a session that is only a note can still
/// be started. Empty for a rest day alone. A race's duration is its goal
/// time, not how long to run, so it is never a timed step.
///
/// [paces] null: the plan could not be read, so a step that takes its pace
/// from it has none and is not graded (decisions § 3452).
List<WorkoutStep> expandPlanWorkoutSteps(
  PlanWorkoutRow workout, {
  Map<String, int>? paces = const {},
}) {
  if (workout.kind == 'rest') return const [];
  return expandWorkoutSteps(
    structure: readWorkoutStructure(workout.structure)?.toJson(),
    paces: paces ?? const {},
    pacesUnread: paces == null,
    toleranceSecPerKm: workout.targetPaceToleranceSec ?? 10,
    fallbackDistanceMetres: workout.targetDistanceM,
    fallbackPaceSecPerKm: workout.targetPaceSecPerKm,
    fallbackDurationSec:
        workout.kind == 'race' ? null : workout.targetDurationSeconds,
    openWhenEmpty: true,
  );
}
