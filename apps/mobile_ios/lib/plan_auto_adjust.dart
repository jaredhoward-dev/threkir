/// The Pro plan that adjusts itself around missed sessions (issue #1753): the
/// client runs [autoAdjustPlan] when the runner opens their plan, and for a Pro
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
import 'workout_structure.dart' show ShorterSession, shorterSession;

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

  /// The missed key session this day takes over. The server copies that
  /// session's own paces, heart-rate and effort targets and its steps onto
  /// the day, cutting the steps to a shorter day with the rule used here
  /// ([shorterSession]). The client names the session and never sends the
  /// targets, so it cannot ask for a harder one.
  final String? structureFrom;

  /// The distance a key session was eased to, when its kept repeats add up to
  /// less. The server is sent this one and shortens the stored session to it
  /// again; cutting an already cut distance could lose one more repeat.
  final double? easedToM;

  const AutoAdjustChange({
    required this.workoutId,
    required this.reason,
    required this.before,
    required this.after,
    this.structureFrom,
    this.easedToM,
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

  /// False when the week after [pause] must not be eased; its days still do
  /// not count as missed.
  final bool easeReturn;

  /// The occurrence keys that already have a `plan_adjustments` row in this
  /// plan, reverted or not. A rule whose key is here proposes nothing.
  final Set<String> handledKeys;

  /// The missed workouts the runner already answered through the missed
  /// workout prompt ("Let it go" or "Make it up"). They start nothing.
  final Set<String> answeredIds;

  /// The long runs an adjustment of this plan already stretched, reverted or
  /// not (`stretchedLongIds`). None is stretched again.
  final Set<String> stretchedIds;

  /// The workouts already eased for this pause (`plan_return_state`). They
  /// are not eased again: whoever changed one since owns it.
  final Set<String> easedIds;

  /// The stored steps (`plan_workouts.structure`) by workout id. A workout
  /// not in it has none.
  final Map<String, Object?> structures;

  const AutoAdjustInput({
    required this.planId,
    required this.weeks,
    required this.todayIso,
    this.pause,
    this.easeReturn = true,
    this.handledKeys = const {},
    this.answeredIds = const {},
    this.stretchedIds = const {},
    this.easedIds = const {},
    this.structures = const {},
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
  final Set<String> handled;
  final Set<String> answered;
  final Set<String> stretched;
  final Set<String> eased;
  final Map<String, Object?> structures;

  /// The past days a plan workout was done on.
  final List<String> doneDays;
  final String firstDay;

  const _Frame({
    required this.planId,
    required this.weeks,
    required this.slots,
    required this.today,
    required this.lastDay,
    required this.pause,
    required this.handled,
    required this.answered,
    required this.stretched,
    required this.eased,
    required this.structures,
    required this.doneDays,
    required this.firstDay,
  });
}

class _Hole {
  final String fromIso;
  final String toIso;
  final int days;
  final int missed;

  const _Hole(this.fromIso, this.toIso, this.days, this.missed);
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
      !_inPause(f, wo) &&
      !f.answered.contains(wo.id);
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

/// A distance as the `numeric(10,2)` column holds it. Distances are added and
/// subtracted in whole hundredths of a metre, so a result never carries a
/// floating-point tail and its total is exact.
int _toCents(double metres) => (metres * 100).round();

double _fromCents(int cents) => cents / 100;

AutoAdjustChange _keep(
  ReplanWorkout wo,
  AutoAdjustReason reason, {
  String? scheduledDate,
  String? kind,
  double? targetDistanceM,
  String? structureFrom,
  double? easedToM,
}) {
  final before = wo.targetDistanceM;
  return AutoAdjustChange(
    workoutId: wo.id,
    reason: reason,
    before: AutoAdjustWorkoutState(
      scheduledDate: wo.scheduledDate,
      kind: wo.kind,
      targetDistanceM: before,
    ),
    after: AutoAdjustWorkoutState(
      scheduledDate: scheduledDate ?? wo.scheduledDate,
      kind: kind ?? wo.kind,
      targetDistanceM: targetDistanceM == null || targetDistanceM == before
          ? before
          : _fromCents(_toCents(targetDistanceM)),
    ),
    structureFrom: structureFrom,
    easedToM: easedToM,
  );
}

AutoAdjustResult? _result(
  AutoAdjustTrigger trigger,
  int weekIndex,
  String occurrenceKey,
  List<AutoAdjustChange> changes,
) {
  if (changes.isEmpty) return null;
  return AutoAdjustResult(
    trigger: trigger,
    weekIndex: weekIndex,
    occurrenceKey: occurrenceKey,
    changes: changes.take(kAutoAdjustMaxChanges).toList(),
  );
}

/// The stretch of days around [dateIso] with no plan workout done: from the
/// day after the last one done before it (or the plan's first day, or the day
/// after the pause) up to the next one done, or today.
_Hole _hole(_Frame f, String dateIso) {
  String? before;
  var toIso = f.today;
  for (final d in f.doneDays) {
    if (d.compareTo(dateIso) < 0 && (before == null || d.compareTo(before) > 0)) before = d;
    if (d.compareTo(dateIso) > 0 && d.compareTo(toIso) < 0) toIso = d;
  }
  var fromIso = before == null ? f.firstDay : shiftIsoDate(before, 1);
  final pause = f.pause;
  if (pause != null && pause.untilIso.compareTo(dateIso) < 0) {
    final afterPause = shiftIsoDate(pause.untilIso, 1);
    if (afterPause.compareTo(fromIso) > 0) fromIso = afterPause;
  }
  var missed = 0;
  for (final slot in f.slots) {
    final wo = slot.wo;
    if (_isMissed(f, wo) && wo.scheduledDate.compareTo(fromIso) >= 0 && wo.scheduledDate.compareTo(toIso) < 0) {
      missed++;
    }
  }
  return _Hole(fromIso, toIso, daysBetweenIso(fromIso, toIso) ?? 0, missed);
}

/// Whether a missed workout sits in a run of missed days. The missed-days
/// rule answers those; they are never made up one by one afterwards.
bool _inMissedDays(_Frame f, ReplanWorkout wo) {
  final h = _hole(f, wo.scheduledDate);
  return h.days >= kMissedDaysMin && h.missed >= kMissedDaysMinSessions;
}

/// Whether the runner has had missed days, or a pause as long, since a miss.
/// That miss is then let go: nothing is added after a gap.
bool _gapSince(_Frame f, String missedIso) {
  final pause = f.pause;
  if (pause != null && pause.days >= kMissedDaysMin && pause.untilIso.compareTo(missedIso) > 0) return true;
  return f.slots.any((slot) =>
      slot.wo.scheduledDate.compareTo(missedIso) > 0 && _isMissed(f, slot.wo) && _inMissedDays(f, slot.wo));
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
  final key = autoAdjustKey(f.planId, AutoAdjustTrigger.pauseReturn, week.weekIndex);
  if (f.handled.contains(key)) return null;
  final factor = pause.days >= kLayoffMinDays ? kReturnWeekShare : easeOffScale;
  final lastEased = shiftIsoDate(pause.untilIso, 6);
  final changes = <AutoAdjustChange>[];
  for (final slot in f.slots) {
    final wo = slot.wo;
    if (wo.scheduledDate.compareTo(pause.untilIso) < 0 || wo.scheduledDate.compareTo(lastEased) > 0) continue;
    if (!_canChange(f, slot.week, wo) || _fixedKinds.contains(wo.kind) || f.eased.contains(wo.id)) continue;
    final target = wo.targetDistanceM ?? 0;
    if (target <= _floorM) continue;
    final eased = math.max(_floorM, ((target * factor) / 100).floor() * 100.0);
    if (eased >= target) continue;
    if (!_qualityKinds.contains(wo.kind)) {
      changes.add(_keep(wo, AutoAdjustReason.rampAfterPause, targetDistanceM: eased));
      continue;
    }
    final session = shorterSession(f.structures[wo.id], target, eased);
    changes.add(_keep(
      wo,
      AutoAdjustReason.rampAfterPause,
      kind: session == null ? 'easy' : null,
      targetDistanceM: session?.distanceM ?? eased,
      easedToM: session != null && session.distanceM != eased ? eased : null,
    ));
  }
  return _result(AutoAdjustTrigger.pauseReturn, week.weekIndex, key, changes);
}

AutoAdjustResult? _missedDays(_Frame f, ReplanWeek cur) {
  if (_isTaper(cur)) return null;
  final key = autoAdjustKey(f.planId, AutoAdjustTrigger.missedDays, cur.weekIndex);
  if (f.handled.contains(key)) return null;
  final ahead = [
    for (final wo in cur.workouts)
      if (_canChange(f, cur, wo) && wo.kind != 'rest') wo,
  ];
  final changes = <AutoAdjustChange>[];

  final backToday = f.slots.any((slot) => slot.wo.scheduledDate == f.today && slot.wo.completed);
  final firstBack = backToday ? null : _earliest(ahead, (_) => true);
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
    if (wo.kind != 'long' || !wo.completed) continue;
    if (lastDoneLong == null || wo.scheduledDate.compareTo(lastDoneLong.scheduledDate) > 0) {
      lastDoneLong = wo;
    }
  }
  final held = lastDoneLong?.targetDistanceM ?? 0;
  final long = _earliest(ahead, (wo) => wo.kind == 'long');
  if (long != null && held > 0 && (long.targetDistanceM ?? 0) > held) {
    changes.add(_keep(long, AutoAdjustReason.reduceAfterGap, targetDistanceM: held));
  }
  return _result(AutoAdjustTrigger.missedDays, cur.weekIndex, key, changes);
}

AutoAdjustResult? _missedLongRun(_Frame f, ReplanWeek cur) {
  var lastLongDone = '';
  for (final slot in f.slots) {
    final wo = slot.wo;
    if (wo.kind == 'long' && wo.completed && wo.scheduledDate.compareTo(lastLongDone) > 0) {
      lastLongDone = wo.scheduledDate;
    }
  }
  var latest = '';
  var latestMakesUp = false;
  ReplanWorkout? missed;
  var key = '';
  for (var i = 0; i < f.weeks.length; i++) {
    final week = f.weeks[i];
    if (week.weekIndex < cur.weekIndex - 1) continue;
    for (final wo in week.workouts) {
      if (wo.kind != 'long' || !_isMissed(f, wo) || _inMissedDays(f, wo)) continue;
      if (wo.scheduledDate.compareTo(lastLongDone) < 0) continue;
      final makesUp = missedWorkoutAdvice(MissedWorkoutInput(
            kind: 'long',
            isTaper: _isTaper(week),
            recoveryWeekImminent: recoveryWeekImminent(f.weeks, i),
          )).recommendation ==
          MakeUpRecommendation.makeUp;
      if (wo.scheduledDate.compareTo(latest) > 0) {
        latest = wo.scheduledDate;
        latestMakesUp = makesUp;
      }
      final weekKey = autoAdjustKey(f.planId, AutoAdjustTrigger.missedLongRun, week.weekIndex);
      if (!makesUp || f.handled.contains(weekKey) || _gapSince(f, wo.scheduledDate)) continue;
      if (missed != null && (wo.targetDistanceM ?? 0) <= (missed.targetDistanceM ?? 0)) continue;
      missed = wo;
      key = weekKey;
    }
  }
  if (missed == null || !latestMakesUp) return null;

  _Slot? next;
  for (final slot in f.slots) {
    final wo = slot.wo;
    if (wo.kind != 'long' || !_canChange(f, slot.week, wo) || !((wo.targetDistanceM ?? 0) > 0)) continue;
    if (next == null || wo.scheduledDate.compareTo(next.wo.scheduledDate) < 0) next = slot;
  }
  if (next == null || f.stretched.contains(next.wo.id)) return null;

  final planned = next.wo.targetDistanceM ?? 0;
  final plannedCents = _toCents(planned);
  final capCents = (planned * (1 + makeUpMaxIncrease)).round() * 100;
  final want = math.min(_toCents(missed.targetDistanceM ?? 0), capCents) - plannedCents;
  if (!(want > 0)) return null;

  final floorCents = _toCents(_floorM);
  var left = want;
  final paidBy = <AutoAdjustChange>[];
  for (final wo in next.week.workouts) {
    if (!(left > 0)) break;
    if (!_canChange(f, next.week, wo) || !_easyKinds.contains(wo.kind)) continue;
    final target = _toCents(wo.targetDistanceM ?? 0);
    if (target <= floorCents) continue;
    final take = math.min(target - floorCents, left);
    left -= take;
    paidBy.add(_keep(wo, AutoAdjustReason.makeUpLong, targetDistanceM: _fromCents(target - take)));
  }
  final paid = want - left;
  if (!(paid > 0)) return null;
  return _result(AutoAdjustTrigger.missedLongRun, next.week.weekIndex, key, [
    _keep(next.wo, AutoAdjustReason.makeUpLong, targetDistanceM: _fromCents(plannedCents + paid)),
    ...paidBy,
  ]);
}

AutoAdjustResult? _missedSession(_Frame f, ReplanWeek cur) {
  if (_isTaper(cur)) return null;
  final key = autoAdjustKey(f.planId, AutoAdjustTrigger.missedSession, cur.weekIndex);
  if (f.handled.contains(key)) return null;
  ReplanWorkout? missed;
  for (final wo in cur.workouts) {
    if (!_qualityKinds.contains(wo.kind) || !_isMissed(f, wo) || _inMissedDays(f, wo)) continue;
    if (missed == null || wo.scheduledDate.compareTo(missed.scheduledDate) > 0) missed = wo;
  }
  if (missed == null || _gapSince(f, missed.scheduledDate)) return null;
  final session = missed;
  ShorterSession? fit(ReplanWorkout wo) =>
      shorterSession(f.structures[session.id], session.targetDistanceM, wo.targetDistanceM ?? 0);
  final day = _earliest(
    cur.workouts,
    (wo) =>
        _canChange(f, cur, wo) &&
        wo.kind == 'easy' &&
        !_hardNear(f, wo.scheduledDate, const {}) &&
        fit(wo) != null,
  );
  final run = day == null ? null : fit(day);
  if (day == null || run == null) return null;
  return _result(AutoAdjustTrigger.missedSession, cur.weekIndex, key, [
    _keep(
      day,
      AutoAdjustReason.moveKeySession,
      kind: session.kind,
      targetDistanceM: run.distanceM,
      structureFrom: session.id,
    ),
  ]);
}

/// At most one adjustment, or null when the plan stands as it is. The rules,
/// and what each one rests on, are in `docs/features/plan_auto_adjust.md`.
/// Every result keeps these: nothing past, done, skipped, in a taper or race
/// week, of kind `race` or on the plan's last day changes; the distances
/// after, at two decimal places, never add up to more than before; a date
/// only changes as a swap of two workouts of one plan week; and a rest day
/// never becomes a session.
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
    handled: input.handledKeys,
    answered: input.answeredIds,
    stretched: input.stretchedIds,
    eased: input.easedIds,
    structures: input.structures,
    doneDays: [],
    firstDay: firstDay,
  );
  for (final slot in slots) {
    if (_isPast(f, slot.wo) && slot.wo.completed) f.doneDays.add(slot.wo.scheduledDate);
  }

  final back = input.easeReturn ? _pauseReturn(f) : null;
  if (back != null) return back;

  final gap = _hole(f, f.today);
  if (gap.days >= kBreakMinDays && gap.missed > 0) return null;

  ReplanWeek? cur;
  for (final w in weeks) {
    if (w.workouts.any((wo) => !_isPast(f, wo))) {
      cur = w;
      break;
    }
  }
  if (cur == null) return null;

  if (gap.days >= kMissedDaysMin && gap.missed >= kMissedDaysMinSessions) return _missedDays(f, cur);
  return _missedLongRun(f, cur) ?? _missedSession(f, cur);
}

Map<String, Object?> _stateJson(AutoAdjustWorkoutState state, {double? distanceM}) {
  return {
    'scheduled_date': state.scheduledDate,
    'kind': state.kind,
    'target_distance_m': distanceM ?? state.targetDistanceM,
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
        'after': _stateJson(c.after, distanceM: c.easedToM),
        if (c.structureFrom != null) 'structure_from': c.structureFrom,
      },
  ];
}
