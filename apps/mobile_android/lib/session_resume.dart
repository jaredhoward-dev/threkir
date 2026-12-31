/// Session resume — the follow-along runner's in-progress record.
///
/// Pure and clock-free. The runner writes one record per user after every
/// step transition and every few seconds; on opening the plan it reads it back
/// and asks "Resume <plan> at step N?". This module owns the record's wire
/// shape, its validation, the 12 h expiry, whether a changed plan can still be
/// resumed, and the measured session time the log records.
///
/// Rules:
///  - the wire shape is JSON with `v: 1`; anything else, any missing or
///    mistyped field, or a phase outside the session_pacing vocabulary parses
///    as null (a corrupt record is discarded, never half-read).
///  - a record is expired once its `savedAtMs` is more than 12 h before now
///    (wall clock); an expired record can only be saved as partial or
///    discarded.
///  - unchanged plan (`planUpdatedAt` equal) and the step at `stepIndex` still
///    carries `stepKey`: resume there. Otherwise resume by step key: the record's
///    step key and every recorded outcome's key must exist in the plan's steps;
///    if any is missing, offer Save as partial only.
///  - resume enters the step without a countdown: a timed step (or a rest)
///    lands in `waiting`, an untimed reps step in `running` (it has no clock).
///  - measured time = the session's active time, start to finish minus pauses,
///    summed across resumes (the time the app was closed is not counted). The
///    runner accrues it from a monotonic clock (performance.now on web,
///    Stopwatch on mobile): only the persisted anchors (`startedAtMs`,
///    `savedAtMs`) are wall clock. Lead-ins, side switches and waits for Start
///    count; pauses do not.
///  - an idle interval (a wait for Start, or an untimed reps step) counts for
///    at most [sessionIdleCapMs] from the moment it began, so a phone left on
///    a waiting step does not log the afternoon; a backwards clock adds
///    nothing. The logged total is bounded at twice the plan's estimate plus
///    30 min, the plausibility rule isPlausibleRunDuration applies to runs.
///  - `checkin` is a slot for the check-in score (#1656): `{ label, score }` or
///    null; a malformed one reads as null rather than failing the record.
///  - `workoutId` is the id the session's gym workout is logged under, chosen
///    when the run starts, so a save retried after a lost response finds the
///    row it already wrote; absent or mistyped reads as null.
///  - a record whose phase is `done` is a finished run whose save did not
///    land: it resolves to [ResumeFinish] (log it with its computed verdict),
///    never to a resume.
///  - `catchUp` is set while the player is in a catch-up
///    (session_catch_up.dart): the keys of the steps it plays, and of the step
///    the session itself is on, null when the session had run to its end.
///    `stepIndex` / `stepKey` are then the catch-up's step. Absent (a record
///    from before catch-ups) reads as null; a malformed one fails the record,
///    because without it the step would be read as the session's own place.
///  - a catch-up of a session that had run to its end resolves to
///    [ResumeFinish] when it can no longer be resumed: nothing in the plan was
///    left unreached.
///
/// Web twin: apps/web/src/lib/social/session_resume.ts — keep in lockstep
/// (same algorithm, edge cases, outputs, and test count).
library;

import 'dart:convert';

import 'session_pacing.dart';
import 'session_steps.dart';

const int sessionResumeVersion = 1;
const int sessionResumeTtlMs = 12 * 60 * 60 * 1000;

/// How often the runner rewrites the record between transitions.
const int sessionResumeSaveEveryMs = 5000;

/// The most one idle interval (a wait, an untimed step) adds to active time.
const int sessionIdleCapMs = 10 * 60 * 1000;

/// The logged total's margin over twice the plan's estimate.
const int sessionDurationMarginS = 30 * 60;

class ResumeCheckin {
  const ResumeCheckin({required this.label, required this.score});

  final String label;
  final num score;

  Map<String, Object?> toJson() => {'label': label, 'score': score};

  @override
  bool operator ==(Object other) =>
      other is ResumeCheckin && other.label == label && other.score == score;

  @override
  int get hashCode => Object.hash(label, score);
}

class ResumeResult {
  const ResumeResult({
    required this.key,
    required this.itemId,
    required this.movementName,
    required this.kind,
    required this.side,
    required this.round,
    required this.targetDurationS,
    required this.actualDurationS,
    required this.status,
  });

  /// The step's expansion key: what a changed plan is matched on.
  final String key;
  final String itemId;
  final String movementName;
  final SessionItemKind kind;
  final SessionSide? side;
  final int round;
  final int? targetDurationS;
  final int? actualDurationS;
  final SessionStepStatus status;

