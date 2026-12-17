import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';

/// The route the run about to start will follow, named over the countdown with
/// a way to start without it (issue #1636 § 7). Taps on it are its own: the
/// screen behind it cancels the start wherever it is touched.
class CountdownRouteCard extends StatelessWidget {
  const CountdownRouteCard({
    super.key,
    required this.name,
    required this.onDrop,
  });

  final String name;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return GestureDetector(
      key: const ValueKey('countdown-route'),
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.runFollowingRoute(name),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              TextButton(
                key: const ValueKey('countdown-route-drop'),
                onPressed: onDrop,
                child: Text(
                  l10n.runCountdownDropRoute,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
