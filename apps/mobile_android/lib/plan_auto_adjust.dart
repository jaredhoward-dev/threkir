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

import 'dart:math' as math;

import 'comeback.dart' show kLayoffMinDays, kReturnWeekShare;
import 'cycle_plan.dart' show daysBetweenIso;
import 'plan_adherence.dart' show MakeUpRecommendation, MissedWorkoutInput, missedWorkoutAdvice;
import 'plan_break.dart' show kBreakMinDays;
import 'plan_bulk_ops.dart' show shiftIsoDate;
import 'plan_replan.dart';
import 'training.dart' show kEasyRunFloorKm;

/// The shortest run of days with no plan workout done that counts as missed
/// days. [kBreakMinDays] or more is a break, which the break offer answers.
const int kMissedDaysMin = 3;

/// One missed session inside the run of days is a missed session, not missed
/// days.
const int kMissedDaysMinSessions = 2;

/// `apply_plan_adjustment` takes at most this many changes.
const int kAutoAdjustMaxChanges = 20;

const Set<String> _taperPhases = {'taper', 'race'};
const Set<String> _qualityKinds = {'tempo', 'interval', 'marathon_pace'};
const Set<String> _easyKinds = {'easy', 'recovery'};
const Set<String> _fixedKinds = {'rest', 'race', 'walk_run'};
const double _floorM = kEasyRunFloorKm * 1000.0;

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

/// One adjustment per plan, trigger and plan week.
String autoAdjustKey(String planId, AutoAdjustTrigger trigger, int weekIndex) {
  return '${trigger.wire}:$planId:w$weekIndex';
}

class _Slot {
  final ReplanWeek week;
  final ReplanWorkout wo;

  const _Slot(this.week, this.wo);
}

class _Pause {
  final String fromIso;
  final String untilIso;
  final int days;

  const _Pause(this.fromIso, this.untilIso, this.days);
}

class _Frame {
  final String planId;
  final List<ReplanWeek> weeks;
  final List<_Slot> slots;
  final String today;
  final String lastDay;
  final _Pause? pause;

  const _Frame({
    required this.planId,
    required this.weeks,
    required this.slots,
    required this.today,
    required this.lastDay,
    required this.pause,
  });
}

bool _isTaper(ReplanWeek week) => _taperPhases.contains(week.phase);

bool _isPast(_Frame f, ReplanWorkout wo) {
  return wo.isPast || wo.scheduledDate.compareTo(f.today) < 0;
}

bool _inPause(_Frame f, ReplanWorkout wo) {
  final pause = f.pause;
  return pause != null &&
      wo.scheduledDate.compareTo(pause.fromIso) >= 0 &&
      wo.scheduledDate.compareTo(pause.untilIso) <= 0;
}

bool _isMissed(_Frame f, ReplanWorkout wo) {
  return _isPast(f, wo) &&
      !wo.completed &&
      !wo.skipped &&
      wo.kind != 'rest' &&
      wo.kind != 'race' &&
      !_inPause(f, wo);
}

bool _canChange(_Frame f, ReplanWeek week, ReplanWorkout wo) {
  return !_isPast(f, wo) &&
      !wo.completed &&
      !wo.skipped &&
      !_isTaper(week) &&
      wo.kind != 'race' &&
      wo.scheduledDate != f.lastDay;
}

/// Whether a hard session that still counts sits on the day before or after
/// [dateIso]: a quality session, a long run or a race that was done or is
/// still ahead. A missed or skipped one put no load on the runner.
bool _hardNear(_Frame f, String dateIso, Set<String> ignoreIds) {
  final prev = shiftIsoDate(dateIso, -1);
  final next = shiftIsoDate(dateIso, 1);
  for (final slot in f.slots) {
    final wo = slot.wo;
    if (wo.scheduledDate != prev && wo.scheduledDate != next) continue;
    if (ignoreIds.contains(wo.id) || wo.skipped) continue;
    if (_isPast(f, wo) && !wo.completed) continue;
    if (_qualityKinds.contains(wo.kind) || wo.kind == 'long' || wo.kind == 'race') return true;
  }
  return false;
}

/// The earliest-dated workout that passes; the first in plan order on a tie.
ReplanWorkout? _earliest(List<ReplanWorkout> workouts, bool Function(ReplanWorkout wo) pass) {
  ReplanWorkout? found;
  for (final wo in workouts) {
    if (!pass(wo)) continue;
    if (found == null || wo.scheduledDate.compareTo(found.scheduledDate) < 0) found = wo;
  }
  return found;
}

AutoAdjustChange _keep(
  ReplanWorkout wo,
  AutoAdjustReason reason, {
  String? scheduledDate,
  String? kind,
  double? targetDistanceM,
}) {
  return AutoAdjustChange(
    workoutId: wo.id,
    reason: reason,
    before: AutoAdjustWorkoutState(
      scheduledDate: wo.scheduledDate,
      kind: wo.kind,
      targetDistanceM: wo.targetDistanceM,
    ),
    after: AutoAdjustWorkoutState(
      scheduledDate: scheduledDate ?? wo.scheduledDate,
      kind: kind ?? wo.kind,
      targetDistanceM: targetDistanceM ?? wo.targetDistanceM,
    ),
  );
}

