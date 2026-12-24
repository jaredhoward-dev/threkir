/// The changes a follow-along session makes the runner act on, and the
/// vibration each one plays. Mobile only: the web player has no cues.
///
/// This is the one place the four are decided. Everything is keyed on the
/// pacing phase and the step's kind, never on where a step sits in the plan,
/// so a rest or a switch between repeats of one movement cues like any other.
library;

import 'session_pacing.dart';
import 'session_steps.dart';
import 'step_haptics.dart';

enum SessionChange {
  /// Work begins: a hold or flow's clock starts, or a reps step comes up. Also
  /// a rest that ran out into a wait for Start: with the voice off nothing
  /// else says the rest is over.
  start(RunHapticPattern.stepWork),

  /// Work stops: a rest begins, or the movement ended and the next one is
  /// waiting for Start or counting down.
  rest(RunHapticPattern.stepEase),

  /// The other side of the same movement is next.
  switchSides(RunHapticPattern.switchSides),

  /// The last step ended.
  done(RunHapticPattern.workoutComplete);

  const SessionChange(this.haptic);

  final RunHapticPattern haptic;
}

/// Where the player is. A pause is not a change, so [phase] is the phase a
/// pause froze, never [PacingPhase.paused].
typedef SessionMoment = ({int index, PacingPhase phase});

/// What changed between two moments, or null when there is nothing to act on
/// (a lead-in or a wait on the step already on screen, a resume).
SessionChange? sessionChange(
  List<PacingStep> steps,
  SessionMoment? before,
  SessionMoment now,
) {
  if (before == now) return null;
  switch (now.phase) {
    case PacingPhase.done:
      return SessionChange.done;
    case PacingPhase.switching:
      return SessionChange.switchSides;
    case PacingPhase.running:
      if (steps[now.index].kind == SessionItemKind.rest) {
        return SessionChange.rest;
      }
      // A reps step has no switching pause, so its other side is the switch.
      return before != null &&
              before.index == now.index - 1 &&
              _isOtherSide(steps[before.index], steps[now.index])
          ? SessionChange.switchSides
          : SessionChange.start;
    case PacingPhase.waiting:
    case PacingPhase.leadIn:
      if (before == null ||
          before.index >= now.index ||
          before.phase != PacingPhase.running) {
        return null;
      }
      if (steps[before.index].kind != SessionItemKind.rest) {
        return SessionChange.rest;
      }
      return now.phase == PacingPhase.waiting ? SessionChange.start : null;
    case PacingPhase.paused:
      return null;
  }
}

bool _isOtherSide(PacingStep a, PacingStep b) =>
    a.itemId == b.itemId && a.side != b.side;
