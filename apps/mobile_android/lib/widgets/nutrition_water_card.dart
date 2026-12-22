import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppIconSize, AppSpace, ListCard;

import '../hydration.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';

/// The day's water in one row: the amount, then one glass less or more.
class NutritionWaterCard extends StatelessWidget {
  /// Null until the day's count is known.
  final int? consumedMl;

  /// 0 when there is no target.
  final int targetMl;

  final bool loadFailed;

  /// A change waits on the phone for a connection.
  final bool savedOnPhone;

  final VoidCallback onAdd;
  final VoidCallback onRemove;
  final VoidCallback onRetry;

  const NutritionWaterCard({
    super.key,
    required this.consumedMl,
    required this.targetMl,
    this.loadFailed = false,
    this.savedOnPhone = false,
    required this.onAdd,
    required this.onRemove,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final known = consumedMl;
    final budget = hydrationBudget(known ?? 0, targetMl);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: MergeSemantics(
                  child: Wrap(
                    key: const Key('nutritionWaterHeader'),
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpace.sm,
                    children: [
                      Text(l10n.nutritionWater,
                          style: theme.textTheme.titleSmall),
                      if (known != null)
                        Text(
                          budget.targetMl > 0
                              ? l10n.nutritionWaterAmount(_litres(known, tag),
                                  _litres(budget.targetMl, tag))
                              : '${_litres(known, tag)} L',
                          style: theme.textTheme.bodyMedium,
                        ),
                      if (known != null && budget.reached)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check,
                                size: AppIconSize.standard,
                                color: theme.colorScheme.primary),
                            const SizedBox(width: AppSpace.xs),
                            Flexible(
                              child: Text(l10n.nutritionWaterGoalReached,
                                  style: muted),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.remove),
                tooltip: l10n.nutritionWaterRemove,
                onPressed: (known ?? 0) <= 0 ? null : onRemove,
              ),
              // Live even when the count is unknown: a glass drunk with no
              // signal is kept.
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: l10n.nutritionWaterAdd,
                onPressed: onAdd,
              ),
            ],
          ),
          if (loadFailed)
            Wrap(
              key: const Key('nutritionWaterLoadFailed'),
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpace.sm,
              children: [
                Text(l10n.nutritionWaterLoadFailed),
                TextButton(
                  onPressed: onRetry,
                  child: Text(l10n.errorStateRetry),
                ),
              ],
            ),
          if (savedOnPhone)
            Text(
              l10n.commonSavedOnPhone,
              key: const Key('nutritionWaterWaiting'),
              style: muted,
            ),
        ],
      ),
    );
  }

  /// 2450 -> "2.45", 2000 -> "2".
  String _litres(int ml, String tag) =>
      formatFixed(ml / 1000, 2, tag).replaceAll(RegExp(r'[.,]?0+$'), '');
}