  SessionStepResult toStepResult() => SessionStepResult(
        itemId: itemId,
        movementName: movementName,
        kind: kind,
        side: side,
        round: round,
        targetDurationS: targetDurationS,
        actualDurationS: actualDurationS,
        status: status,
      );

  Map<String, Object?> toJson() => {
        'key': key,
        'itemId': itemId,
        'movementName': movementName,
        'kind': kind.name,
        'side': side?.name,
        'round': round,
        'targetDurationS': targetDurationS,
        'actualDurationS': actualDurationS,
        'status': status.name,
      };
}

class ResumeCatchUp {
  const ResumeCatchUp({required this.stepKeys, required this.returnKey});

  final List<String> stepKeys;
  final String? returnKey;

  Map<String, Object?> toJson() => {
        'stepKeys': stepKeys,
        'returnKey': returnKey,
      };
}

/// A catch-up in the plan's own step indexes.
class CatchUpPlace {
  const CatchUpPlace({required this.order, required this.returnIndex});

  final List<int> order;

  /// The step the session is on; the plan's length when it is over.
  final int returnIndex;
}

class SessionResumeRecord {
  const SessionResumeRecord({
    required this.planId,
    required this.planUpdatedAt,
    required this.planTitle,
    required this.stepIndex,
    required this.stepKey,
    required this.phase,
    required this.startedAtMs,
    required this.savedAtMs,
    required this.activeMs,
    required this.results,
    required this.checkin,
    this.workoutId,
    this.catchUp,
  });

  final String planId;
  final String planUpdatedAt;
  final String planTitle;
  final int stepIndex;
  final String stepKey;
  final PacingPhase phase;
  final int startedAtMs;
  final int savedAtMs;
  final int activeMs;
  final List<ResumeResult> results;
  final ResumeCheckin? checkin;
  final String? workoutId;
  final ResumeCatchUp? catchUp;

  SessionResumeRecord copyWithoutCheckin() => SessionResumeRecord(
        planId: planId,
        planUpdatedAt: planUpdatedAt,
        planTitle: planTitle,
        stepIndex: stepIndex,
        stepKey: stepKey,
        phase: phase,
        startedAtMs: startedAtMs,
        savedAtMs: savedAtMs,
        activeMs: activeMs,
        results: results,
        checkin: null,
        workoutId: workoutId,
        catchUp: catchUp,
      );

  Map<String, Object?> toJson() => {
        'v': sessionResumeVersion,
        'planId': planId,
        'planUpdatedAt': planUpdatedAt,
        'planTitle': planTitle,
        'stepIndex': stepIndex,
        'stepKey': stepKey,
        'phase': phase.wire,
        'startedAtMs': startedAtMs,
        'savedAtMs': savedAtMs,
        'activeMs': activeMs,
        'results': [for (final r in results) r.toJson()],
        'checkin': checkin?.toJson(),
        'workoutId': workoutId,
        'catchUp': catchUp?.toJson(),
      };
}

sealed class ResumePlan {
  const ResumePlan();
}

class ResumeAt extends ResumePlan {
  const ResumeAt(this.index, this.outcomes, this.catchUp);
  final int index;
  final List<PacingOutcome?> outcomes;
  final CatchUpPlace? catchUp;
}

class ResumeFinish extends ResumePlan {
  const ResumeFinish();
}

class ResumePartialOnly extends ResumePlan {
  const ResumePartialOnly();
}

String serializeResume(SessionResumeRecord record) =>
    jsonEncode(record.toJson());

ResumeCheckin? _parseCheckin(Object? raw) {
  if (raw is! Map) return null;
  final label = raw['label'];
  final score = raw['score'];
  if (label is! String || score is! num || !score.isFinite) return null;
  return ResumeCheckin(label: label, score: score);
}

bool _isIntOrNull(Object? v) => v == null || v is int;

ResumeResult? _parseResult(Object? raw) {
  if (raw is! Map) return null;
  final key = raw['key'];
  final itemId = raw['itemId'];
  final movementName = raw['movementName'];
  if (key is! String || itemId is! String || movementName is! String) {
    return null;
  }
  final kind = SessionItemKind.values
      .where((k) => k.name == raw['kind'])
      .firstOrNull;
  if (kind == null) return null;
  final sideRaw = raw['side'];
  SessionSide? side;
  if (sideRaw != null) {
    side = SessionSide.values.where((s) => s.name == sideRaw).firstOrNull;
    if (side == null) return null;
  }
  final round = raw['round'];
  if (round is! int || round < 1) return null;
  final target = raw['targetDurationS'];
  final actual = raw['actualDurationS'];
  if (!_isIntOrNull(target) || !_isIntOrNull(actual)) return null;
  final status = SessionStepStatus.values
      .where((s) => s.name == raw['status'])
      .firstOrNull;
  if (status == null) return null;
  return ResumeResult(
    key: key,
    itemId: itemId,
    movementName: movementName,
    kind: kind,
    side: side,
    round: round,
    targetDurationS: target as int?,
    actualDurationS: actual as int?,
    status: status,
  );
}

