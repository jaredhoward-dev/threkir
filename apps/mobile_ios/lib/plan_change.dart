/// A suggested change to a coach-assigned plan, read for display (issue #1215
/// Phase 2, decisions § 2382).
///
/// A `plan_change_requests` row stores the apply_ai_plan_edits payload: a list
/// of workout changes (`id` plus the fields it changes) and a list of week
/// target changes. Both clients show it as before → after lines, with "before"
/// read from the plan rows as they are now, so the card describes what an
/// approval would write rather than what the athlete's screen showed.
///
/// A request that changes a race or the plan's goal time carries `race` instead
/// (decisions § 3543), with its own before and after.
///
/// Web twin: `apps/web/src/lib/training/plan_change.ts`.
library;

import 'plan_app_change.dart';

const List<String> planChangeStatuses = [
  'pending',
  'approved',
  'declined',
  'withdrawn',
  'overridden',
];

String? parsePlanChangeStatus(Object? raw) =>
    raw is String && planChangeStatuses.contains(raw) ? raw : null;

class PlanChangeWorkoutRow {
  const PlanChangeWorkoutRow({
    required this.id,
    required this.scheduledDate,
    required this.kind,
    required this.targetDistanceM,
    required this.targetDurationSeconds,
    required this.skipped,
  });

  final String id;
  final String scheduledDate;
  final String kind;
  final num? targetDistanceM;
  final num? targetDurationSeconds;
  final bool skipped;
}

class PlanChangeWeekRow {
  const PlanChangeWeekRow({
    required this.id,
    required this.weekIndex,
    required this.targetVolumeM,
  });

  final String id;
  final int weekIndex;
  final num? targetVolumeM;
}

class PlanChangeWorkoutState {
  const PlanChangeWorkoutState({
    required this.scheduledDate,
    required this.kind,
    required this.distanceM,
    required this.durationS,
    required this.skipped,
  });

  final String scheduledDate;
  final String kind;
  final num? distanceM;
  final num? durationS;
  final bool skipped;

  @override
  bool operator ==(Object other) =>
      other is PlanChangeWorkoutState &&
      other.scheduledDate == scheduledDate &&
      other.kind == kind &&
      other.distanceM == distanceM &&
      other.durationS == durationS &&
      other.skipped == skipped;

  @override
  int get hashCode =>
      Object.hash(scheduledDate, kind, distanceM, durationS, skipped);
}

class PlanChangeWorkoutLine {
  const PlanChangeWorkoutLine({
    required this.workoutId,
    required this.before,
    required this.after,
  });

  final String workoutId;
  final PlanChangeWorkoutState before;
  final PlanChangeWorkoutState after;
}

class PlanChangeWeekLine {
  const PlanChangeWeekLine({
    required this.weekId,
    required this.weekIndex,
    required this.beforeM,
    required this.afterM,
  });

  final String weekId;
  final int weekIndex;
  final num? beforeM;
  final num? afterM;
}

class PlanChangeLines {
  const PlanChangeLines({
    required this.workouts,
    required this.weeks,
    required this.unreadable,
  });

  final List<PlanChangeWorkoutLine> workouts;
  final List<PlanChangeWeekLine> weeks;

  /// Changes whose row the viewer can no longer read (deleted, or the link
  /// ended): counted, never guessed at.
  final int unreadable;
}

/// The well-formed changes of a stored list: objects with a string id.
List<Map<String, dynamic>> parseChangeList(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final c in raw)
      if (c is Map && c['id'] is String) Map<String, dynamic>.from(c),
  ];
}

({List<String> workoutIds, List<String> weekIds}) planChangeIds(
  Object? workouts,
  Object? weeks,
) =>
    (
      workoutIds: [for (final c in parseChangeList(workouts)) c['id'] as String],
      weekIds: [for (final c in parseChangeList(weeks)) c['id'] as String],
    );

num? _numberOrNull(Object? v, num? fallback) {
  if (v == null) return null;
  return v is num && v.isFinite ? v : fallback;
}

