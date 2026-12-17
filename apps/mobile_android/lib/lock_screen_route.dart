import 'package:core_models/core_models.dart'
    show DistanceUnit, RouteProgress, RouteState;
import 'package:flutter/foundation.dart';

import 'audio_cues.dart' show turnSentence;
import 'l10n/gen/app_localizations.dart';
import 'preferences.dart' show UnitFormat;
import 'turn_guide.dart' show UpcomingTurn, kAtTurnM;

/// The followed route as both lock screens show it: what is left and the next
/// turn, or how far off the route the runner is. Read off the same route model
/// and turn state as the chip, the pill and the voice, and worded here, so
/// neither native side formats anything.
@immutable
class LockScreenRoute {
  const LockScreenRoute({required this.text, required this.stage});

  /// "1.20 km to go · In 120 m, turn left".
  final String text;

  /// Changes when the runner must be told something new: off the route or
  /// back, another turn ahead, at the turn. A change is worth an update at
  /// once; a distance counting down waits for the next.
  final String stage;

  @override
  bool operator ==(Object other) =>
      other is LockScreenRoute && other.text == text && other.stage == stage;

  @override
  int get hashCode => Object.hash(text, stage);
}

/// [chip] is the top chip's line, which already knows a timed park course from
/// an ordinary route. Null with nothing to say.
LockScreenRoute? lockScreenRoute({
  required AppLocalizations l10n,
  required DistanceUnit unit,
  required RouteProgress? progress,
  required String? chip,
  UpcomingTurn? turn,
}) {
  final state = progress?.state;
  if (state == RouteState.complete && chip == null) {
    return LockScreenRoute(text: l10n.ttsRouteComplete, stage: 'complete');
  }
  if (progress != null && state == RouteState.offRoute) {
    return LockScreenRoute(
      text: l10n.runOffRoute(UnitFormat.shortDistance(progress.offRouteM, unit)),
      stage: 'offRoute',
    );
  }
  final atTurn = turn != null && turn.distanceM <= kAtTurnM;
  final next = turn == null
      ? null
      : turnSentence(
          l10n,
          turn.direction,
          distance:
              atTurn ? null : UnitFormat.shortDistance(turn.distanceM, unit),
          then: turn.then,
        );
  if (chip == null && next == null) return null;
  return LockScreenRoute(
    text: [?chip, ?next].join(' · '),
    stage: next == null
        ? '${state?.name}'
        : '${state?.name}/${turn!.positionM}/${turn.lap}/$atTurn',
  );
}
