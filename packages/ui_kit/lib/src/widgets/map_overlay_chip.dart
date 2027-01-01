import 'package:flutter/material.dart';

import '../theme/button_styles.dart';
import '../theme/spacing.dart';

/// A short status floating over a map or the recorder: "Loading GPS…", "GPS
/// unavailable", "1.2 km to the start line", "Phase 2 of 4 · settle".
///
/// Run detail and the recorder each drew these as a bare `Card` around a
/// `Padding`: the card's list margin and corner on something that is not a
/// list item, and a `Row` that ran off the map in a long translation at large
/// text (issue #1374). This is one raised stadium on the surface colour whose
/// label wraps to a second line rather than overflowing; the caller bounds it
/// (a `Positioned` with both edges, or a `Center` in a column), never a bare
/// `Positioned(right:)`, which would give it no width to wrap in.
class MapOverlayChip extends StatelessWidget {
  const MapOverlayChip(
      {super.key, required this.label, this.leading, this.action});

  /// Already localized.
  final String label;

  /// A small glyph or a spinner, about 14 dp.
  final Widget? leading;

  /// A short button after the label ("Re-match"); it brings its own target.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final leading = this.leading;
    return Material(
      color: theme.colorScheme.surface,
      elevation: 2,
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.smPlus,
          vertical: AppSpace.xs + 2,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              leading,
              const SizedBox(width: AppSpace.sm),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// A labelled button floating on a map: Near me, another map to open. It
/// goes in [MapFirstPage.controls], the stack at the map's end edge, where
/// map apps teach people to look for the locate control.
///
/// Raised on the surface colour so it reads over any tile without pulling
/// the eye the way a filled button would; a toggle ([selected] non-null)
/// that is on fills with the primary colour, swaps to [selectedIcon] and is
/// heard as on, so the state never rests on colour alone. The label stays,
/// because icon-only map actions proved undiscoverable (decisions § 1954),
/// and wraps to a second line rather than leaving the map. The target is
/// 48 dp high whatever the drawn height.
///
/// [compact] draws it about 36 dp high in smaller type, for a map that is
/// the whole page and stacks several of these over it (Routes → Explore,
/// decisions § 2611); the label and the 48 dp target stay.
class MapControlButton extends StatelessWidget {
  const MapControlButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.selected,
    this.selectedIcon,
    this.compact = false,
  });

  /// Already localized.
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// Null for a plain action; true or false for a toggle.
  final bool? selected;

  /// The glyph while [selected]; defaults to [icon].
  final IconData? selectedIcon;

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = selected ?? false;
    final button = ElevatedButton.icon(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: on ? scheme.primary : scheme.surface,
        foregroundColor: on ? scheme.onPrimary : scheme.onSurface,
        elevation: 2,
        shape: const StadiumBorder(),
        padding: EdgeInsets.symmetric(
            horizontal: compact ? AppSpace.sm : AppSpace.smPlus),
        minimumSize: compact ? const Size(0, 36) : null,
        textStyle: compact ? theme.textTheme.labelMedium : null,
        iconSize: compact ? 18 : null,
        tapTargetSize: MaterialTapTargetSize.padded,
      ).copyWith(overlayColor: on ? AppButtonStyles.fillTint : null),
      icon: Icon(on ? selectedIcon ?? icon : icon),
      label: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
    );
    if (selected == null) return button;
    return MergeSemantics(child: Semantics(toggled: on, child: button));
  }
}