({ResumeCatchUp? value})? _parseCatchUp(Object? raw) {
  if (raw == null) return (value: null);
  if (raw is! Map) return null;
  final stepKeys = raw['stepKeys'];
  final returnKey = raw['returnKey'];
  if (stepKeys is! List || stepKeys.isEmpty) return null;
  if (!stepKeys.every((k) => k is String)) return null;
  if (!raw.containsKey('returnKey') || returnKey is! String?) return null;
  return (
    value: ResumeCatchUp(
      stepKeys: stepKeys.cast<String>(),
      returnKey: returnKey,
    ),
  );
}

SessionResumeRecord? parseResume(String? raw) {
  if (raw == null) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final o = decoded;
  if (o['v'] != sessionResumeVersion) return null;
  final planId = o['planId'];
  if (planId is! String || planId.isEmpty) return null;
  final planUpdatedAt = o['planUpdatedAt'];
  final planTitle = o['planTitle'];
  if (planUpdatedAt is! String || planTitle is! String) return null;
  final stepIndex = o['stepIndex'];
  final stepKey = o['stepKey'];
  if (stepIndex is! int || stepIndex < 0 || stepKey is! String) return null;
  final phase =
      PacingPhase.values.where((p) => p.wire == o['phase']).firstOrNull;
  if (phase == null) return null;
  final startedAtMs = o['startedAtMs'];
  final savedAtMs = o['savedAtMs'];
  final activeMs = o['activeMs'];
  if (startedAtMs is! int ||
      savedAtMs is! int ||
      activeMs is! int ||
      activeMs < 0) {
    return null;
  }
  final rawResults = o['results'];
  if (rawResults is! List) return null;
  final results = <ResumeResult>[];
  for (final r in rawResults) {
    final parsed = _parseResult(r);
    if (parsed == null) return null;
    results.add(parsed);
  }
  final catchUp = _parseCatchUp(o['catchUp']);
  if (catchUp == null) return null;
  return SessionResumeRecord(
    planId: planId,
    planUpdatedAt: planUpdatedAt,
    planTitle: planTitle,
    stepIndex: stepIndex,
    stepKey: stepKey,
    phase: phase,
    startedAtMs: startedAtMs,
    savedAtMs: savedAtMs,
    activeMs: activeMs,
    results: results,
    checkin: _parseCheckin(o['checkin']),
    workoutId: o['workoutId'] is String && (o['workoutId'] as String).isNotEmpty
        ? o['workoutId'] as String
        : null,
    catchUp: catchUp.value,
  );
}

bool isResumeExpired(SessionResumeRecord record, int nowWallMs) =>
    nowWallMs - record.savedAtMs > sessionResumeTtlMs;

/// The catch-up as the record keeps it: by step key.
ResumeCatchUp? recordCatchUp(List<SessionStep> steps, CatchUpPlace? place) {
  if (place == null) return null;
  return ResumeCatchUp(
    stepKeys: [for (final i in place.order) steps[i].key],
    returnKey: place.returnIndex < steps.length
        ? steps[place.returnIndex].key
        : null,
  );
}

/// Whether the session had run to its end, a catch-up from its summary or not.
bool sessionHadEnded(SessionResumeRecord record) {
  final catchUp = record.catchUp;
  return record.phase == PacingPhase.done ||
      (catchUp != null && catchUp.returnKey == null);
}

