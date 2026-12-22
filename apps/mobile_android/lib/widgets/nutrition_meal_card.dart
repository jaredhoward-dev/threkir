import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../l10n/gen/app_localizations.dart';
import '../nutrition_totals.dart';
import 'food_estimate_badge.dart';

/// One meal of the diary day, drawn whether or not it has food.
///
/// [usual] shows only while the meal is empty, as one-tap buttons. The menu
/// acts on this meal's [entries] alone, and shares the last line with the
/// meal's macros so the header keeps its room at a large text size.
class NutritionMealCard extends StatelessWidget {
  const NutritionMealCard({
    super.key,
    required this.slot,
    required this.entries,
    required this.usual,
    required this.onAdd,
    required this.onAddUsual,
    required this.onOpenEntry,
    required this.onSeeDetail,
    required this.onSaveAsMeal,
    required this.onSaveAsRecipe,
  });

  final String slot;
  final List<FoodEntry> entries;
  final List<FoodEntry> usual;
  final VoidCallback onAdd;
  final ValueChanged<FoodEntry> onAddUsual;
  final ValueChanged<FoodEntry> onOpenEntry;
  final VoidCallback onSeeDetail;
  final VoidCallback onSaveAsMeal;
  final VoidCallback onSaveAsRecipe;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final meal = switch (slot) {
      'breakfast' => l10n.nutritionSlotBreakfast,
      'lunch' => l10n.nutritionSlotLunch,
      'dinner' => l10n.nutritionSlotDinner,
      _ => l10n.nutritionSlotSnack,
    };
    final totals = sumMacros(entries);
    final macros = [
      if (entries.any((e) => e.proteinG != null))
        '${l10n.nutritionProtein}\u00A0${totals.proteinG}\u00A0g',
      if (entries.any((e) => e.carbsG != null))
        '${l10n.nutritionCarbs}\u00A0${totals.carbsG}\u00A0g',
      if (entries.any((e) => e.fatG != null))
        '${l10n.nutritionFat}\u00A0${totals.fatG}\u00A0g',
    ].join(' · ');
    return ListCard.flush(
      margin: const EdgeInsets.only(bottom: AppInsets.itemGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.md, AppSpace.xs, AppSpace.xs, AppSpace.xs),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpace.sm,
                    children: [
                      Semantics(
                        container: true,
                        header: true,
                        child: Text(
                          meal,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (entries.any((e) => e.calories != null))
                        Text(
                          l10n.historyKcal(totals.calories),
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: muted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.xs),
                IconButton.filledTonal(
                  tooltip: l10n.nutritionAddToMeal(meal),
                  icon: const Icon(Icons.add),
                  onPressed: onAdd,
                ),
              ],
            ),
          ),
          if (entries.isEmpty && usual.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.md, 0, AppSpace.md, AppSpace.smPlus),
              child: Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  for (final food in usual)
                    Semantics(
                      container: true,
                      button: true,
                      label: l10n.nutritionAddUsual(food.itemName, meal),
                      excludeSemantics: true,
                      onTap: () => onAddUsual(food),
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, kMinInteractiveDimension),
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.smPlus),
                        ),
                        onPressed: () => onAddUsual(food),
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(
                          food.itemName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          for (final entry in entries) ...[
            const Divider(height: 1, indent: AppSpace.md),
            _EntryRow(entry: entry, onTap: () => onOpenEntry(entry)),
          ],
          if (entries.isNotEmpty) ...[
            const Divider(height: 1, indent: AppSpace.md),
            Padding(
              padding: const EdgeInsets.only(
                  left: AppSpace.md, right: AppSpace.xs),
              child: Row(
                children: [
                  Expanded(
                    child: macros.isEmpty
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: AppSpace.sm),
                            child: Text(
                              macros,
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: muted),
                            ),
                          ),
                  ),
                  AppMenuButton(
                    tooltip: l10n.nutritionMealMenu(meal),
                    actions: [
                      AppBarAction(
                        icon: const Icon(Icons.info_outline),
                        label: l10n.nutritionMealSeeDetail,
                        onPressed: onSeeDetail,
                      ),
                      AppBarAction(
                        icon: const Icon(Icons.bookmark_add_outlined),
                        label: l10n.nutritionMealSaveAsMeal,
                        onPressed: onSaveAsMeal,
                      ),
                      AppBarAction(
                        icon: const Icon(Icons.menu_book_outlined),
                        label: l10n.nutritionMealSaveAsRecipe,
                        onPressed: onSaveAsRecipe,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.onTap});

  final FoodEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final kcal = entry.calories?.round();
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(minHeight: kMinInteractiveDimension),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.md, vertical: AppSpace.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(entry.itemName, style: theme.textTheme.bodyLarge),
                        if (entry.isEstimate) const FoodEstimateBadge(),
                      ],
                    ),
                  ),
                  if (kcal != null) ...[
                    const SizedBox(width: AppSpace.smPlus),
                    Text(
                      '$kcal',
                      semanticsLabel: l10n.historyKcal(kcal),
                      style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
