import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppSpace, ListCard;

import '../l10n/gen/app_localizations.dart';

/// Today's way in to Waiting for you (issue #1684 P3.4, decisions § 3223). The
/// caller draws it only while something waits.
class WaitingForYouCard extends StatelessWidget {
  const WaitingForYouCard({super.key, required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      onTap: onTap,
      child: Row(
        children: [
          Icon(Icons.hourglass_empty, color: scheme.onSurfaceVariant),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.waitingCount(count),
                    style: theme.textTheme.titleSmall),
                Text(
                  l10n.waitingHomeHint,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}