AutoAdjustResult? _result(
  _Frame f,
  AutoAdjustTrigger trigger,
  int weekIndex,
  List<AutoAdjustChange> changes,
) {
  if (changes.isEmpty) return null;
  return AutoAdjustResult(
    trigger: trigger,
    weekIndex: weekIndex,
    occurrenceKey: autoAdjustKey(f.planId, trigger, weekIndex),
    changes: changes.take(kAutoAdjustMaxChanges).toList(),
  );
}

AutoAdjustResult? _pauseReturn(_Frame f) {
  final pause = f.pause;
  if (pause == null || pause.days < kBreakMinDays) return null;
  ReplanWeek? week;
  for (final w in f.weeks) {
    if (w.workouts.any((wo) => wo.scheduledDate.compareTo(pause.untilIso) >= 0)) {
      week = w;
      break;
    }
  }
  if (week == null || _isTaper(week)) return null;
  final factor = pause.days >= kLayoffMinDays ? kReturnWeekShare : easeOffScale;
  final changes = <AutoAdjustChange>[];
  for (final wo in week.workouts) {
    if (!_canChange(f, week, wo) || _fixedKinds.contains(wo.kind)) continue;
    final target = wo.targetDistanceM ?? 0;
    if (target <= _floorM) continue;
    final eased = math.max(_floorM, ((target * factor) / 100).floor() * 100.0);
    if (eased < target) {
      changes.add(_keep(wo, AutoAdjustReason.rampAfterPause, targetDistanceM: eased));
    }
  }
  return _result(f, AutoAdjustTrigger.pauseReturn, week.weekIndex, changes);
}

AutoAdjustResult? _missedDays(_Frame f, ReplanWeek cur) {
  if (_isTaper(cur)) return null;
  final ahead = [
    for (final wo in cur.workouts)
      if (_canChange(f, cur, wo) && wo.kind != 'rest') wo,
  ];
  final changes = <AutoAdjustChange>[];

  final firstBack = _earliest(ahead, (_) => true);
  if (firstBack != null && _qualityKinds.contains(firstBack.kind)) {
    final partner = _earliest(
      ahead,
      (wo) =>
          wo.scheduledDate.compareTo(firstBack.scheduledDate) > 0 &&
          _easyKinds.contains(wo.kind) &&
          !_hardNear(f, wo.scheduledDate, {firstBack.id, wo.id}),
    );
    if (partner != null) {
      changes.add(_keep(firstBack, AutoAdjustReason.moveKeySession, scheduledDate: partner.scheduledDate));
      changes.add(_keep(partner, AutoAdjustReason.moveKeySession, scheduledDate: firstBack.scheduledDate));
    } else {
      changes.add(_keep(firstBack, AutoAdjustReason.dropKeySession, kind: 'easy'));
    }
  }

  ReplanWorkout? lastDoneLong;
  for (final slot in f.slots) {
    final wo = slot.wo;
    if (wo.kind != 'long' || !_isPast(f, wo) || !wo.completed) continue;
    if (lastDoneLong == null || wo.scheduledDate.compareTo(lastDoneLong.scheduledDate) > 0) {
      lastDoneLong = wo;
    }
  }
  final held = lastDoneLong?.targetDistanceM ?? 0;
  final long = _earliest(ahead, (wo) => wo.kind == 'long');
  if (long != null && held > 0 && (long.targetDistanceM ?? 0) > held) {
    changes.add(_keep(long, AutoAdjustReason.reduceAfterGap, targetDistanceM: held));
  }
  return _result(f, AutoAdjustTrigger.missedDays, cur.weekIndex, changes);
}

AutoAdjustResult? _missedLongRun(_Frame f, ReplanWeek cur) {
  ReplanWorkout? missed;
  var makeUp = false;
  for (var i = 0; i < f.weeks.length; i++) {
    final week = f.weeks[i];
    if (week.weekIndex < cur.weekIndex - 1) continue;
    for (final wo in week.workouts) {
      if (wo.kind != 'long' || !_isMissed(f, wo)) continue;
      if (missed != null && wo.scheduledDate.compareTo(missed.scheduledDate) <= 0) continue;
      missed = wo;
      makeUp = missedWorkoutAdvice(MissedWorkoutInput(
            kind: 'long',
            isTaper: _isTaper(week),
            recoveryWeekImminent: recoveryWeekImminent(f.weeks, i),
          )).recommendation ==
          MakeUpRecommendation.makeUp;
    }
  }
  if (missed == null || !makeUp) return null;

  _Slot? next;
  for (final slot in f.slots) {
    final wo = slot.wo;
    if (wo.kind != 'long' || !_canChange(f, slot.week, wo) || !((wo.targetDistanceM ?? 0) > 0)) continue;
    if (next == null || wo.scheduledDate.compareTo(next.wo.scheduledDate) < 0) next = slot;
  }
  if (next == null) return null;

  final planned = next.wo.targetDistanceM ?? 0;
  final want = math.min<double>(
        missed.targetDistanceM ?? 0,
        (planned * (1 + makeUpMaxIncrease)).roundToDouble(),
      ) -
      planned;
  if (!(want > 0)) return null;

  var left = want;
  final paidBy = <AutoAdjustChange>[];
  for (final wo in next.week.workouts) {
    if (!(left > 0)) break;
    if (!_canChange(f, next.week, wo) || !_easyKinds.contains(wo.kind)) continue;
    final target = wo.targetDistanceM ?? 0;
    if (target <= _floorM) continue;
    final take = math.min(target - _floorM, left);
    left -= take;
    paidBy.add(_keep(wo, AutoAdjustReason.makeUpLong, targetDistanceM: target - take));
  }
  final paid = want - left;
  if (!(paid > 0)) return null;
  return _result(f, AutoAdjustTrigger.missedLongRun, next.week.weekIndex, [
    _keep(next.wo, AutoAdjustReason.makeUpLong, targetDistanceM: planned + paid),
    ...paidBy,
  ]);
}

