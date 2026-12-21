import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../l10n/gen/app_localizations.dart';

/// Marks a logged food whose amounts are a guess (`food_log.is_estimate`).
class FoodEstimateBadge extends StatelessWidget {
  const FoodEstimateBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        label: l10n.nutritionEstimateHint,
        excludeSemantics: true,
        child: StatusPill(
          label: l10n.nutritionEstimate,
          foreground: colors.onSurfaceVariant,
          outline: colors.outline,
          size: StatusPillSize.compact,
        ),
      ),
    );
  }
}
