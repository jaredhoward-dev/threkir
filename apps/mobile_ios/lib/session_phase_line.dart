/// Which repeat of a movement the session player says is on, and what a screen
/// reader hears when the phase changes. The rules are web's, in
/// `components/session_phase_line.ts`.
library;

import 'l10n/gen/app_localizations.dart';
import 'l10n/list_format.dart';
import 'session_pacing.dart';
import 'session_steps.dart';

/// "Repeat 2 of 3" for a movement done more than once, else ''. A rest between
/// two repeats says "Then Repeat 2 of 3", the one coming: that is what somebody
/// resting gets ready for, and the one just done is over (decisions § 3375).
String sessionRepeatLine(
    AppLocalizations l10n, SessionStep step, SessionStep? next) {
  if (step.repeatCount <= 1) return '';
  String line(SessionStep s) => l10n.sessionRunRepeat(s.repeat, s.repeatCount);
  return step.kind == SessionItemKind.rest && next != null
      ? l10n.sessionRunThen(line(next))
      : line(step);
}

/// Said once per change. The countdowns before a step are always said. Inside a
/// movement with repeats nothing asks for a tap and focus never moves, so each
/// hold and rest is said too, with its repeat.
String sessionPhaseStatus(AppLocalizations l10n, SessionStep step,
    SessionStep? next, PacingPhase phase) {
  final word = switch (phase) {
    PacingPhase.leadIn => l10n.sessionRunGetReady,
    PacingPhase.switching => l10n.sessionRunSwitchSides,
    PacingPhase.running when step.repeatCount > 1 => switch (step.kind) {
        SessionItemKind.rest => l10n.sessionRest,
        SessionItemKind.hold => l10n.sessionRunHold,
        _ => l10n.sessionRunGo,
      },
    _ => null,
  };
  if (word == null) return '';
  final repeat = sessionRepeatLine(l10n, step, next);
  return formatList(l10n, [word, if (repeat.isNotEmpty) repeat],
      kind: ListKind.plain);
}
