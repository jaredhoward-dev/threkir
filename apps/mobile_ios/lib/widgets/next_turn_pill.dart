import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;

import '../audio_cues.dart' show offRouteUtterance, turnUtterance;
import '../l10n/gen/app_localizations.dart';
import '../preferences.dart' show UnitFormat;
import '../route_voice.dart' show wayBackSide;
import '../turn_cues.dart' show TurnDirection;
import '../turn_guide.dart' show UpcomingTurn, kAtTurnM;

/// The next turn while following a route, at the top left of the recording
/// map: an arrow and the distance counting down, and a smaller arrow when
/// another turn is close behind (issue #1636 § 4, option B). Off the route it
/// is the way back, in the warning colour.
///
/// [turn] is the [TurnGuide] state the voice speaks from, so the two cannot
/// disagree, and it is drawn whether or not cues are spoken. A screen reader
/// finds the cue's own sentence here; nothing is announced, because the voice
/// cue already says it.
class NextTurnPill extends StatelessWidget {
  const NextTurnPill({
    super.key,
    required this.turn,
    required this.progress,
    required this.unit,
    this.quietOffRoute = false,
  });

  /// The room the pill takes at the reader's text size, its margin included.
  static double heightOf(BuildContext context) {
    final text = _lineOf(context, '0', MediaQuery.textScalerOf(context)).height;
    return _pillPadding * 2 + math.max(_arrowSize, text) + _pillGap;
  }

  /// The width a next turn with another close behind needs, its distance at
  /// [_leastTextScale] or the reader's text size when that is smaller.
  static double widthOf(BuildContext context) {
    final text = _lineOf(
        context,
        UnitFormat.shortDistance(8880, DistanceUnit.km),
        MediaQuery.textScalerOf(context)
            .clamp(maxScaleFactor: _leastTextScale));
    return _pillGap +
        _pillSide * 2 +
        _arrowSize +
        _arrowGap +
        text.width +
        _thenGap * 2 +
        1 +
        _thenSize;
  }

  static const _leastTextScale = 1.3;

  static Size _lineOf(BuildContext context, String text, TextScaler scaler) {
    final theme = Theme.of(context).textTheme;
    // As the text is drawn: over the body style a Material surface gives it.
    final line = TextPainter(
      text: TextSpan(
          text: text,
          style: (theme.bodyMedium ?? const TextStyle())
              .merge(theme.titleMedium)
              .copyWith(fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final size = line.size;
    line.dispose();
    return size;
  }

  final UpcomingTurn? turn;
  final RouteProgress? progress;
  final DistanceUnit unit;

  /// A park course is being timed and gives its own off-course warning.
  final bool quietOffRoute;

  @override
  Widget build(BuildContext context) {
    try {
      final progress = this.progress;
      if (progress == null) return const SizedBox.shrink();
      return switch (progress.state) {
        RouteState.offRoute when !quietOffRoute => _wayBack(context, progress),
        RouteState.following || RouteState.complete => _nextTurn(context),
        _ => const SizedBox.shrink(),
      };
    } catch (e) {
      debugPrint('next turn pill failed: $e');
      return const SizedBox.shrink();
    }
  }

  Widget _nextTurn(BuildContext context) {
    final turn = this.turn;
    if (turn == null) return const SizedBox.shrink();
    final icon = _icon(turn.direction);
    final words = turnUtterance(
      turn.direction,
      distanceM: turn.distanceM <= kAtTurnM ? null : turn.distanceM,
      then: turn.then,
      unit: unit,
    );
    if (icon == null || words == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return _Pill(
      key: const ValueKey('next-turn-pill'),
      fill: scheme.secondary,
      ink: scheme.onSecondary,
      arrow: Icon(icon, key: const ValueKey('next-turn-arrow')),
      text: turnPillDistance(turn.distanceM, unit),
      then: _icon(turn.then),
      semanticsLabel: words,
    );
  }

  Widget _wayBack(BuildContext context, RouteProgress progress) {
    final semantic = AppSemanticColors.of(context);
    final turnDeg = progress.back?.turnDeg;
    // On the way back to a missed turn the voice names that turn as well.
    final missed = turn;
    final offRoute =
        offRouteUtterance(progress.offRouteM, wayBackSide(turnDeg), unit);
    final then = missed == null
        ? null
        : turnUtterance(
            missed.direction,
            distanceM: missed.distanceM <= kAtTurnM ? null : missed.distanceM,
            then: missed.then,
            unit: unit,
          );
    return _Pill(
      key: const ValueKey('next-turn-pill-off-route'),
      fill: semantic.danger,
      ink: semantic.onDanger,
      arrow: turnDeg == null || !turnDeg.isFinite
          ? const Icon(Icons.wrong_location)
          : Transform.rotate(
              key: const ValueKey('next-turn-way-back'),
              angle: turnDeg * math.pi / 180,
              child: const Icon(Icons.arrow_upward),
            ),
      text: AppLocalizations.of(context).runNextTurnBack(
          UnitFormat.shortDistance(progress.offRouteM, unit)),
      then: _icon(missed?.direction),
      semanticsLabel: then == null ? offRoute : '$offRoute $then',
    );
  }
}

/// Whole tens of yards or metres, as the voice says them, so the pill and the
/// cue name one number.
String turnPillDistance(double metres, DistanceUnit unit) {
  final perMetre = unit == DistanceUnit.mi ? 1.09361 : 1.0;
  final tens = math.max(10, (metres * perMetre / 10).round() * 10);
  return UnitFormat.shortDistance(
      tens < (unit == DistanceUnit.mi ? 1760 : 1000) ? tens / perMetre : metres,
      unit);
}

IconData? _icon(TurnDirection? direction) => switch (direction) {
      TurnDirection.left => Icons.turn_left,
      TurnDirection.right => Icons.turn_right,
      TurnDirection.slightLeft => Icons.turn_slight_left,
      TurnDirection.slightRight => Icons.turn_slight_right,
      TurnDirection.uturn => Icons.u_turn_left,
      TurnDirection.straight || null => null,
    };

const double _pillPadding = 8;
const double _pillGap = 4;
const double _arrowSize = 28;
const double _pillSide = 14;
const double _arrowGap = 8;
const double _thenGap = 8;
const double _thenSize = 20;

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.fill,
    required this.ink,
    required this.arrow,
    required this.text,
    required this.then,
    required this.semanticsLabel,
  });

  final Color fill;
  final Color ink;
  final Widget arrow;
  final String text;
  final IconData? then;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final then = this.then;
    return Semantics(
      container: true,
      label: semanticsLabel,
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsetsDirectional.only(
            end: _pillGap, bottom: _pillGap),
        padding: const EdgeInsets.symmetric(
            horizontal: _pillSide, vertical: _pillPadding),
        decoration: ShapeDecoration(
          color: fill,
          shape: const StadiumBorder(),
          shadows: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
        ),
        child: IconTheme.merge(
          data: IconThemeData(color: ink, size: _arrowSize),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              arrow,
              const SizedBox(width: _arrowGap),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    text,
                    key: const ValueKey('next-turn-distance'),
                    maxLines: 1,
                    softWrap: false,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              if (then != null) ...[
                Container(
                  width: 1,
                  height: 24,
                  margin: const EdgeInsets.symmetric(horizontal: _thenGap),
                  color: ink.withValues(alpha: 0.5),
                ),
                Icon(then, key: const ValueKey('next-turn-then'),
                    size: _thenSize),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
