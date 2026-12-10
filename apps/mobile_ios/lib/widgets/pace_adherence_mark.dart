import 'package:flutter/material.dart';
import 'package:run_recorder/run_recorder.dart' show PaceAdherence;
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;

import '../l10n/gen/app_localizations.dart';

/// A pace band told three ways, hue, glyph and a spoken status, so on, near
/// and off pace are never colour alone. [value] is the signed delta; null
/// reads as an em-dash with no spoken value.
class PaceAdherenceMark extends StatelessWidget {
  final PaceAdherence adherence;
  final String? value;
  final TextStyle? style;
  final WrapAlignment alignment;

  const PaceAdherenceMark({
    super.key,
    required this.adherence,
    required this.value,
    this.style,
    this.alignment = WrapAlignment.start,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final semantic = AppSemanticColors.ofTheme(theme);
    final (color, glyph, status) = switch (adherence) {
      PaceAdherence.onPace =>
        (semantic.success, Icons.check, l10n.workoutPaceOnPace),
      PaceAdherence.ahead =>
        (semantic.warning, Icons.keyboard_arrow_up, l10n.workoutPaceAhead),
      PaceAdherence.behind =>
        (semantic.warning, Icons.keyboard_arrow_down, l10n.workoutPaceBehind),
      PaceAdherence.wayAhead => (
          theme.colorScheme.error,
          Icons.keyboard_double_arrow_up,
          l10n.workoutPaceWayAhead,
        ),
      PaceAdherence.wayBehind => (
          theme.colorScheme.error,
          Icons.keyboard_double_arrow_down,
          l10n.workoutPaceWayBehind,
        ),
    };
    final textStyle = (style ?? theme.textTheme.labelSmall)?.copyWith(
      color: color,
      fontWeight: FontWeight.w700,
    );
    return Semantics(
      container: true,
      label: status,
      value: value,
      excludeSemantics: true,
      child: Wrap(
        spacing: 4,
        alignment: alignment,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // The glyph tracks the label's size, so it scales with the text.
          Icon(
            glyph,
            size: MediaQuery.textScalerOf(context)
                .scale((textStyle?.fontSize ?? 11) + 2),
            color: color,
          ),
          Text(value ?? '—', style: textStyle),
        ],
      ),
    );
  }
}
