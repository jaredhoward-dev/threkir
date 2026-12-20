import 'goals.dart';
import 'weekly_goal.dart' show kWeeklyGoalKey;

/// The runner's goals as the server stores them (decisions § 3112). Shared
/// with the web twin (apps/web/src/lib/training/run_goals.ts); keep the two in
/// lockstep: algorithm, edge cases, outputs, and test counts must match.
///
/// Two universal settings hold them, so web, the phone and the Claude
/// connector read and write the same values:
///
/// - `weekly_mileage_goal_m`: the weekly distance goal, in metres. The one
///   home for that number.
/// - `run_goals`: every other goal, an object keyed by goal id. Its reserved
///   `weekly` entry holds what else the weekly distance goal carries (a title,
///   a time, pace or run-count target) and never a distance.
///
/// Writes are deltas naming only the goals they touch: `merge_my_settings` and
/// both clients' `applyPrefsChanges` merge `run_goals` goal by goal, so a
/// device holding yesterday's goals cannot drop one added today.

const String kRunGoalsKey = 'run_goals';
const String kWeeklyGoalId = 'weekly';

double? _positive(Object? v) =>
    v is num && v.isFinite && v > 0 ? v.toDouble() : null;

Map<String, dynamic>? _asObject(Object? v) =>
    v is Map ? v.map((k, e) => MapEntry(k.toString(), e)) : null;

bool _isMeasurable(RunGoal g) => [
      g.distanceMetres,
      g.timeSeconds,
      g.avgPaceSecPerKm,
      g.runCount,
    ].any((v) => _positive(v) != null);

/// A whole number is written as one, as web writes it.
num _wire(double v) => v == v.roundToDouble() ? v.toInt() : v;

/// A goal as `run_goals` stores it, without its id (the map's key).
Map<String, dynamic> goalToEntry(RunGoal g) {
  final title = g.title;
  final distance = _positive(g.distanceMetres);
  final time = _positive(g.timeSeconds);
  final pace = _positive(g.avgPaceSecPerKm);
  final count = _positive(g.runCount);
  return <String, dynamic>{
    'period': g.period.name,
    if (title != null && title.isNotEmpty) 'title': title,
    if (distance != null) 'distance_m': _wire(distance),
    if (time != null) 'time_s': _wire(time),
    if (pace != null) 'pace_s_per_km': _wire(pace),
    if (count != null) 'run_count': _wire(count),
  };
}

/// One stored entry as a goal, or null when it is not one: not an object, an
/// unknown period, or no target.
RunGoal? goalFromEntry(String id, Object? value) {
  final e = _asObject(value);
  if (e == null || (e['period'] != 'week' && e['period'] != 'month')) {
    return null;
  }
  final title = e['title'];
  final g = RunGoal(
    id: id,
    period: e['period'] == 'week' ? GoalPeriod.week : GoalPeriod.month,
    title: title is String && title.isNotEmpty ? title : null,
    distanceMetres: _positive(e['distance_m']),
    timeSeconds: _positive(e['time_s']),
    avgPaceSecPerKm: _positive(e['pace_s_per_km']),
    runCount: _positive(e['run_count']),
  );
  return _isMeasurable(g) ? g : null;
}

/// Every goal in a universal settings bag: the weekly distance goal first,
/// then weekly goals, then monthly ones, each by id, so every device lists
/// them in the same order.
List<RunGoal> goalsFromBag(Map<String, dynamic> bag) {
  final stored = _asObject(bag[kRunGoalsKey]) ?? const <String, dynamic>{};
  final out = <RunGoal>[
    for (final e in stored.entries)
      if (e.key != kWeeklyGoalId) ?goalFromEntry(e.key, e.value),
  ]..sort((a, b) => a.period != b.period
      ? (a.period == GoalPeriod.week ? -1 : 1)
      : a.id.compareTo(b.id));
  final weekly = goalFromEntry(kWeeklyGoalId, {
    ...?_asObject(stored[kWeeklyGoalId]),
    'period': 'week',
    'distance_m': bag[kWeeklyGoalKey],
  });
  return weekly == null ? out : [weekly, ...out];
}

