import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A [ChoiceChip] that never cuts its label: where the words are wider than
/// the screen, at large text or in a long language, they go onto more lines.
///
/// Material measures a chip's label at the whole width and then lays it out in
/// what the checkmark and the padding leave, with the first height as the
/// ceiling, so a label that only overflows after that fades out even with
/// wrapping on. Here the slot and the padding are part of the label, which
/// leaves the chip nothing to take off. On one line at ordinary text the chip
/// has the size Material gives it (decisions § 3513).
///
/// [leading] holds the slot before the label whether or not the chip is
/// selected. Without it a [checkmark] opens the slot while selected.
///
/// A function and not a widget, so what the tree holds under [key] is the
/// [ChoiceChip] itself.
ChoiceChip wrappingChoiceChip({
  Key? key,
  required String label,
  required bool selected,
  required ValueChanged<bool>? onSelected,
  Widget? leading,
  bool checkmark = true,
}) =>
    ChoiceChip(
      key: key,
      padding: EdgeInsets.zero,
      labelPadding: EdgeInsets.zero,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      selected: selected,
      onSelected: onSelected,
      label: _ChipLabel(
        label: label,
        selected: selected,
        enabled: onSelected != null,
        leading: leading,
        checkmark: checkmark,
      ),
    );

/// The check a selected chip draws, in the theme's contrast-tested colour. An
/// [Icon], so a slot that held another glyph swaps to it with no cross-fade.
Icon chipCheck(BuildContext context, {double size = 18}) => Icon(
      Icons.check,
      size: size,
      color: Theme.of(context).chipTheme.checkmarkColor,
    );

class _ChipLabel extends StatelessWidget {
  const _ChipLabel({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.leading,
    required this.checkmark,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final Widget? leading;
  final bool checkmark;

  static const double _edge = 8;

  /// Material's slot is as wide as the label is tall. Past this it would take
  /// the room the words need and hold the same 18 dp glyph.
  static const double _maxSlot = 24;

  @override
  Widget build(BuildContext context) {
    // 16 is the size Material draws its own check at ordinary text.
    final leading = this.leading ??
        (selected && checkmark ? chipCheck(context, size: 16) : null);
    final style = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final scheme = Theme.of(context).colorScheme;
    // Material's own rule: 8 dp each side of the label, down to 4 at 2x.
    final grown = (scaler.scale(14) / 14 - 1).clamp(0.0, 1.0);
    final gap = 8 - 4 * grown;

    final line = TextPainter(
      text: TextSpan(text: label, style: style),
      textScaler: scaler,
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final slot = math.min(line.height, _maxSlot);
    line.dispose();

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        leading == null ? _edge + gap : _edge,
        _edge,
        _edge + gap,
        _edge,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            SizedBox.square(
              dimension: slot,
              child: IconTheme.merge(
                data: IconThemeData(
                  size: 18,
                  color: !enabled
                      ? scheme.onSurface
                      : selected
                          ? scheme.onSecondaryContainer
                          : scheme.primary,
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  switchInCurve: Curves.fastOutSlowIn,
                  child: leading,
                ),
              ),
            ),
            SizedBox(width: gap),
          ],
          Flexible(
            // The chip's own default is one unwrapped line.
            child: DefaultTextStyle(style: style, child: Text(label)),
          ),
        ],
      ),
    );
  }
}
