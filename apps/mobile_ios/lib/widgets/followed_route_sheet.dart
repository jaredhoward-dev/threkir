import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show SheetScaffold;

import '../l10n/gen/app_localizations.dart';

enum FollowedRouteAction { change, stop }

/// What can be done about the followed route while the run records: switch its
/// turn cues, follow another route, or none. Opened from the "to go" chip.
/// [turnCues] is null when spoken cues are off altogether, and the switch is
/// not shown. Resolves the action picked, null on dismiss.
Future<FollowedRouteAction?> showFollowedRouteSheet(
  BuildContext context, {
  required String routeName,
  required bool? turnCues,
  required ValueChanged<bool> onTurnCues,
}) {
  var cues = turnCues;
  return showModalBottomSheet<FollowedRouteAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final l10n = AppLocalizations.of(ctx);
      return SheetScaffold(
        padding: EdgeInsets.zero,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Text(
                routeName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (cues != null)
              StatefulBuilder(
                builder: (ctx, setState) => SwitchListTile(
                  key: const ValueKey('followed-route-turn-cues'),
                  secondary: const Icon(Icons.record_voice_over_outlined),
                  title: Text(l10n.prefTurnByTurnCues),
                  value: cues!,
                  onChanged: (on) {
                    setState(() => cues = on);
                    onTurnCues(on);
                  },
                ),
              ),
            ListTile(
              key: const ValueKey('followed-route-change'),
              leading: const Icon(Icons.route),
              title: Text(l10n.runChangeRoute),
              onTap: () => Navigator.of(ctx).pop(FollowedRouteAction.change),
            ),
            ListTile(
              key: const ValueKey('followed-route-stop'),
              leading: const Icon(Icons.close),
              title: Text(l10n.runStopFollowingRoute),
              onTap: () => Navigator.of(ctx).pop(FollowedRouteAction.stop),
            ),
          ],
        ),
      );
    },
  );
}
