/// The Pro plan that adjusts itself around missed sessions (issue #1753): the
/// client runs [autoAdjustPlan] when the runner opens the app, and for a Pro
/// runner sends a non-null result to the `apply_plan_adjustment` RPC, which
/// re-checks it against the stored plan before writing. A free runner's client
/// only describes the result. The free re-plan suggestions (`plan_replan.dart`,
/// `plan_adaptive_replan.dart`) are separate and unchanged.
///
/// Dart twin of `apps/web/src/lib/training/plan_auto_adjust.ts` — keep in
/// lockstep.
library;

import 'plan_replan.dart';

enum AutoAdjustTrigger {
  missedSession('missed_session'),
  missedLongRun('missed_long_run'),
  missedDays('missed_days'),
  pauseReturn('pause_return');

  const AutoAdjustTrigger(this.wire);

  /// The value `plan_adjustments.trigger` stores.
  final String wire;
}

enum AutoAdjustReason {
  makeUpLong('make_up_long'),
  moveKeySession('move_key_session'),
  dropKeySession('drop_key_session'),
  reduceAfterGap('reduce_after_gap'),
  rampAfterPause('ramp_after_pause');

  const AutoAdjustReason(this.wire);

  final String wire;
}

class AutoAdjustWorkoutState {
  /// ISO date (YYYY-MM-DD).
  final String scheduledDate;
  final String kind;
  final double? targetDistanceM;

  const AutoAdjustWorkoutState({
    required this.scheduledDate,
    required this.kind,
    required this.targetDistanceM,
  });
}

class AutoAdjustChange {
  final String workoutId;
  final AutoAdjustReason reason;
  final AutoAdjustWorkoutState before;
  final AutoAdjustWorkoutState after;

  const AutoAdjustChange({
    required this.workoutId,
    required this.reason,
    required this.before,
    required this.after,
  });
}

class AutoAdjustResult {
  final AutoAdjustTrigger trigger;

  /// The plan week the adjustment changed.
  final int weekIndex;

  /// The same missed session must always produce the same key: the server
  /// applies one adjustment per plan and key, so a second open of the app, or
  /// a second device, gets the first one back instead of adjusting again.
  final String occurrenceKey;
  final List<AutoAdjustChange> changes;

  const AutoAdjustResult({
    required this.trigger,
    required this.weekIndex,
    required this.occurrenceKey,
    required this.changes,
  });
}

class AutoAdjustPause {
  final String fromIso;
  final String untilIso;

  const AutoAdjustPause({required this.fromIso, required this.untilIso});
}

class AutoAdjustInput {
  final String planId;
  final List<ReplanWeek> weeks;

  /// ISO today (YYYY-MM-DD) in the runner's time zone.
  final String todayIso;

  /// The pause the runner has just come back from, if any.
  final AutoAdjustPause? pause;

  const AutoAdjustInput({
    required this.planId,
    required this.weeks,
    required this.todayIso,
    this.pause,
  });
}

AutoAdjustResult? autoAdjustPlan(AutoAdjustInput input) {
  return null;
}

Map<String, Object?> _stateJson(AutoAdjustWorkoutState state) {
  return {
    'scheduled_date': state.scheduledDate,
    'kind': state.kind,
    'target_distance_m': state.targetDistanceM,
  };
}

/// `p_changes` of `apply_plan_adjustment`.
List<Map<String, Object?>> autoAdjustChangesJson(AutoAdjustResult result) {
  return [
    for (final c in result.changes)
      {
        'workout_id': c.workoutId,
        'reason': c.reason.wire,
        'before': _stateJson(c.before),
        'after': _stateJson(c.after),
      },
  ];
}
