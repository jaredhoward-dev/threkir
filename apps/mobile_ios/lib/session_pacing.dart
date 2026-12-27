/// Session runner pacing — the follow-along runner's timing state machine.
///
/// Pure and clock-free: every transition takes an explicit `nowMs`, so both
/// platforms drive it from their own ticker and the whole flow is unit-testable
/// without a timer. The runner owns the ticker, TTS and rendering; this module
/// owns which phase the runner is in, when it ends, and what each step's
/// outcome was.
///
/// Phases (names are persisted by resume, #1655 — keep them stable):
///  - waiting   a timed step is shown with a Start button; nothing counts.
///  - lead_in   the "3, 2, 1, go" countdown before a timed step.
///  - running   the step's own clock (a reps step runs with no deadline).
///  - paused    any counting phase frozen; Resume returns to it.
///  - switching the pause between the two sides of a per-side item.
///  - done      past the last step.
///
/// Rules:
///  - reaching a timed step, whether the step before ran out or was ended with
///    Done or Skip: the other side of the same item enters `switching` (skipped
///    when switchS is 0); a repeat of the same item (its next repeat, or the
///    next round) runs on
///    with no wait, straight from the rest before it when that rest ran out,
///    else through `lead_in`; any other step enters `waiting` when
///    waitBetweenSteps, else `lead_in`. The waits fall between movements, not
///    inside one: nobody holding a position can tap every ten seconds.
///  - Back to the previous step enters `waiting` when waitBetweenSteps, else
///    `lead_in`.
///  - Start, Restart, and a Back that restarts the current step enter `lead_in`
///    (skipped when leadInS is 0).
///  - the first step enters as if a step had just ended.
///  - a rest step and an untimed step (reps, or no positive duration) always
///    enter `running` directly.
///  - a phase that ends on its own ends at its exact boundary, not at the tick
///    that noticed it, so a late tick never shortens the next phase.
///  - a Start, Pause/Resume, Back or Restart within doubleTapMs of the last
///    accepted tap is ignored, so a double tap can't start and then pause, or
///    land a Done's second tap on the next step's Pause.
///  - a Skip within skipDoubleTapMs of the last accepted tap is ignored, so a
///    double-tapped Skip can't skip the next step too. The window is short
///    because skipping several steps in a row on purpose is ordinary.
///  - a Done within doubleTapMs of the current step becoming current is
///    ignored, so a double-tapped Done can't record the next step completed.
///  - Back restarts the current step when it has run at least
///    backRestartThresholdMs, else goes to the previous step and clears its
///    outcome (the first step just restarts).
///  - Skip records `skipped`, never `completed`; Done records `completed` with
///    the seconds actually run; a step that runs out records its full target.
///    Done on a timed step whose clock never ran (waiting, lead_in, switching,
///    or a pause of one) records `skipped`: nothing was done. A reps step's
///    Done always records `completed`.
///
/// Web twin: apps/web/src/lib/social/session_pacing.ts — keep in lockstep
/// (same algorithm, edge cases, outputs, and test count).
library;

import 'session_steps.dart';

enum PacingPhase {
  waiting('waiting'),
  leadIn('lead_in'),
  running('running'),
  paused('paused'),
  switching('switching'),
  done('done');

  const PacingPhase(this.wire);
  final String wire;
}

enum PacingStatus { completed, skipped }

enum PacingTap { start, pause, done, skip, back, restart }

class PacingStep {
  const PacingStep({
    required this.kind,
    required this.durationS,
    required this.side,
    required this.itemId,
    required this.round,
  });

  factory PacingStep.of(SessionStep s) => PacingStep(
        kind: s.kind,
        durationS: s.durationS,
        side: s.side,
        itemId: s.itemId,
        round: s.round,
      );

  final SessionItemKind kind;
  final int? durationS;
  final SessionSide? side;
  final String itemId;
  final int round;
}

class PacingConfig {
  const PacingConfig({
    this.waitBetweenSteps = true,
    this.leadInS = 3,
    this.switchS = sessionSwitchS,
    this.doubleTapMs = 700,
    this.skipDoubleTapMs = 300,
    this.backRestartThresholdMs = 2000,
  });

