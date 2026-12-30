/// What the plan screen says about an adjustment the plan made to itself
/// (issue #1753): the stored `plan_adjustments` row, or the engine's result
/// for a free runner, turned into "what changed" lines. Pure: the card
/// formats dates, kinds and distances in the runner's locale and unit.
library;

import 'package:core_models/core_models.dart';

import 'plan_auto_adjust.dart';

/// How long an applied adjustment stays on the plan screen.
const int kPlanAdjustmentShownDays = 14;

/// What one changed workout did, which picks the line's wording.
enum PlanAdjustmentLineKind {
  /// Another day, the same session.
  moved,

  /// The same day, another kind or distance.
  changed,

  /// Another day and another kind or distance.
  movedAndChanged,
}

class PlanAdjustmentLine {
  final String workoutId;

  /// `plan_adjustments` reason, as stored (`AutoAdjustReason.wire`).
  final String reason;
  final PlanAdjustmentLineKind kind;
  final AutoAdjustWorkoutState before;
  final AutoAdjustWorkoutState after;

  const PlanAdjustmentLine({
    required this.workoutId,
    required this.reason,
    required this.kind,
    required this.before,
    required this.after,
  });
}

class PlanAdjustmentRecord {
  final String id;

  /// `plan_adjustments.trigger`, as stored (`AutoAdjustTrigger.wire`).
  final String trigger;
  final int weekIndex;
  final String occurrenceKey;
  final DateTime createdAt;
  final DateTime? revertedAt;
  final List<PlanAdjustmentLine> lines;

  const PlanAdjustmentRecord({
    required this.id,
    required this.trigger,
    required this.weekIndex,
    required this.occurrenceKey,
    required this.createdAt,
    required this.revertedAt,
    required this.lines,
  });

  factory PlanAdjustmentRecord.fromRow(PlanAdjustmentRow row) =>
      PlanAdjustmentRecord(
        id: row.id,
        trigger: row.trigger,
        weekIndex: row.weekIndex,
        occurrenceKey: row.occurrenceKey,
        createdAt: row.createdAt,
        revertedAt: row.revertedAt,
        lines: planAdjustmentLinesFromJson(row.changes),
      );
}

AutoAdjustWorkoutState? _stateFromJson(Object? json) {
  if (json is! Map) return null;
  final date = json['scheduled_date'];
  final kind = json['kind'];
  final metres = json['target_distance_m'];
  if (date is! String || kind is! String) return null;
  if (metres != null && metres is! num) return null;
  return AutoAdjustWorkoutState(
    scheduledDate: date.length >= 10 ? date.substring(0, 10) : date,
    kind: kind,
    targetDistanceM: (metres as num?)?.toDouble(),
  );
}

PlanAdjustmentLine? _line(String workoutId, String reason,
    AutoAdjustWorkoutState before, AutoAdjustWorkoutState after) {
  final moved = before.scheduledDate != after.scheduledDate;
  final changed = before.kind != after.kind ||
      before.targetDistanceM != after.targetDistanceM;
  if (!moved && !changed) return null;
  return PlanAdjustmentLine(
    workoutId: workoutId,
    reason: reason,
    kind: moved
        ? (changed
            ? PlanAdjustmentLineKind.movedAndChanged
            : PlanAdjustmentLineKind.moved)
        : PlanAdjustmentLineKind.changed,
    before: before,
    after: after,
  );
}

int _byBeforeDate(PlanAdjustmentLine a, PlanAdjustmentLine b) {
  final byDate = a.before.scheduledDate.compareTo(b.before.scheduledDate);
  return byDate != 0 ? byDate : a.workoutId.compareTo(b.workoutId);
}

/// The lines of a stored `changes` value, in the order the week ran before
/// the adjustment. An entry this build cannot read, or one that changed
/// nothing a runner sees, is left out rather than failing the card.
List<PlanAdjustmentLine> planAdjustmentLinesFromJson(Object? changes) {
  if (changes is! List) return const [];
  final lines = <PlanAdjustmentLine>[];
  for (final c in changes) {
    if (c is! Map) continue;
    final id = c['workout_id'];
    final reason = c['reason'];
    final before = _stateFromJson(c['before']);
    final after = _stateFromJson(c['after']);
    if (id is! String || before == null || after == null) continue;
    final line = _line(id, reason is String ? reason : '', before, after);
    if (line != null) lines.add(line);
  }
  return lines..sort(_byBeforeDate);
}

/// The same lines for an engine result that was not applied.
List<PlanAdjustmentLine> planAdjustmentLinesFromResult(AutoAdjustResult r) {
  final lines = <PlanAdjustmentLine>[];
  for (final c in r.changes) {
    final line = _line(c.workoutId, c.reason.wire, c.before, c.after);
    if (line != null) lines.add(line);
  }
  return lines..sort(_byBeforeDate);
}

/// The start of the day [kPlanAdjustmentShownDays] days before [now]: the
/// oldest adjustment the screen reads and shows.
DateTime planAdjustmentShownSince(DateTime now) =>
    DateTime(now.year, now.month, now.day - kPlanAdjustmentShownDays);

/// The adjustment the card shows: the newest one the runner has not taken
/// back, made in the last [kPlanAdjustmentShownDays] days, that has a line to
/// show. Null when there is none.
PlanAdjustmentRecord? latestPlanAdjustment(
    Iterable<PlanAdjustmentRecord> records, DateTime now) {
  final since = planAdjustmentShownSince(now);
  PlanAdjustmentRecord? latest;
  for (final r in records) {
    if (r.revertedAt != null || r.lines.isEmpty) continue;
    if (r.createdAt.isBefore(since)) continue;
    if (latest == null || r.createdAt.isAfter(latest.createdAt)) latest = r;
  }
  return latest;
}

/// Whether [record] already answered a workout missed on [missedDateIso]
/// (YYYY-MM-DD): it was made on or after that day, given as the local ISO day
/// [adjustedOnIso]. The host then leaves the missed-workout prompt out, so
/// one miss is never two cards.
bool planAdjustmentCoversMiss(
        PlanAdjustmentRecord? record, String adjustedOnIso, String missedDateIso) =>
    record != null && adjustedOnIso.compareTo(missedDateIso) >= 0;