/// What the weekly distance goal carries besides its distance, or null.
Map<String, dynamic>? _weeklyExtras(RunGoal g) {
  final e = goalToEntry(RunGoal(
    id: g.id,
    period: GoalPeriod.week,
    title: g.title,
    timeSeconds: g.timeSeconds,
    avgPaceSecPerKm: g.avgPaceSecPerKm,
    runCount: g.runCount,
  ));
  return e.length > 1 ? e : null;
}

/// The settings change that saves [goal] over [bag]. A goal with no target is
/// removed. The first weekly goal with a distance becomes the weekly distance
/// goal; the weekly distance goal edited into anything else moves to [newId].
Map<String, dynamic> goalSaveChanges(
  RunGoal goal,
  Map<String, dynamic> bag,
  String newId,
) {
  if (!_isMeasurable(goal)) return goalRemoveChanges(goal.id);
  final distance = _positive(goal.distanceMetres);
  final weeklyDistance = goal.period == GoalPeriod.week ? distance : null;
  final held =
      goalsFromBag(bag).where((g) => g.id == kWeeklyGoalId).firstOrNull;

  if (goal.id == kWeeklyGoalId) {
    if (weeklyDistance != null) {
      return {
        kWeeklyGoalKey: weeklyDistance.round(),
        kRunGoalsKey: {kWeeklyGoalId: _weeklyExtras(goal)},
      };
    }
    return {
      kWeeklyGoalKey: null,
      kRunGoalsKey: {kWeeklyGoalId: null, newId: goalToEntry(goal)},
    };
  }
  if (weeklyDistance != null && held?.distanceMetres == null) {
    return {
      kWeeklyGoalKey: weeklyDistance.round(),
      kRunGoalsKey: {
        goal.id: null,
        kWeeklyGoalId: _weeklyExtras(goal),
        if (held != null) newId: goalToEntry(held),
      },
    };
  }
  return {
    kRunGoalsKey: {goal.id: goalToEntry(goal)},
  };
}

Map<String, dynamic> goalRemoveChanges(String id) => {
      if (id == kWeeklyGoalId) kWeeklyGoalKey: null,
      kRunGoalsKey: {id: null},
    };

bool _sameTargets(RunGoal a, RunGoal b) =>
    a.period == b.period &&
    _positive(a.distanceMetres) == _positive(b.distanceMetres) &&
    _positive(a.timeSeconds) == _positive(b.timeSeconds) &&
    _positive(a.avgPaceSecPerKm) == _positive(b.avgPaceSecPerKm) &&
    _positive(a.runCount) == _positive(b.runCount);

/// The one-time change that moves goals kept only on this device into [bag],
/// which must be the server's copy; null when the server lacks none of them.
/// The server's value always wins over this device's, and nothing is dropped:
///
/// - a weekly distance goal fills an unset `weekly_mileage_goal_m`. When the
///   server has another figure, [weeklyIsCopy] says whether this device's was
///   only ever a copy of that setting (the phone), so the old figure goes, or
///   a goal of its own (web), so it is kept as a second one;
/// - a goal the server already holds, by id or by the same targets, is left.
Map<String, dynamic>? goalMigrationChanges(
  List<RunGoal> local,
  Map<String, dynamic> bag, {
  required bool weeklyIsCopy,
}) {
  final held = goalsFromBag(bag);
  final goals = <String, dynamic>{};
  int? weekly;
  var weeklySeen = false;
  for (final g in local) {
    final distance = _positive(g.distanceMetres);
    final isFirstWeekly =
        g.period == GoalPeriod.week && distance != null && !weeklySeen;
    if (isFirstWeekly) weeklySeen = true;
    if (!_isMeasurable(g) ||
        held.any((h) => h.id == g.id || _sameTargets(h, g))) {
      continue;
    }
    if (isFirstWeekly) {
      final current = _positive(bag[kWeeklyGoalKey]);
      if (current == null) weekly = distance.round();
      if (current == null || weeklyIsCopy || current == distance.round()) {
        final extras = _weeklyExtras(g);
        final taken = _asObject(bag[kRunGoalsKey])?[kWeeklyGoalId];
        if (extras != null && taken == null) goals[kWeeklyGoalId] = extras;
        continue;
      }
    }
    goals[g.id] = goalToEntry(g);
    held.add(g);
  }
  final changes = <String, dynamic>{
    if (weekly != null) kWeeklyGoalKey: weekly,
    if (goals.isNotEmpty) kRunGoalsKey: goals,
  };
  return changes.isEmpty ? null : changes;
}
