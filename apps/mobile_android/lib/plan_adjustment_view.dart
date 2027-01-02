/// What the plan screen says about an adjustment the plan made to itself
/// (issue #1753): the stored `plan_adjustments` row, or the engine's result
/// for a free runner, turned into "what changed" lines. Pure: the card
/// formats dates, kinds and distances in the runner's locale and unit.
library;

import 'package:core_models/core_models.dart';

import 'comeback.dart' show kLayoffMinDays;
import 'cycle_plan.dart' show daysBetweenIso;
import 'plan_auto_adjust.dart';
import 'plan_break.dart' show breakAnswerWasDismissal, breakWindow;
import 'plan_bulk_ops.dart' show shiftIsoDate;
import 'plan_missed_prompt.dart' show missedPromptWindowDays;
import 'training.dart' show toIsoDate;

/// How long an applied adjustment stays on the plan screen.
const int kPlanAdjustmentShownDays = 14;

/// The missed-workout prompt looks back this many days, so an adjustment
/// younger than this answers the same miss the prompt would ask about.
const int kPlanAdjustmentCoversMissDays = missedPromptWindowDays;

final RegExp _isoDay = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// The stored trigger, or null for one this build does not know.
AutoAdjustTrigger? parseAutoAdjustTrigger(String raw) {
  for (final t in AutoAdjustTrigger.values) {
    if (t.wire == raw) return t;
  }
  return null;
}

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

  /// How many workouts the adjustment changed, as stored: what a revert's
  /// count is measured against. [lines] can be fewer, since an entry this
  /// build cannot read is no line.
  final int changeCount;

  const PlanAdjustmentRecord({
    required this.id,
    required this.trigger,
    required this.weekIndex,
    required this.occurrenceKey,
    required this.createdAt,
    required this.revertedAt,
    required this.lines,
    int? changeCount,
  }) : changeCount = changeCount ?? lines.length;

  factory PlanAdjustmentRecord.fromRow(PlanAdjustmentRow row) =>
      PlanAdjustmentRecord(
        id: row.id,
        trigger: row.trigger,
        weekIndex: row.weekIndex,
        occurrenceKey: row.occurrenceKey,
        createdAt: row.createdAt,
        revertedAt: row.revertedAt,
        lines: planAdjustmentLinesFromJson(row.changes),
        changeCount: row.changes is List ? (row.changes as List).length : null,
      );
}