PlanChangeLines planChangeLines(
  Object? workouts,
  Object? weeks,
  List<PlanChangeWorkoutRow> workoutRows,
  List<PlanChangeWeekRow> weekRows,
) {
  final byWorkout = {for (final r in workoutRows) r.id: r};
  final byWeek = {for (final r in weekRows) r.id: r};
  var unreadable = 0;

  final workoutLines = <PlanChangeWorkoutLine>[];
  for (final c in parseChangeList(workouts)) {
    final id = c['id'] as String;
    final row = byWorkout[id];
    if (row == null) {
      unreadable++;
      continue;
    }
    final before = PlanChangeWorkoutState(
      scheduledDate: row.scheduledDate,
      kind: row.kind,
      distanceM: row.targetDistanceM,
      durationS: row.targetDurationSeconds,
      skipped: row.skipped,
    );
    final date = c['scheduled_date'];
    final kind = c['kind'];
    final after = PlanChangeWorkoutState(
      scheduledDate: date is String ? date : before.scheduledDate,
      kind: kind is String ? kind : before.kind,
      distanceM: c.containsKey('target_distance_m')
          ? _numberOrNull(c['target_distance_m'], before.distanceM)
          : before.distanceM,
      durationS: c.containsKey('target_duration_seconds')
          ? _numberOrNull(c['target_duration_seconds'], before.durationS)
          : before.durationS,
      skipped: c['skip'] == true || before.skipped,
    );
    workoutLines.add(
      PlanChangeWorkoutLine(workoutId: id, before: before, after: after),
    );
  }
  workoutLines.sort((a, b) {
    final byDay = a.before.scheduledDate.compareTo(b.before.scheduledDate);
    return byDay != 0 ? byDay : a.workoutId.compareTo(b.workoutId);
  });

  final weekLines = <PlanChangeWeekLine>[];
  for (final c in parseChangeList(weeks)) {
    final id = c['id'] as String;
    final row = byWeek[id];
    if (row == null) {
      unreadable++;
      continue;
    }
    weekLines.add(
      PlanChangeWeekLine(
        weekId: id,
        weekIndex: row.weekIndex,
        beforeM: row.targetVolumeM,
        afterM: _numberOrNull(c['target_volume_m'], row.targetVolumeM),
      ),
    );
  }
  weekLines.sort((a, b) => a.weekIndex.compareTo(b.weekIndex));

  return PlanChangeLines(
    workouts: workoutLines,
    weeks: weekLines,
    unreadable: unreadable,
  );
}

/// What a request's `race` column changes, or null when it holds none. One this
/// version cannot read counts as unreadable, and is then not to be approved.
PlanAppChangeLines? planChangeRaceLines(Object? race) {
  if (race == null) return null;
  final r = race is Map ? race : const <String, dynamic>{};
  final read = planAppChangeLines(r['changes'], r['goal']);
  final goalUnread = r['goal'] != null && read.goal == null;
  final nothing = read.goal == null && read.lines.isEmpty;
  return read.unreadable == 0 && (goalUnread || nothing)
      ? PlanAppChangeLines(read.lines, 1, read.goal)
      : read;
}

/// One warning the coach is shown before approving (decisions § 3662). [kind]
/// is `week_high`, `week_elevated`, `race_week`, `near_race` (each with [date]),
/// `hard_days` ([date] and [second]), `history_short` or `other`. Dates are plan
/// days, `YYYY-MM-DD`.
class PlanChangeWarning {
  const PlanChangeWarning(this.kind, {this.date, this.second});

  final String kind;
  final String? date;
  final String? second;

  @override
  bool operator ==(Object other) =>
      other is PlanChangeWarning &&
      other.kind == kind &&
      other.date == date &&
      other.second == second;

  @override
  int get hashCode => Object.hash(kind, date, second);
}

class PlanChangeWarnings {
  const PlanChangeWarnings(
      {required this.checked, this.leftOut = false, required this.warnings});

  static const unchecked = PlanChangeWarnings(checked: false, warnings: []);

  /// False when there was no check, which is not the same as no warning.
  final bool checked;

  /// Some days are done or past, so an approval cannot include them and the
  /// check covers the rest.
  final bool leftOut;
  final List<PlanChangeWarning> warnings;
}

final RegExp _planDayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

String? _planDay(Object? v) =>
    v is String && _planDayPattern.hasMatch(v) ? v : null;

const PlanChangeWarning _otherWarning = PlanChangeWarning('other');

PlanChangeWarning _readWarning(Object? raw) {
  final r = raw is Map ? raw : const <String, dynamic>{};
  final week = _planDay(r['week_start']);
  final date = _planDay(r['date']);
  final rawDates = r['dates'];
  final dates = [
    if (rawDates is List)
      for (final d in rawDates) _planDay(d),
  ];
  switch (r['code']) {
    case 'week_load_high':
      return week == null ? _otherWarning : PlanChangeWarning('week_high', date: week);
    case 'week_load_elevated':
      return week == null ? _otherWarning : PlanChangeWarning('week_elevated', date: week);
    case 'race_week_load':
      return week == null ? _otherWarning : PlanChangeWarning('race_week', date: week);
    case 'more_near_race':
      return date == null ? _otherWarning : PlanChangeWarning('near_race', date: date);
    case 'hard_days_adjacent':
      return dates.length < 2 || dates[0] == null || dates[1] == null
          ? _otherWarning
          : PlanChangeWarning('hard_days', date: dates[0], second: dates[1]);
    case 'history_too_short':
      return const PlanChangeWarning('history_short');
    default:
      return _otherWarning;
  }
}

/// `plan_change_request_warnings`' answer. One this version cannot read is no
/// check, and a warning it has no words for is still counted, once.
PlanChangeWarnings planChangeWarnings(Object? raw) {
  if (raw is! Map) return PlanChangeWarnings.unchecked;
  final reasons = raw['reasons'];
  if (raw['checked'] != true || reasons is! List) {
    return PlanChangeWarnings.unchecked;
  }
  final all = reasons.map(_readWarning).toList();
  final known = [
    for (final w in all)
      if (w != _otherWarning) w,
  ];
  return PlanChangeWarnings(
    checked: true,
    leftOut: raw['left_out'] == true,
    warnings: known.length < all.length ? [...known, _otherWarning] : known,
  );
}