  final bool waitBetweenSteps;
  final int leadInS;
  final int switchS;
  final int doubleTapMs;
  final int skipDoubleTapMs;
  final int backRestartThresholdMs;

  PacingConfig copyWith({bool? waitBetweenSteps, int? leadInS, int? switchS}) =>
      PacingConfig(
        waitBetweenSteps: waitBetweenSteps ?? this.waitBetweenSteps,
        leadInS: leadInS ?? this.leadInS,
        switchS: switchS ?? this.switchS,
        doubleTapMs: doubleTapMs,
        skipDoubleTapMs: skipDoubleTapMs,
        backRestartThresholdMs: backRestartThresholdMs,
      );
}

const PacingConfig defaultPacing = PacingConfig();

class PacingOutcome {
  const PacingOutcome(this.status, this.actualS);
  final PacingStatus status;
  final int? actualS;

  @override
  bool operator ==(Object other) =>
      other is PacingOutcome &&
      other.status == status &&
      other.actualS == actualS;

  @override
  int get hashCode => Object.hash(status, actualS);

  @override
  String toString() => 'PacingOutcome($status, $actualS)';
}

class PacingState {
  const PacingState({
    required this.phase,
    required this.index,
    required this.phaseStartMs,
    required this.pausedFrom,
    required this.pausedElapsedMs,
    required this.lastTapMs,
    required this.stepStartMs,
    required this.outcomes,
  });

  final PacingPhase phase;
  final int index;
  final int phaseStartMs;

  /// The phase a pause froze, else null.
  final PacingPhase? pausedFrom;

  /// ms the frozen phase had run when paused (0 when not paused).
  final int pausedElapsedMs;
  final int? lastTapMs;

  /// When the step at `index` became current.
  final int stepStartMs;

  /// One per step: null until the step is done or skipped.
  final List<PacingOutcome?> outcomes;

  PacingState copyWith({
    PacingPhase? phase,
    int? index,
    int? phaseStartMs,
    PacingPhase? Function()? pausedFrom,
    int? pausedElapsedMs,
    int? lastTapMs,
    int? stepStartMs,
    List<PacingOutcome?>? outcomes,
  }) =>
      PacingState(
        phase: phase ?? this.phase,
        index: index ?? this.index,
        phaseStartMs: phaseStartMs ?? this.phaseStartMs,
        pausedFrom: pausedFrom != null ? pausedFrom() : this.pausedFrom,
        pausedElapsedMs: pausedElapsedMs ?? this.pausedElapsedMs,
        lastTapMs: lastTapMs ?? this.lastTapMs,
        stepStartMs: stepStartMs ?? this.stepStartMs,
        outcomes: outcomes ?? this.outcomes,
      );
}

const Set<PacingTap> _guardedTaps = {
  PacingTap.start,
  PacingTap.pause,
  PacingTap.back,
  PacingTap.restart,
};

bool isTimedStep(PacingStep step) =>
    step.kind != SessionItemKind.reps &&
    step.durationS != null &&
    step.durationS! > 0;

int? _phaseLengthMs(PacingPhase phase, PacingStep step, PacingConfig config) {
  if (phase == PacingPhase.leadIn) return config.leadInS * 1000;
  if (phase == PacingPhase.switching) return config.switchS * 1000;
  if (phase == PacingPhase.running && isTimedStep(step)) {
    return step.durationS! * 1000;
  }
  return null;
}

bool _isOtherSide(List<PacingStep> steps, int index) {
  if (index < 1) return false;
  final prev = steps[index - 1];
  final step = steps[index];
  return prev.itemId == step.itemId && prev.side != step.side;
}

/// Whether the movement before the step, past any rest, was the same item.
bool isRepeatStep(List<PacingStep> steps, int index) {
  var i = index - 1;
  while (i >= 0 && steps[i].kind == SessionItemKind.rest) {
    i--;
  }
  return i >= 0 && steps[i].itemId == steps[index].itemId;
}

