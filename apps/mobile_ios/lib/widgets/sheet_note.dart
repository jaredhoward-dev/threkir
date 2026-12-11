import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppInsets, AppSpace;

/// One note at the top of a map page's sheet: an icon, a line, an optional
/// second line and an optional action under them. A refused location, a
/// failed read or an empty view is said here, never as a toast over the map.
class SheetNote extends StatelessWidget {
  const SheetNote({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppInsets.gutter, AppSpace.xs, AppInsets.gutter, AppSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xxs),
            child: Icon(icon, color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyLarge),
                if (body case final b?)
                  Text(b,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                if (action case final a?)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xs),
                    child: Align(alignment: AlignmentDirectional.centerStart, child: a),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
