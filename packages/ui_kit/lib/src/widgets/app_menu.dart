import 'package:flutter/material.dart';

import '../theme/app_theme.dart' show AppSemanticColors;
import 'toolbar_actions.dart';

/// Whether [actions] read better as a labelled button than behind a ⋮: a
/// single one, neither destructive nor kept to the menu on purpose. A menu
/// with one row is a tap spent to learn what the one choice is; from two the
/// ⋮ holds them, on every tab as on Today (decisions § 2910). A destructive
/// action is never a visible button, where a mis-tap has no confirmation
/// step before the dialog.
bool fitsAsLabelledButtons(List<AppBarAction> actions) =>
    actions.isNotEmpty &&
    actions.length == 1 &&
    actions.every((a) => !a.destructive && !a.menuOnly);

/// [actions] in the order a menu shows them: everything else first, in the
/// order given, then the destructive ones.
List<AppBarAction> appMenuOrder(List<AppBarAction> actions) => [
      ...actions.where((a) => !a.destructive),
      ...actions.where((a) => a.destructive),
    ];

/// One row of an [AppMenuButton]'s menu: the action's icon on a tinted tile,
/// its label, and a line saying what it does. A destructive row is drawn in
/// the danger colour.
class AppMenuRow extends StatelessWidget {
  const AppMenuRow({
    super.key,
    required this.icon,
    required this.label,
    this.description,
    this.destructive = false,
    this.iconColor,
  });

  final Widget icon;
  final String label;
  final String? description;
  final bool destructive;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final danger =
        theme.extension<AppSemanticColors>()?.danger ?? scheme.error;
    final accent = destructive ? danger : (iconColor ?? scheme.primary);
    final description = this.description;
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(12),
          ),
          child: IconTheme.merge(
            data: IconThemeData(color: accent, size: 22),
            child: icon,
          ),
        ),
        const SizedBox(width: 14),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: destructive ? danger : null),
              ),
              if (description != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    description,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The menu entries for [actions], already in [appMenuOrder]: a value is an
/// index into that list, and a divider sets the destructive rows apart.
List<PopupMenuEntry<int>> appMenuEntries(List<AppBarAction> ordered) => [
      for (var i = 0; i < ordered.length; i++) ...[
        if (ordered[i].destructive && i > 0 && !ordered[i - 1].destructive)
          const PopupMenuDivider(),
        PopupMenuItem<int>(
          key: ordered[i].key,
          value: i,
          enabled: ordered[i].onPressed != null,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: AppMenuRow(
            icon: ordered[i].icon,
            label: ordered[i].label,
            description: ordered[i].description,
            destructive: ordered[i].destructive,
            iconColor: ordered[i].iconColor,
          ),
        ),
      ],
    ];

/// The one overflow menu every screen uses: a ⋮ (or [icon]) that opens
/// [AppMenuRow]s under it and stays highlighted while they are open, so the
/// reader can see which button the menu belongs to.
///
/// Built from [actions], or from [read] when the entries must be read again
/// as the menu opens and as one is picked (a hub calls the newest closures a
/// tab body has published).
class AppMenuButton extends StatefulWidget {
  const AppMenuButton({
    super.key,
    this.actions = const [],
    this.read,
    this.tooltip,
    this.icon,
    this.enabled = true,
  });

  final List<AppBarAction> actions;
  final List<AppBarAction> Function()? read;

  /// Defaults to Material's localized "Show menu".
  final String? tooltip;

  /// Defaults to the ⋮.
  final Widget? icon;

  final bool enabled;

  @override
  State<AppMenuButton> createState() => _AppMenuButtonState();
}

class _AppMenuButtonState extends State<AppMenuButton> {
  bool _open = false;

  List<AppBarAction> _ordered() =>
      appMenuOrder(widget.read?.call() ?? widget.actions);

  void _setOpen(bool open) {
    if (mounted && _open != open) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      expanded: _open,
      child: PopupMenuButton<int>(
        icon: widget.icon ?? const Icon(Icons.more_vert),
        tooltip: widget.tooltip ??
            MaterialLocalizations.of(context).showMenuTooltip,
        enabled: widget.enabled,
        style: _open
            ? IconButton.styleFrom(
                backgroundColor: scheme.primary.withValues(alpha: 0.16),
                foregroundColor: scheme.primary,
                side: BorderSide(color: scheme.primary, width: 2),
              )
            : null,
        onOpened: () => _setOpen(true),
        onCanceled: () => _setOpen(false),
        onSelected: (i) {
          _setOpen(false);
          final now = _ordered();
          if (i < now.length) now[i].onPressed?.call();
        },
        itemBuilder: (_) => appMenuEntries(_ordered()),
      ),
    );
  }
}

/// Whether [actions] can be [LabelledActionButtons] across [width]: they
/// pass [fitsAsLabelledButtons], the text is at most [maxTextScale], and each
/// label fits its button on one line. A row of buttons is height the content
/// below it no longer has: a label that wraps makes it taller still, and at a
/// large text size even one line of it pushed a 320 dp phone's list off the
/// screen, while a ⋮ costs no height at all. So past either limit the
/// actions go to the menu.
bool labelledButtonsFit(
  BuildContext context,
  List<AppBarAction> actions,
  double width,
) {
  if (!fitsAsLabelledButtons(actions)) return false;
  final scaler = MediaQuery.textScalerOf(context);
  if (scaler.scale(14) / 14 > LabelledActionButtons.maxTextScale) {
    return false;
  }
  final gaps = LabelledActionButtons.gap * (actions.length - 1);
  final each = (width - gaps) / actions.length - LabelledActionButtons.chrome;
  if (each <= 0) return false;
  final style = Theme.of(context).textTheme.labelLarge;
  final direction = Directionality.of(context);
  for (final a in actions) {
    final painter = TextPainter(
      text: TextSpan(text: a.label, style: style),
      textScaler: scaler,
      textDirection: direction,
      maxLines: 1,
    )..layout();
    final fits = painter.width <= each;
    painter.dispose();
    if (!fits) return false;
  }
  return true;
}

/// Actions as labelled buttons (icon and label) side by side,
/// sharing the width, where a page has the room: what
/// [labelledButtonsFit] keeps out of a menu.
class LabelledActionButtons extends StatelessWidget {
  const LabelledActionButtons({super.key, required this.actions});

  final List<AppBarAction> actions;

  /// The space between two buttons.
  static const double gap = 8;

  /// The largest text scale at which a page still spends a row on them.
  static const double maxTextScale = 1.5;

  /// What a button spends around its label: 12 dp of padding each side,
  /// the 18 dp icon, the 8 dp between icon and label, and the outline.
  static const double chrome = 12 + 12 + 18 + 8 + 4;

  @override
  Widget build(BuildContext context) {
    Widget button(AppBarAction a) => OutlinedButton.icon(
          key: a.key,
          onPressed: a.onPressed,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          icon: IconTheme.merge(
            data: IconThemeData(color: a.iconColor),
            child: a.icon,
          ),
          label: Text(a.label, textAlign: TextAlign.center),
        );
    return Row(
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(width: gap),
          if (actions.length == 1)
            Flexible(child: button(actions[i]))
          else
            Expanded(child: button(actions[i])),
        ],
      ],
    );
  }
}