AutoAdjustResult? _missedSession(_Frame f, ReplanWeek cur) {
  if (_isTaper(cur)) return null;
  ReplanWorkout? missed;
  for (final wo in cur.workouts) {
    if (!_qualityKinds.contains(wo.kind) || !_isMissed(f, wo)) continue;
    if (missed == null || wo.scheduledDate.compareTo(missed.scheduledDate) > 0) missed = wo;
  }
  if (missed == null) return null;
  final day = _earliest(
    cur.workouts,
    (wo) =>
        _canChange(f, cur, wo) &&
        wo.kind == 'easy' &&
        (wo.targetDistanceM ?? 0) > 0 &&
        !_hardNear(f, wo.scheduledDate, const {}),
  );
  if (day == null) return null;
  final room = day.targetDistanceM ?? 0;
  final asked = missed.targetDistanceM ?? 0;
  return _result(f, AutoAdjustTrigger.missedSession, cur.weekIndex, [
    _keep(
      day,
      AutoAdjustReason.moveKeySession,
      kind: missed.kind,
      targetDistanceM: asked > 0 ? math.min(asked, room) : room,
    ),
  ]);
}

/// At most one adjustment, or null when the plan stands as it is. The rules,
/// and what each one rests on, are in `docs/features/plan_auto_adjust.md`.
/// Every result keeps `apply_plan_adjustment`'s rules: nothing past, done,
/// skipped, in a taper or race week, of kind `race` or on the plan's last day
/// changes; the distances after never add up to more than before; and a date
/// only changes as a swap of two workouts of one plan week.
AutoAdjustResult? autoAdjustPlan(AutoAdjustInput input) {
  final weeks = [...input.weeks]..sort((a, b) => a.weekIndex.compareTo(b.weekIndex));
  final slots = <_Slot>[
    for (final week in weeks)
      for (final wo in week.workouts) _Slot(week, wo),
  ];
  if (slots.isEmpty) return null;

  var firstDay = slots.first.wo.scheduledDate;
  var lastDay = firstDay;
  for (final slot in slots) {
    final date = slot.wo.scheduledDate;
    if (date.compareTo(firstDay) < 0) firstDay = date;
    if (date.compareTo(lastDay) > 0) lastDay = date;
  }

  final given = input.pause;
  final pauseDays = given == null ? null : daysBetweenIso(given.fromIso, given.untilIso);
  final f = _Frame(
    planId: input.planId,
    weeks: weeks,
    slots: slots,
    today: input.todayIso,
    lastDay: lastDay,
    pause: given != null && pauseDays != null && pauseDays >= 0
        ? _Pause(given.fromIso, given.untilIso, pauseDays)
        : null,
  );

  final back = _pauseReturn(f);
  if (back != null) return back;

  String? lastDone;
  for (final slot in slots) {
    final wo = slot.wo;
    if (!_isPast(f, wo) || !wo.completed) continue;
    if (lastDone == null || wo.scheduledDate.compareTo(lastDone) > 0) lastDone = wo.scheduledDate;
  }
  var gapFrom = lastDone == null ? firstDay : shiftIsoDate(lastDone, 1);
  final pause = f.pause;
  if (pause != null) {
    final afterPause = shiftIsoDate(pause.untilIso, 1);
    if (afterPause.compareTo(gapFrom) > 0) gapFrom = afterPause;
  }
  final gapDays = daysBetweenIso(gapFrom, f.today) ?? 0;
  var missedInGap = 0;
  for (final slot in slots) {
    if (_isMissed(f, slot.wo) && slot.wo.scheduledDate.compareTo(gapFrom) >= 0) missedInGap++;
  }
  if (gapDays >= kBreakMinDays && missedInGap > 0) return null;

  ReplanWeek? cur;
  for (final w in weeks) {
    if (w.workouts.any((wo) => !_isPast(f, wo))) {
      cur = w;
      break;
    }
  }
  if (cur == null) return null;

  if (gapDays >= kMissedDaysMin && missedInGap >= kMissedDaysMinSessions) {
    final eased = _missedDays(f, cur);
    if (eased != null) return eased;
  }
  return _missedLongRun(f, cur) ?? _missedSession(f, cur);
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
