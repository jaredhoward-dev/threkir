import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../food_memory.dart' show foodKey;
import '../l10n/gen/app_localizations.dart';
import '../nutrition_totals.dart';
import 'food_estimate_badge.dart';
import 'text_measure.dart';

/// One meal of the diary day, drawn whether or not it has food.
///
/// The [usual] foods sit directly under the meal's name and keep their places
/// once tapped, so a second tap never lands on something that slid under the
/// finger. One already in the meal is ticked and does nothing: a double tap
/// must not log it twice, and a second helping goes through [onAdd] or the
/// logged row's amount.
///
/// [onAdd] and [onAddUsual] may wait on a consent check. The tapped control
/// shows progress until its future ends; showing a failure is the caller's.
///
/// [notLoadedMessage] says this phone has not read the day's food. The card
/// then shows it with whatever [entries] the phone holds, and leaves out what
/// would present them as the whole meal: the totals and saving it.
class NutritionMealCard extends StatefulWidget {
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
    this.notLoadedMessage,
  });

  static const maxUsual = 4;

  final String slot;
  final List<FoodEntry> entries;

  /// The first [maxUsual] are shown. Their order must not depend on [entries],
  /// or a tap reorders them.
  final List<FoodEntry> usual;
  final Future<void> Function() onAdd;
  final Future<void> Function(FoodEntry) onAddUsual;
  final ValueChanged<FoodEntry> onOpenEntry;
  final VoidCallback onSeeDetail;
  final VoidCallback onSaveAsMeal;
  final VoidCallback onSaveAsRecipe;
  final String? notLoadedMessage;

  @override
  State<NutritionMealCard> createState() => _NutritionMealCardState();
}

class _NutritionMealCardState extends State<NutritionMealCard> {
  bool _adding = false;
  final _addingUsual = <String>{};

