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
  });

  final String scheduledDate;
  final String kind;
  final num? distanceM;
  final num? durationS;
  final bool skipped;
}

enum PlanAppChangeKind { added, skipped, unskipped, moved, changed }

class PlanAppChangeLine {
  const PlanAppChangeLine(this.kind, this.after, [this.before]);

  final PlanAppChangeKind kind;
  final PlanAppWorkoutState after;

  /// Set for [PlanAppChangeKind.moved] and [PlanAppChangeKind.changed].
  final PlanAppWorkoutState? before;
}

class PlanAppChangeLines {
  const PlanAppChangeLines(this.lines, this.unreadable);

  final List<PlanAppChangeLine> lines;

  /// Entries whose shape could not be read: counted, never guessed at.
  final int unreadable;
}

final RegExp _isoDay = RegExp(r'^\d{4}-\d{2}-\d{2}$');

num? _positive(Object? v) => v is num && v.isFinite && v > 0 ? v : null;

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
  );
}

PlanAppChangeLines planAppChangeLines(Object? changes) {
  final lines = <PlanAppChangeLine>[];
  var unreadable = 0;
  if (changes is! List) return PlanAppChangeLines(lines, unreadable);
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
    } else {
      lines.add(PlanAppChangeLine(PlanAppChangeKind.changed, after, before));
    }
  }
  return PlanAppChangeLines(lines, unreadable);
}

enum UndoRefusalReason {
  done,
  changed,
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