/// Where the record lands in the plan's current steps, or that it can't.
ResumePlan resolveResume(
  SessionResumeRecord record,
  List<SessionStep> steps,
  String planUpdatedAt,
  int nowWallMs,
) {
  if (record.phase == PacingPhase.done) return const ResumeFinish();
  final catchUp = record.catchUp;
  final ResumePlan unresumable = sessionHadEnded(record)
      ? const ResumeFinish()
      : const ResumePartialOnly();
  if (isResumeExpired(record, nowWallMs)) return unresumable;
  final indexByKey = <String, int>{
    for (var i = 0; i < steps.length; i++) steps[i].key: i,
  };
  int? index;
  if (record.planUpdatedAt == planUpdatedAt &&
      record.stepIndex < steps.length &&
      steps[record.stepIndex].key == record.stepKey) {
    index = record.stepIndex;
  } else {
    index = indexByKey[record.stepKey];
  }
  if (index == null) return unresumable;
  final outcomes = List<PacingOutcome?>.filled(steps.length, null);
  for (final r in record.results) {
    final i = indexByKey[r.key];
    if (i == null) return unresumable;
    outcomes[i] = PacingOutcome(
      r.status == SessionStepStatus.completed
          ? PacingStatus.completed
          : PacingStatus.skipped,
      r.actualDurationS,
    );
  }
  if (catchUp == null) return ResumeAt(index, outcomes, null);
  final returnIndex = catchUp.returnKey == null
      ? steps.length
      : indexByKey[catchUp.returnKey];
  final order = [for (final key in catchUp.stepKeys) indexByKey[key] ?? -1];
  if (returnIndex == null || order.contains(-1) || !order.contains(index)) {
    return unresumable;
  }
  return ResumeAt(
    index,
    outcomes,
    CatchUpPlace(order: order, returnIndex: returnIndex),
  );
}

/// The pacing state a resume enters: the step, never mid-countdown.
PacingState resumePacing(
  List<PacingStep> steps,
  int index,
  List<PacingOutcome?> outcomes,
  int nowMs,
) {
  final PacingPhase phase;
  if (index >= steps.length) {
    phase = PacingPhase.done;
  } else if (isTimedStep(steps[index])) {
    phase = PacingPhase.waiting;
  } else {
    phase = PacingPhase.running;
  }
  return PacingState(
    phase: phase,
    index: index,
    phaseStartMs: nowMs,
    pausedFrom: null,
    pausedElapsedMs: 0,
    lastTapMs: null,
    stepStartMs: nowMs,
    outcomes: List<PacingOutcome?>.of(outcomes),
  );
}

/// The results so far, in step order, each carrying its step key.
List<ResumeResult> resumeResults(
  List<SessionStep> steps,
  List<PacingOutcome?> outcomes,
) {
  final results = <ResumeResult>[];
  for (var i = 0; i < outcomes.length; i++) {
    final outcome = outcomes[i];
    if (outcome == null || i >= steps.length) continue;
    final step = steps[i];
    results.add(ResumeResult(
      key: step.key,
      itemId: step.itemId,
      movementName: step.movementName,
      kind: step.kind,
      side: step.side,
      round: step.round,
      targetDurationS: step.durationS,
      actualDurationS: outcome.actualS,
      status: outcome.status == PacingStatus.completed
          ? SessionStepStatus.completed
          : SessionStepStatus.skipped,
    ));
  }
  return results;
}

/// Whether there is anything to save: at least one movement was completed.
/// Skipped steps and rests are nothing done.
bool hasCompletedMovement(List<SessionStepResult> results) => results.any((r) =>
    r.kind != SessionItemKind.rest &&
    r.status == SessionStepStatus.completed);

/// When the current idle interval began: the phase start of a wait for Start
/// or of an untimed (reps) step running, else null.
int? sessionIdleSinceMs(PacingState state, List<PacingStep> steps) {
  if (state.phase == PacingPhase.waiting) return state.phaseStartMs;
  if (state.phase == PacingPhase.running &&
      state.index < steps.length &&
      !isTimedStep(steps[state.index])) {
    return state.phaseStartMs;
  }
  return null;
}

/// Accrue active time from one monotonic sample to the next: the interval
/// counts unless the runner was paused (or done) over it, and an idle one
/// ([idleSinceMs] non-null) only up to [sessionIdleCapMs] after it began.
int accrueActiveMs(
  int activeMs,
  PacingPhase phaseOverInterval,
  int fromMs,
  int toMs, [
  int? idleSinceMs,
]) {
  if (phaseOverInterval == PacingPhase.paused ||
      phaseOverInterval == PacingPhase.done) {
    return activeMs;
  }
  final cap = idleSinceMs == null ? null : idleSinceMs + sessionIdleCapMs;
  final end = cap != null && cap < toMs ? cap : toMs;
  return activeMs + (end - fromMs > 0 ? end - fromMs : 0);
}

/// The logged duration: whole seconds of active time, null when none ran,
/// bounded at twice the plan's estimate plus [sessionDurationMarginS] when
/// the plan has one.
int? measuredDurationS(int activeMs, [int estimateS = 0]) {
  final s = (activeMs / 1000).round();
  if (s <= 0) return null;
  if (estimateS <= 0) return s;
  final bound = 2 * estimateS + sessionDurationMarginS;
  return s < bound ? s : bound;
}
