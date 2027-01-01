import 'l10n/gen/app_localizations.dart';
import 'session_outline.dart';
import 'session_steps.dart';

/// The display line for one expanded session step, web's `sessionStepLabel`:
/// the side word for a per-side item, then its reps, flow or hold seconds; a
/// rest the engine inserted has no name and reads as the localized "Rest".
/// `expandSessionSteps` only carries the side and kind; the wording belongs
/// here so the plan screen and the event page read the same.
String sessionStepLabel(AppLocalizations l10n, SessionStep s) {
  final name = switch (s.side) {
    SessionSide.left => l10n.sessionSideLeft(s.movementName),
    SessionSide.right => l10n.sessionSideRight(s.movementName),
    null => s.movementName.isEmpty && s.kind == SessionItemKind.rest
        ? l10n.sessionRest
        : s.movementName,
  };
  return switch (s.kind) {
    SessionItemKind.reps => l10n.sessionStepReps(name, s.reps ?? 0),
    SessionItemKind.flow => l10n.sessionStepFlow(name, s.durationS ?? 0),
    SessionItemKind.hold => l10n.sessionStepHold(name, s.durationS ?? 0),
    SessionItemKind.rest => l10n.sessionStepRest(name, s.durationS ?? 0),
  };
}

/// A movement's amount beside its name on the plan page, web's
/// `sessionAmount`: "30 s", "8 reps", "30 s each side"; empty while it has
/// none.
String sessionAmount(
  AppLocalizations l10n, {
  required SessionItemKind kind,
  required int? durationS,
  required int? reps,
  required bool perSide,
}) {
  final n = (kind == SessionItemKind.reps ? reps : durationS) ?? 0;
  if (n <= 0) return '';
  final amount = kind == SessionItemKind.reps
      ? l10n.sessionAmountReps(n)
      : l10n.sessionAmountSeconds(n);
  return perSide && kind != SessionItemKind.rest
      ? l10n.sessionAmountEachSide(amount)
      : amount;
}

/// A movement's repeats in words under its name on the plan page, web's
/// `sessionRepeatWords`: "3 times, 10 s rest · left then right each time".
/// Empty for a movement done once, whose amount already says everything, and
/// for a rest, which is never repeated.
String sessionRepeatWords(
  AppLocalizations l10n, {
  required SessionItemKind kind,
  required bool perSide,
  required int repeats,
  required int? restS,
  required SessionSideOrder sideOrder,
}) {
  if (kind == SessionItemKind.rest || repeats <= 1) return '';
  final rest = restS ?? 0;
  return [
    rest > 0
        ? l10n.sessionRepeatTimesRest(repeats, rest)
        : l10n.sessionRepeatTimes(repeats),
    if (perSide)
      sideOrder == SessionSideOrder.halfway
          ? l10n.sessionRepeatHalfway
          : l10n.sessionRepeatAlternate,
  ].join(' · ');
}

/// A block's line under its name, web's `sessionBlockMeta`: its rounds and
/// whichever rests it has.
String sessionBlockMeta(AppLocalizations l10n, SessionOutlineBlock block) => [
      l10n.sessionRoundCount(block.rounds),
      if (block.restBetweenS > 0) l10n.sessionMetaRest(block.restBetweenS),
      if (block.rounds > 1 && block.restBetweenRoundsS > 0)
        l10n.sessionMetaRoundRest(block.restBetweenRoundsS),
    ].join(' · ');
