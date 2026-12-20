/// Every race a plan builds toward, not only the one on its end date
/// (decisions § 2009): a `race` workout carries its own name and A/B/C
/// priority, so a Comrades block can hold Two Oceans as a B race with its own
/// countdown and goal. Dates are ISO `yyyy-mm-dd` strings, which order
/// lexically the same as they do chronologically.
///
/// Dart twin of `apps/web/src/lib/training/plan_races.ts` — keep the
/// priority defaults, goal fallbacks, sort order, and test counts in
/// lockstep.
library;

import 'package:core_models/core_models.dart' show PlanWorkoutRow;

const List<String> racePriorities = ['A', 'B', 'C'];

/// The most hours a race goal time may hold, on every surface that reads or
/// edits one: a 240-mile race runs past 100 hours, so two digits would not do.
const int raceGoalMaxHours = 999;

class PlanRace {
  final String date;
  final String? name;
  final String priority;
  final double? distanceM;
  final int? goalTimeSec;
  final String? workoutId;

  /// The runner skipped it: it stays in the plan's list, but no countdown
  /// leads to it ([nextRace]).
  final bool skipped;

  const PlanRace({
    required this.date,
    required this.name,
    required this.priority,
    required this.distanceM,
    required this.goalTimeSec,
    required this.workoutId,
    this.skipped = false,
  });

  @override
  bool operator ==(Object other) =>
      other is PlanRace &&
      other.date == date &&
      other.name == name &&
      other.priority == priority &&
      other.distanceM == distanceM &&
      other.goalTimeSec == goalTimeSec &&
      other.workoutId == workoutId &&
      other.skipped == skipped;

  @override
  int get hashCode =>
      Object.hash(date, name, priority, distanceM, goalTimeSec, workoutId, skipped);

  @override
  String toString() =>
      'PlanRace($date, $name, $priority, $distanceM, $goalTimeSec, $workoutId, $skipped)';
}

/// The fields of a plan workout [planRaces] reads.
class PlanRaceWorkout {
  final String id;
  final String scheduledDate;
  final String kind;
  final String? raceName;
  final String? racePriority;
  final double? targetDistanceM;
  final int? targetDurationSeconds;
  final bool skipped;

  const PlanRaceWorkout({
    required this.id,
    required this.scheduledDate,
    required this.kind,
    this.raceName,
    this.racePriority,
    this.targetDistanceM,
    this.targetDurationSeconds,
    this.skipped = false,
  });

  factory PlanRaceWorkout.fromRow(PlanWorkoutRow w) {
    final d = w.scheduledDate;
    String two(int v) => v.toString().padLeft(2, '0');
    return PlanRaceWorkout(
      id: w.id,
      scheduledDate: '${d.year.toString().padLeft(4, '0')}-'
          '${two(d.month)}-${two(d.day)}',
      kind: w.kind,
      raceName: w.raceName,
      racePriority: w.racePriority,
      targetDistanceM: w.targetDistanceM,
      targetDurationSeconds: w.targetDurationSeconds,
      skipped: w.skippedAt != null,
    );
  }
}

String? _parseRacePriority(String? value) =>
    racePriorities.contains(value) ? value : null;

/// Plans built before #1294 end on the Saturday after their race week's
/// Sunday race, so the goal race sits up to six days before `endDate`.
const int _raceWeekDays = 7;

String _isoDaysBefore(String iso, int days) {
  final p = iso.split('-').map(int.parse).toList();
  final d = DateTime.utc(p[0], p[1], p[2] - days);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
}

/// The race-week race that stands in for the goal race when nothing is on
/// the end date: the latest race in the final week with no priority or A.
PlanRaceWorkout? _raceWeekGoal(String endDate, DateTime? trimmedAt,
    List<PlanRaceWorkout> races) {
  if (trimmedAt != null || races.any((w) => w.scheduledDate == endDate)) {
    return null;
  }
  final weekStart = _isoDaysBefore(endDate, _raceWeekDays - 1);
  PlanRaceWorkout? goal;
  for (final w in races) {
    if (w.scheduledDate.compareTo(weekStart) < 0 ||
        w.scheduledDate.compareTo(endDate) > 0) {
      continue;
    }
    final priority = _parseRacePriority(w.racePriority);
    if (priority != null && priority != 'A') continue;
    if (goal == null ||
        w.scheduledDate.compareTo(goal.scheduledDate) > 0 ||
        (w.scheduledDate == goal.scheduledDate &&
            w.id.compareTo(goal.id) > 0)) {
      goal = w;
    }
  }
  return goal;
}

/// One entry per `race` workout, sorted by date (ties by workout id). An
/// unset priority is A on the plan's goal race and C anywhere else; the goal
/// race falls back to the plan goal for a missing distance or goal time. The
/// goal race is the race on the end date, or, with none there, the latest
/// race in the final seven days with no priority or A ([_raceWeekGoal]). A
/// plan with neither gets a synthetic A race on its end date from the plan
/// goal, so a plan without race rows still has its race — unless the plan was
/// ended early ([trimmedAt], migration 20270830000003): its end date is then
/// the day it was cut short, not a race day, and the goal race no longer
/// happens inside it.
List<PlanRace> planRaces({
  required String endDate,
  required double goalDistanceM,
  int? goalTimeSec,
  required DateTime? trimmedAt,
  required List<PlanRaceWorkout> workouts,
}) {
  final raceRows = workouts.where((w) => w.kind == 'race').toList();
  final weekGoal = _raceWeekGoal(endDate, trimmedAt, raceRows);
  final races = <PlanRace>[];
  for (final w in raceRows) {
    final isGoal = w.scheduledDate == endDate || identical(w, weekGoal);
    races.add(PlanRace(
      date: w.scheduledDate,
      name: w.raceName,
      priority: _parseRacePriority(w.racePriority) ?? (isGoal ? 'A' : 'C'),
      distanceM: w.targetDistanceM ?? (isGoal ? goalDistanceM : null),
      goalTimeSec: w.targetDurationSeconds ?? (isGoal ? goalTimeSec : null),
      workoutId: w.id,
      skipped: w.skipped,
    ));
  }
  final goalCovered =
      weekGoal != null || raceRows.any((w) => w.scheduledDate == endDate);
  if (!goalCovered && trimmedAt == null) {
    races.add(PlanRace(
      date: endDate,
      name: null,
      priority: 'A',
      distanceM: goalDistanceM,
      goalTimeSec: goalTimeSec,
      workoutId: null,
    ));
  }
  races.sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    return (a.workoutId ?? '').compareTo(b.workoutId ?? '');
  });
  return races;
}

/// The first race on or after [todayIso] (race day itself counts) that the
/// runner has not skipped, or null once none is left. Expects [races] sorted,
/// as [planRaces] returns them.
PlanRace? nextRace(List<PlanRace> races, String todayIso) {
  for (final r in races) {
    if (r.date.compareTo(todayIso) >= 0 && !r.skipped) return r;
  }
  return null;
}

/// The day a plan's race countdown runs to: the next race the runner has not
/// skipped, else [endDate], or null when the race on [endDate] was skipped,
/// so no surface counts down to a race the runner dropped.
String? raceCountdownDate(
    List<PlanRace> races, String endDate, String todayIso) {
  final next = nextRace(races, todayIso);
  if (next != null) return next.date;
  return races.any((r) => r.date == endDate && r.skipped) ? null : endDate;
}