enum _Cause { ended, movedOn, back, begin }

PacingPhase _entryPhase(
  List<PacingStep> steps,
  int index,
  _Cause cause,
  PacingConfig config,
) {
  if (index >= steps.length) return PacingPhase.done;
  final step = steps[index];
  if (step.kind == SessionItemKind.rest || !isTimedStep(step)) {
    return PacingPhase.running;
  }
  if (cause == _Cause.ended || cause == _Cause.movedOn) {
    if (_isOtherSide(steps, index)) {
      return config.switchS > 0 ? PacingPhase.switching : PacingPhase.running;
    }
    if (isRepeatStep(steps, index)) {
      final rested = cause == _Cause.ended &&
          steps[index - 1].kind == SessionItemKind.rest;
      return rested || config.leadInS <= 0
          ? PacingPhase.running
          : PacingPhase.leadIn;
    }
  }
  if (cause != _Cause.begin && config.waitBetweenSteps) {
    return PacingPhase.waiting;
  }
  return config.leadInS > 0 ? PacingPhase.leadIn : PacingPhase.running;
}

PacingState _enter(
  PacingState state,
  List<PacingStep> steps,
  int index,
  _Cause cause,
  int atMs,
  PacingConfig config,
) =>
    state.copyWith(
      index: index,
      phase: _entryPhase(steps, index, cause, config),
      phaseStartMs: atMs,
      stepStartMs: index == state.index ? state.stepStartMs : atMs,
      pausedFrom: () => null,
      pausedElapsedMs: 0,
    );

PacingState _withOutcome(PacingState state, int index, PacingOutcome? outcome) {
  final outcomes = List<PacingOutcome?>.of(state.outcomes);
  outcomes[index] = outcome;
  return state.copyWith(outcomes: outcomes);
}

PacingState startPacing(
  List<PacingStep> steps,
  int nowMs,
  PacingConfig config,
) {
  final empty = PacingState(
    phase: PacingPhase.done,
    index: 0,
    phaseStartMs: nowMs,
    pausedFrom: null,
    pausedElapsedMs: 0,
    lastTapMs: null,
    stepStartMs: nowMs,
    outcomes: List<PacingOutcome?>.filled(steps.length, null),
  );
  return _enter(empty, steps, 0, _Cause.ended, nowMs, config);
}

/// ms the current step's own clock has run (0 outside running / paused-running).
int runElapsedMs(PacingState state, int nowMs) {
  if (state.phase == PacingPhase.running) {
    return nowMs - state.phaseStartMs < 0 ? 0 : nowMs - state.phaseStartMs;
  }
  if (state.phase == PacingPhase.paused &&
      state.pausedFrom == PacingPhase.running) {
    return state.pausedElapsedMs;
  }
  return 0;
}

/// Whole seconds left on the counting phase (lead_in, switching, a timed
/// running step, or the phase a pause froze), else null.
int? pacingRemainingS(
  PacingState state,
  List<PacingStep> steps,
  int nowMs,
  PacingConfig config,
) {
  if (state.index >= steps.length) return null;
  final phase =
      state.phase == PacingPhase.paused ? state.pausedFrom : state.phase;
  if (phase == null) return null;
  final length = _phaseLengthMs(phase, steps[state.index], config);
  if (length == null) return null;
  final raw = state.phase == PacingPhase.paused
      ? state.pausedElapsedMs
      : nowMs - state.phaseStartMs;
  final elapsed = raw < 0 ? 0 : raw;
  final left = ((length - elapsed) / 1000).ceil();
  return left < 0 ? 0 : left;
}

