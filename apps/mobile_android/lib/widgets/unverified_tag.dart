import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show StatusPill, StatusPillSize;

import '../l10n/gen/app_localizations.dart';

/// The Unverified tag a runner's posted group run carries wherever it is
/// listed (issue #1623, decisions § 2982): nobody has checked who posts it,
/// and the reader should know that before they turn up. Web twin:
/// `UnverifiedTag.svelte`.
class UnverifiedTag extends StatelessWidget {
  const UnverifiedTag({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return StatusPill(
      label: AppLocalizations.of(context).groupRunUnverified,
      foreground: scheme.onSurfaceVariant,
      fill: scheme.surfaceContainerHighest,
      size: StatusPillSize.compact,
    );
  }
}
