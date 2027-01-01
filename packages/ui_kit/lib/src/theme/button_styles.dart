import 'package:flutter/material.dart';

import 'app_theme.dart';

/// The style of a button that names its own colour.
///
/// Material paints a held button's tint twice, as the highlight and as the
/// ripple, each at 10 % of the label's colour. That pulls the ground toward the
/// label, and coral or red type falls under 4.5:1 while the finger is down.
/// `styleFrom(foregroundColor:)` brings that tint along, so a coloured label
/// takes its style from here. `held_button_contrast_test.dart` measures it.
abstract final class AppButtonStyles {
  /// A text or outlined button whose label is [color].
  static ButtonStyle label(Color color) =>
      TextButton.styleFrom(foregroundColor: color)
          .copyWith(overlayColor: labelTint(color));

  /// A text or outlined button that destroys something.
  static ButtonStyle danger(BuildContext context) =>
      label(Theme.of(context).colorScheme.error);

  /// The filled form of [danger], for the one answer a screen leads with.
  static ButtonStyle dangerFill(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      backgroundColor: scheme.error,
      foregroundColor: scheme.onError,
    ).copyWith(overlayColor: fillTint);
  }

  /// Half as strong held as hovered, because the held tint is painted twice.
  static WidgetStateProperty<Color?> labelTint(Color color) =>
      _tint(color, held: 0.025, over: 0.05);

  /// A fill under white type darkens when held. Lightening it toward the type
  /// reads 3.49:1 on the primary.
  static final WidgetStateProperty<Color?> fillTint =
      _tint(AppTheme.night, held: 0.10, over: 0.08);

  static WidgetStateProperty<Color?> _tint(
    Color color, {
    required double held,
    required double over,
  }) =>
      WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return color.withValues(alpha: held);
        }
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused)) {
          return color.withValues(alpha: over);
        }
        return null;
      });
}
