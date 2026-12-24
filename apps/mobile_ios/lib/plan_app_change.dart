/// A plan change a connected app made or drafted, read for display (issue
/// #1672 J4, decisions § 3113, § 3117).
///
/// `plan_changes.changes` and `plan_change_drafts.changes` are lists of
/// `{id, before, after}` workout images (private.plan_workout_image); `before`
/// is null for an added workout. Undo is refused with an English database
/// message, mapped here to a reason the app can say in the runner's language.
///
/// Web twin: `apps/web/src/lib/training/plan_app_change.ts`.
library;

import 'client_name.dart';

class PlanAppWorkoutState {
  const PlanAppWorkoutState({
    required this.scheduledDate,
    required this.kind,
    required this.distanceM,
    required this.durationS,
    required this.skipped,
    this.raceName,
    this.racePriority,
  });

  final String scheduledDate;
  final String kind;
  final num? distanceM;
  final num? durationS;
  final bool skipped;
  final String? raceName;
  final String? racePriority;
}

enum PlanAppChangeKind { added, skipped, unskipped, moved, changed }

class PlanAppChangeLine {
  const PlanAppChangeLine(this.kind, this.after, [this.before]);

  final PlanAppChangeKind kind;
  final PlanAppWorkoutState after;

  /// Set for [PlanAppChangeKind.moved] and [PlanAppChangeKind.changed].
  final PlanAppWorkoutState? before;
}

/// The plan's goal time before and after, when the change moved it.
class PlanAppGoalChange {
  const PlanAppGoalChange(this.beforeS, this.afterS, {required this.pacesFollow});

  final int? beforeS;
  final int? afterS;

  /// Coming workouts took new paces from it (a plan built from a recent 5K
  /// keeps its own).
  final bool pacesFollow;
}

class PlanAppChangeLines {
  const PlanAppChangeLines(this.lines, this.unreadable, [this.goal]);

  final PlanAppGoalChange? goal;

  final List<PlanAppChangeLine> lines;

  /// Entries whose shape could not be read: counted, never guessed at.
  final int unreadable;
}

final RegExp _isoDay = RegExp(r'^\d{4}-\d{2}-\d{2}$');

num? _positive(Object? v) => v is num && v.isFinite && v > 0 ? v : null;

String? _text(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;

PlanAppWorkoutState? _workoutState(Object? raw) {
  if (raw is! Map) return null;
  final date = raw['scheduled_date'];
  final kind = raw['kind'];
  if (date is! String || !_isoDay.hasMatch(date) || kind is! String) {
    return null;
  }
  return PlanAppWorkoutState(
    scheduledDate: date,
    kind: kind,
    distanceM: _positive(raw['target_distance_m']),
    durationS: _positive(raw['target_duration_seconds']),
    skipped: raw['skipped_at'] != null,
    raceName: _text(raw['race_name']),
    racePriority: _text(raw['race_priority']),
  );
}

PlanAppGoalChange? _goalChange(Object? raw, {required bool repaced}) {
  if (raw is! Map) return null;
  final before = raw['before'];
  final after = raw['after'];
  if (before is! Map || after is! Map) return null;
  return PlanAppGoalChange(
    _positive(before['goal_time_seconds'])?.toInt(),
    _positive(after['goal_time_seconds'])?.toInt(),
    pacesFollow: repaced && raw['recent_5k'] == false,
  );
}

/// [goal] is the row's goal column. A goal time change only re-paces workouts,
/// which a line cannot show, so those are one `pacesFollow` and not a line each.
PlanAppChangeLines planAppChangeLines(Object? changes, [Object? goal]) {
  final movesGoal = _goalChange(goal, repaced: false) != null;
  var repaced = false;
  final lines = <PlanAppChangeLine>[];
  var unreadable = 0;
  if (changes is! List) {
    return PlanAppChangeLines(
        lines, unreadable, _goalChange(goal, repaced: false));
  }
  for (final entry in changes) {
    if (entry is! Map) {
      unreadable++;
      continue;
    }
    final after = _workoutState(entry['after']);
    if (after == null) {
      unreadable++;
      continue;
    }
    if (entry['before'] == null) {
      lines.add(PlanAppChangeLine(PlanAppChangeKind.added, after));
      continue;
    }
    final before = _workoutState(entry['before']);
    if (before == null) {
      unreadable++;
      continue;
    }
    if (after.skipped && !before.skipped) {
      lines.add(PlanAppChangeLine(PlanAppChangeKind.skipped, after));
    } else if (!after.skipped && before.skipped) {
      lines.add(PlanAppChangeLine(PlanAppChangeKind.unskipped, after));
    } else if (after.scheduledDate != before.scheduledDate) {
      lines.add(PlanAppChangeLine(PlanAppChangeKind.moved, after, before));
    } else if (movesGoal) {
      repaced = true;
    } else {
      lines.add(PlanAppChangeLine(PlanAppChangeKind.changed, after, before));
    }
  }
  return PlanAppChangeLines(
      lines, unreadable, _goalChange(goal, repaced: repaced));
}

enum UndoRefusalReason {
  done,
  changed,
  goalChanged,
  removed,
  dayTaken,
  steps,
  alreadyUndone,
  notFound,
}

class UndoRefusal {
  const UndoRefusal(this.reason, [this.date]);

  final UndoRefusalReason reason;

  /// The workout's day, for [UndoRefusalReason.done] and
  /// [UndoRefusalReason.changed], when the message named one.
  final String? date;
}

/// The reason undo_plan_change refused, from its message, or null when the
/// failure is not one of its refusals (a network error, say).
UndoRefusal? undoRefusal(String message) {
  final date = RegExp(r'(\d{4}-\d{2}-\d{2})').firstMatch(message)?.group(1);
  if (message.contains('was done since')) {
    return UndoRefusal(UndoRefusalReason.done, date);
  }
  if (message.contains('goal time was changed again since')) {
    return const UndoRefusal(UndoRefusalReason.goalChanged);
  }
  if (message.contains('was changed again since')) {
    return UndoRefusal(UndoRefusalReason.changed, date);
  }
  if (message.contains('was removed since')) {
    return const UndoRefusal(UndoRefusalReason.removed);
  }
  if (message.contains('taken by another workout')) {
    return const UndoRefusal(UndoRefusalReason.dayTaken);
  }
  if (message.contains('no longer accepts')) {
    return const UndoRefusal(UndoRefusalReason.steps);
  }
  if (message.contains('already undone')) {
    return const UndoRefusal(UndoRefusalReason.alreadyUndone);
  }
  if (message.contains('No saved plan change of yours')) {
    return const UndoRefusal(UndoRefusalReason.notFound);
  }
  return null;
}

/// The name the runner gave a connected app's change: the stored client name,
/// else the name another change from the same client recorded, else null.
String? appNameFor(
  String? clientId,
  String? clientName,
  Map<String, String> knownNames,
) {
  final own = clientDisplayName(clientName);
  if (own != null) return own;
  if (clientId != null) return knownNames[clientId];
  return null;
}