  Future<void> _add() async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      await widget.onAdd();
    } catch (e) {
      debugPrint('nutrition_meal_card: add failed: $e');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _addUsual(FoodEntry food) async {
    final key = foodKey(food.itemName);
    if (_addingUsual.contains(key)) return;
    setState(() => _addingUsual.add(key));
    try {
      await widget.onAddUsual(food);
    } catch (e) {
      debugPrint('nutrition_meal_card: add usual failed: $e');
    } finally {
      if (mounted) setState(() => _addingUsual.remove(key));
    }
  }

  String _slotLabel(AppLocalizations l10n, String slot) => switch (slot) {
        'breakfast' => l10n.nutritionSlotBreakfast,
        'lunch' => l10n.nutritionSlotLunch,
        'dinner' => l10n.nutritionSlotDinner,
        _ => l10n.nutritionSlotSnack,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final entries = widget.entries;
    final usual = widget.usual.take(NutritionMealCard.maxUsual).toList();
    final notLoaded = widget.notLoadedMessage;
    final loaded = notLoaded == null;
    final eaten = {for (final e in entries) foodKey(e.itemName)};
    final meal = _slotLabel(l10n, widget.slot);
    final totals = sumMacros(entries);
    final showKcal = loaded && entries.any((e) => e.calories != null);
    final macros = [
      if (loaded && entries.any((e) => e.proteinG != null))
        '${l10n.nutritionProtein}\u00A0${totals.proteinG}\u00A0g',
      if (loaded && entries.any((e) => e.carbsG != null))
        '${l10n.nutritionCarbs}\u00A0${totals.carbsG}\u00A0g',
      if (loaded && entries.any((e) => e.fatG != null))
        '${l10n.nutritionFat}\u00A0${totals.fatG}\u00A0g',
    ].join(' · ');
    final kcalStyle = theme.textTheme.bodyMedium?.copyWith(color: muted);
    return ListCard.flush(
      margin: const EdgeInsets.only(bottom: AppInsets.itemGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
                AppSpace.md, AppSpace.xs, AppSpace.xs, AppSpace.xs),
            child: Row(
              children: [
                Expanded(
                  child: MergeSemantics(
                    child: Semantics(
                      header: true,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppSpace.sm,
                        children: [
                          Text(
                            meal,
                            style: theme.textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (showKcal || usual.isNotEmpty)
                            // Holds the total's room from the start: at a
                            // large text size it takes a line of its own, and
                            // arriving with the first food it would push the
                            // usual foods down.
                            Stack(
                              children: [
                                ExcludeSemantics(
                                  child: Visibility(
                                    visible: false,
                                    maintainState: true,
                                    maintainAnimation: true,
                                    maintainSize: true,
                                    child: Text(l10n.historyKcal(8888),
                                        style: kcalStyle),
                                  ),
                                ),
                                if (showKcal)
                                  Text(l10n.historyKcal(totals.calories),
                                      style: kcalStyle),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.xs),
                IconButton.filledTonal(
                  tooltip: l10n.nutritionAddToMeal(meal),
                  icon: _adding ? const _Spinner(24) : const Icon(Icons.add),
                  onPressed: _adding ? null : _add,
                ),
              ],
            ),
          ),
          if (usual.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.md, 0, AppSpace.md, AppSpace.smPlus),
              child: Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  for (final food in usual)
                    _UsualButton(
                      food: food,
                      meal: meal,
                      added: eaten.contains(foodKey(food.itemName)),
                      busy: _addingUsual.contains(foodKey(food.itemName)),
                      onAdd: () => _addUsual(food),
                    ),
                ],
              ),
            ),
          for (final entry in entries) ...[
            const Divider(height: 1, indent: AppSpace.md),
            _EntryRow(entry: entry, onTap: () => widget.onOpenEntry(entry)),
          ],
          if (notLoaded != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.md, AppSpace.xs, AppSpace.md, AppSpace.smPlus),
              child: Semantics(
                container: true,
                child: Text(
                  notLoaded,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              ),
            ),
          if (entries.isNotEmpty) ...[
            const Divider(height: 1, indent: AppSpace.md),
            Padding(
              padding: const EdgeInsetsDirectional.only(
                  start: AppSpace.md, end: AppSpace.xs),
              child: Row(
                children: [
                  Expanded(
                    child: macros.isEmpty
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: AppSpace.sm),
                            child: Semantics(
                              container: true,
                              child: Text(
                                macros,
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: muted),
                              ),
                            ),
                          ),
                  ),
                  AppMenuButton(
                    tooltip: l10n.nutritionMealMenu(meal),
                    actions: [
                      AppBarAction(
                        icon: const Icon(Icons.info_outline),
                        label: l10n.nutritionMealSeeDetail,
                        onPressed: widget.onSeeDetail,
                      ),
                      if (loaded) ...[
                        AppBarAction(
                          icon: const Icon(Icons.bookmark_add_outlined),
                          label: l10n.nutritionMealSaveAsMeal,
                          onPressed: widget.onSaveAsMeal,
                        ),
                        AppBarAction(
                          icon: const Icon(Icons.menu_book_outlined),
                          label: l10n.nutritionMealSaveAsRecipe,
                          onPressed: widget.onSaveAsRecipe,
                        ),
                      ],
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

class _Spinner extends StatelessWidget {
  const _Spinner(this.size);

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: const Padding(
          padding: EdgeInsets.all(AppSpace.xxs),
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
}

/// Same size in every state: only the glyph in its fixed slot changes.
class _UsualButton extends StatelessWidget {
  const _UsualButton({
    required this.food,
    required this.meal,
    required this.added,
    required this.busy,
    required this.onAdd,
  });

  final FoodEntry food;
  final String meal;
  final bool added;
  final bool busy;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final kcal = food.calories?.round();
    final facts = [
      if (kcal != null) l10n.historyKcal(kcal),
      if (food.isEstimate) l10n.nutritionEstimate,
    ].join(' · ');
    final onPressed = added || busy ? null : onAdd;
    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      label: [
        added
            ? l10n.nutritionFoodAdded(food.itemName)
            : l10n.nutritionAddUsual(food.itemName, meal),
        if (kcal != null) l10n.historyKcal(kcal),
        if (food.isEstimate) l10n.nutritionEstimateHint,
      ].join('\n'),
      excludeSemantics: true,
      onTap: onPressed,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, kMinInteractiveDimension),
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.smPlus, vertical: AppSpace.xs),
          disabledForegroundColor: muted,
        ),
        onPressed: onPressed,
        icon: added
            ? const Icon(Icons.check, size: 18)
            : busy
                ? const _Spinner(18)
                : const Icon(Icons.add, size: 18),
        label: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              food.itemName,
              maxLines: foodNameLines(context),
              overflow: TextOverflow.ellipsis,
            ),
            if (facts.isNotEmpty)
              Text(
                facts,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
          ],
        ),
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
        hint: l10n.nutritionEditTitle,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(minHeight: kMinInteractiveDimension),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                  AppSpace.md, AppSpace.sm, AppSpace.sm, AppSpace.sm),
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
                  Icon(Icons.chevron_right,
                      size: 20, color: theme.colorScheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