AutoAdjustWorkoutState? _stateFromJson(Object? json) {
  if (json is! Map) return null;
  final date = json['scheduled_date'];
  final kind = json['kind'];
  final metres = json['target_distance_m'];
  if (date is! String || !_isoDay.hasMatch(date)) return null;
  if (kind is! String || kind.isEmpty) return null;
  if (metres != null && (metres is! num || !metres.isFinite || metres < 0)) {
    return null;
  }
  return AutoAdjustWorkoutState(
    scheduledDate: date,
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

/// The adjustment the card shows: the plan's newest one, when it was made in
/// the last [kPlanAdjustmentShownDays] days, is not reverted and has at least
/// one line to show. Null otherwise. An older one never stands in for a
/// newest one that was reverted or that this build cannot read: it is not
/// what last changed the plan, and right after Keep the original week it
/// would read as the change the runner just turned down. Web twin:
/// `latestAdjustment`.
PlanAdjustmentRecord? latestPlanAdjustment(
    Iterable<PlanAdjustmentRecord> records, DateTime now) {
  PlanAdjustmentRecord? newest;
  for (final r in records) {
    if (newest == null || r.createdAt.isAfter(newest.createdAt)) newest = r;
  }
  if (newest == null || newest.revertedAt != null) return null;
  if (now.difference(newest.createdAt) >=
      const Duration(days: kPlanAdjustmentShownDays)) {
    return null;
  }
  if (newest.lines.isEmpty || parseAutoAdjustTrigger(newest.trigger) == null) {
    return null;
  }
  return newest;
}

/// The one change a free runner is told about, and how many more there were:
/// the long run for a long-run make-up, otherwise the earliest change. Web
/// twin: `headlineChange`.
({PlanAdjustmentLine line, int others})? headlinePlanAdjustmentChange(
    String trigger, List<PlanAdjustmentLine> lines) {
  if (lines.isEmpty) return null;
  PlanAdjustmentLine? long;
  if (trigger == AutoAdjustTrigger.missedLongRun.wire) {
    for (final l in lines) {
      if (l.before.kind == 'long') {
        long = l;
        break;
      }
    }
  }
  return (line: long ?? lines.first, others: lines.length - 1);
}

/// The one question every host asks before it shows something else about a
/// missed workout (the missed-workout prompt, its make-up preview, Home's
/// plan nudge): true while [shown], the adjustment [latestPlanAdjustment]
/// picked, is young enough to have answered the miss those would ask about.
/// One miss is then one card. Web twin: `adjustmentCoversRecentMiss`.
bool planAdjustmentCoversRecentMiss(PlanAdjustmentRecord? shown, DateTime now) =>
    shown != null &&
    now.difference(shown.createdAt) <
        const Duration(days: kPlanAdjustmentCoversMissDays);

/// The engine's `pause` input: the last break in this plan the runner
/// answered with "Keep the plan as it is" (`breakAnswerWasDismissal`), from
/// the stored answer's own `from` and `until`. Null while the answer is
/// unknown (the settings bag has not loaded) or the offer is still on screen,
/// when easing the week would choose for them
/// (docs/features/plan_auto_adjust.md § How it runs); after a break change
/// they accepted, which already re-ran the missed weeks; and for a window
/// that reads wrong. Web twin: `autoAdjustPause`, without its `resumed`.
AutoAdjustPause? answeredBreakPause({
  required String planId,
  required bool dismissalLoaded,
  required bool offerShowing,
  required Object? dismissedPref,
}) {
  if (!dismissalLoaded || offerShowing) return null;
  if (!breakAnswerWasDismissal(dismissedPref)) return null;
  final found = breakWindow(null, dismissedPref, planId, '');
  if (found == null ||
      !_isoDay.hasMatch(found.fromIso) ||
      !_isoDay.hasMatch(found.untilIso)) {
    return null;
  }
  if (found.fromIso.compareTo(found.untilIso) > 0) return null;
  return AutoAdjustPause(fromIso: found.fromIso, untilIso: found.untilIso);
}

/// The pause a plan was last resumed from, in the runner's local days: the
/// day it began to the day it was resumed. The plan row keeps both after the
/// resume (`last_pause_started_at`, `last_pause_ended_at`), so any device
/// that reads the plan knows the pause. Null for a plan never resumed, or
/// one whose dates run backwards. Web twin: `storedPause`.
AutoAdjustPause? storedPlanPause({
  required DateTime? startedAt,
  required DateTime? endedAt,
}) {
  if (startedAt == null || endedAt == null) return null;
  final fromIso = toIsoDate(startedAt.toLocal());
  final untilIso = toIsoDate(endedAt.toLocal());
  if (fromIso.compareTo(untilIso) > 0) return null;
  return AutoAdjustPause(fromIso: fromIso, untilIso: untilIso);
}

/// The plan as it stands now, which says whether it was started over after a
/// pause.
class PlanStart {
  /// The plan's own first day.
  final String startIso;
  final String todayIso;

  /// The days the plan has a session on, rest days left out; any order.
  final Iterable<String> trainingDaysIso;

  const PlanStart({
    required this.startIso,
    required this.todayIso,
    required this.trainingDaysIso,
  });
}

/// What `plan_return_state` says about a pause the plan is about to be eased
/// for.
class PlanReturnState {
  /// The runner has been running again since the layoff stored on the plan
  /// row, or has run its eased week, so it eases nothing more. It says nothing
  /// of a break kept since.
  final bool spent;

  /// The workouts already eased for this pause.
  final Set<String> easedIds;

  const PlanReturnState({required this.spent, required this.easedIds});
}

/// The last resume as it counts for a plan that starts on or after its last
/// day, which is a plan started over; any other plan keeps it as it is. From
/// [kLayoffMinDays] the return moves to the new start's first session, and
/// waits until that is a week away or less. A shorter one is returned
/// unchanged: the database has already dropped it from a plan started over.
AutoAdjustPause? _resumeForStart(AutoAdjustPause? pause, PlanStart plan) {
  if (pause == null ||
      plan.startIso.compareTo(pause.untilIso) < 0 ||
      (daysBetweenIso(pause.fromIso, pause.untilIso) ?? 0) < kLayoffMinDays) {
    return pause;
  }
  String? first;
  for (final d in plan.trainingDaysIso) {
    if (d.compareTo(plan.startIso) < 0) continue;
    if (first == null || d.compareTo(first) < 0) first = d;
  }
  if (first == null || plan.todayIso.compareTo(shiftIsoDate(first, -7)) < 0) {
    return null;
  }
  return AutoAdjustPause(fromIso: pause.fromIso, untilIso: first);
}

/// Whether a pause can still ease a day from today on, so the server must be
/// asked for its [PlanReturnState] first.
bool pauseInReach(AutoAdjustPause? pause, String todayIso) =>
    pause != null &&
    todayIso.compareTo(shiftIsoDate(pause.untilIso, 6)) <= 0;

/// What the engine is told of a pause.
typedef EngineReturn = ({
  AutoAdjustPause? pause,
  bool easeReturn,
  Set<String> easedIds,
});

/// Asks the server about [pause] when it can still ease a day. Once the pause
/// stored on the row is spent, what counts is [pauseIfSpent], the same choice
/// made without it. With no answer nothing is eased, and everything else the
/// engine does goes on. Never throws.
Future<EngineReturn> returnForEngine({
  required AutoAdjustPause? pause,
  required AutoAdjustPause? pauseIfSpent,
  required String todayIso,
  required Future<PlanReturnState> Function() ask,
  required void Function(Object error) onError,
}) async {
  if (!pauseInReach(pause, todayIso)) {
    return (pause: pause, easeReturn: true, easedIds: const <String>{});
  }
  try {
    final back = await ask();
    return (
      pause: back.spent ? pauseIfSpent : pause,
      easeReturn: true,
      easedIds: back.easedIds,
    );
  } catch (e) {
    onError(e);
    return (pause: pause, easeReturn: false, easedIds: const <String>{});
  }
}

/// The engine's `pause`: the later of the pause the plan was last resumed
/// from ([resumed], from [storedPlanPause]) and the break the runner kept
/// the plan through ([answeredBreak], from [answeredBreakPause]). Later by
/// last day, the resume on a tie. A plan started over since a kept break reads
/// only its own row: the database stored the break there when it was long
/// enough to count. Null while the break offer shows or is
/// not yet known, as for the break itself. Web twin: `autoAdjustPause`.
AutoAdjustPause? planPauseForEngine({
  required bool dismissalLoaded,
  required bool offerShowing,
  required AutoAdjustPause? resumed,
  required AutoAdjustPause? answeredBreak,
  required PlanStart plan,
}) {
  if (!dismissalLoaded || offerShowing) return null;
  final back = _resumeForStart(resumed, plan);
  final kept = answeredBreak != null &&
          plan.startIso.compareTo(answeredBreak.untilIso) >= 0
      ? null
      : answeredBreak;
  if (back != null && kept != null) {
    return kept.untilIso.compareTo(back.untilIso) > 0 ? kept : back;
  }
  return back ?? kept;
}

/// Whether the plan may adjust itself now, as far as the break offer goes:
/// not while the offer shows, and not before it is known whether it will.
bool autoAdjustClearOfBreakOffer({
  required bool dismissalLoaded,
  required bool offerShowing,
}) =>
    dismissalLoaded && !offerShowing;

/// The engine's `handledKeys`: the occurrence key of every adjustment the
/// plan has, reverted or not.
Set<String> handledOccurrenceKeys(Iterable<PlanAdjustmentRecord> records) =>
    {for (final r in records) r.occurrenceKey};

/// The engine's `stretchedIds`: every long run one of the plan's adjustments
/// made longer, reverted or not.
Set<String> stretchedLongIds(Iterable<PlanAdjustmentRecord> records) => {
      for (final r in records)
        for (final l in r.lines)
          if (l.after.kind == 'long' &&
              (l.after.targetDistanceM ?? 0) > (l.before.targetDistanceM ?? 0))
            l.workoutId,
    };

/// The engine's `answeredIds`: the workouts the runner already answered
/// through the missed-workout prompt (`plan_workouts.missed_ack_at`).
Set<String> answeredMissIds(Iterable<PlanWorkoutRow> workouts) => {
      for (final w in workouts)
        if (w.missedAckAt != null) w.id,
    };

/// What "Keep the original week" did, from the count
/// `revert_plan_adjustment` returns.
enum PlanAdjustmentRevertOutcome {
  /// Every changed workout is back as it was.
  all,

  /// Some went back; the rest had been changed since and were left alone.
  some,

  /// Nothing could be put back (or it was already taken back).
  none,
}

PlanAdjustmentRevertOutcome planAdjustmentRevertOutcome(
    {required int restored, required int changed}) {
  if (restored <= 0) return PlanAdjustmentRevertOutcome.none;
  return restored < changed
      ? PlanAdjustmentRevertOutcome.some
      : PlanAdjustmentRevertOutcome.all;
}

/// How a failed `apply_plan_adjustment` that is not a `PADJ` answer is
/// treated. Web twin: `adjustErrorKind`'s `refused`.
bool planAdjustmentRuleRefusal(Object? code) => code == '22023' || code == '42501';