/// Advance every phase whose boundary is at or before nowMs.
PacingState tickPacing(
  PacingState state,
  List<PacingStep> steps,
  int nowMs,
  PacingConfig config,
) {
  var s = state;
  for (var guard = 0; guard <= steps.length * 3 + 1; guard++) {
    if (s.phase == PacingPhase.done ||
        s.phase == PacingPhase.paused ||
        s.phase == PacingPhase.waiting) {
      return s;
    }
    final step = steps[s.index];
    final length = _phaseLengthMs(s.phase, step, config);
    if (length == null) return s;
    final endMs = s.phaseStartMs + length;
    if (nowMs < endMs) return s;
    if (s.phase == PacingPhase.running) {
      s = _withOutcome(
          s, s.index, PacingOutcome(PacingStatus.completed, step.durationS));
      s = _enter(s, steps, s.index + 1, _Cause.ended, endMs, config);
    } else {
      s = s.copyWith(phase: PacingPhase.running, phaseStartMs: endMs);
    }
  }
  return s;
}

PacingState _finishStep(
  PacingState state,
  List<PacingStep> steps,
  PacingStatus status,
  int nowMs,
  PacingConfig config,
) {
  final step = steps[state.index];
  final timed = isTimedStep(step);
  final actualS = timed ? (runElapsedMs(state, nowMs) / 1000).round() : null;
  final clockRan = state.phase == PacingPhase.running ||
      (state.phase == PacingPhase.paused &&
          state.pausedFrom == PacingPhase.running);
  final recorded = timed && !clockRan ? PacingStatus.skipped : status;
  final s = _withOutcome(state, state.index, PacingOutcome(recorded, actualS));
  return _enter(s, steps, state.index + 1, _Cause.movedOn, nowMs, config);
}

/// Apply a user tap. Ticks to nowMs first so a tap lands on the phase the user
/// actually sees. A tap the double-tap guard swallows, or one the phase does
/// not take, returns the ticked state unchanged.
PacingState tapPacing(
  PacingState state,
  List<PacingStep> steps,
  PacingTap tap,
  int nowMs,
  PacingConfig config,
) {
  final s = tickPacing(state, steps, nowMs, config);
  if (s.phase == PacingPhase.done) return s;
  if (_guardedTaps.contains(tap) &&
      s.lastTapMs != null &&
      nowMs - s.lastTapMs! < config.doubleTapMs) {
    return s;
  }
  if (tap == PacingTap.skip &&
      s.lastTapMs != null &&
      nowMs - s.lastTapMs! < config.skipDoubleTapMs) {
    return s;
  }
  if (tap == PacingTap.done && nowMs - s.stepStartMs < config.doubleTapMs) {
    return s;
  }
  final tapped = s.copyWith(lastTapMs: nowMs);
  switch (tap) {
    case PacingTap.start:
      if (s.phase != PacingPhase.waiting) return s;
      return _enter(tapped, steps, s.index, _Cause.begin, nowMs, config);
    case PacingTap.pause:
      if (s.phase == PacingPhase.paused) {
        return tapped.copyWith(
          phase: s.pausedFrom,
          phaseStartMs: nowMs - s.pausedElapsedMs,
          pausedFrom: () => null,
          pausedElapsedMs: 0,
        );
      }
      if (s.phase == PacingPhase.waiting) return s;
      if (s.phase == PacingPhase.running && !isTimedStep(steps[s.index])) {
        return s;
      }
      final elapsed = nowMs - s.phaseStartMs;
      return tapped.copyWith(
        phase: PacingPhase.paused,
        pausedFrom: () => s.phase,
        pausedElapsedMs: elapsed < 0 ? 0 : elapsed,
      );
    case PacingTap.done:
      return _finishStep(tapped, steps, PacingStatus.completed, nowMs, config);
    case PacingTap.skip:
      return _finishStep(tapped, steps, PacingStatus.skipped, nowMs, config);
    case PacingTap.restart:
      return _enter(tapped, steps, s.index, _Cause.begin, nowMs, config);
    case PacingTap.back:
      if (s.index == 0 ||
          runElapsedMs(s, nowMs) >= config.backRestartThresholdMs) {
        return _enter(tapped, steps, s.index, _Cause.begin, nowMs, config);
      }
      final prev = _withOutcome(tapped, s.index - 1, null);
      return _enter(prev, steps, s.index - 1, _Cause.back, nowMs, config);
  }
}
