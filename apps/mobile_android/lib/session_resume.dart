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
///  - `checkin` is a slot for the check-in score (#1656): `{ label, score }` or
///    null; a malformed one reads as null rather than failing the record.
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
      };
}

sealed class ResumePlan {
  const ResumePlan();
}

class ResumeAt extends ResumePlan {
  const ResumeAt(this.index, this.outcomes);
  final int index;
  final List<PacingOutcome?> outcomes;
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
  );
}

bool isResumeExpired(SessionResumeRecord record, int nowWallMs) =>
    nowWallMs - record.savedAtMs > sessionResumeTtlMs;

/// Where the record lands in the plan's current steps, or Save as partial only.
ResumePlan resolveResume(
  SessionResumeRecord record,
  List<SessionStep> steps,
  String planUpdatedAt,
  int nowWallMs,
) {
  if (isResumeExpired(record, nowWallMs)) return const ResumePartialOnly();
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
  if (index == null) return const ResumePartialOnly();
  final outcomes = List<PacingOutcome?>.filled(steps.length, null);
  for (final r in record.results) {
    final i = indexByKey[r.key];
    if (i == null) return const ResumePartialOnly();
    outcomes[i] = PacingOutcome(
      r.status == SessionStepStatus.completed
          ? PacingStatus.completed
          : PacingStatus.skipped,
      r.actualDurationS,
    );
  }
  return ResumeAt(index, outcomes);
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

/// Accrue active time from one monotonic sample to the next: the interval
/// counts unless the runner was paused (or done) over it.
int accrueActiveMs(
  int activeMs,
  PacingPhase phaseOverInterval,
  int fromMs,
  int toMs,
) {
  if (phaseOverInterval == PacingPhase.paused ||
      phaseOverInterval == PacingPhase.done) {
    return activeMs;
  }
  return activeMs + (toMs - fromMs > 0 ? toMs - fromMs : 0);
}

/// The logged duration: whole seconds of active time, null when none ran.
int? measuredDurationS(int activeMs) {
  final s = (activeMs / 1000).round();
  return s > 0 ? s : null;
}
