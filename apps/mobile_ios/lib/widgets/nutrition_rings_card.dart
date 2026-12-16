import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show ListCard;

import '../food_search.dart' show FoodMacros;
import '../l10n/gen/app_localizations.dart';
import '../nutrition_budget.dart';
import '../nutrition_targets.dart' show NutritionTargets;
import '../nutrition_totals.dart' show MacroTotals, ringFraction;
import 'text_measure.dart';

/// Home "today's nutrition" card (multi_modal.md § Home): the four macro
/// rings (kcal / protein / carbs / fat) against the user's targets. When
/// targets are absent (no body metrics) the rings render unfilled and show
/// the raw consumed numbers — no zeroed/garbage target. Self-hiding is the
/// caller's job (the dashboard only builds this when food was logged today).
/// Tap opens the Nutrition surface.
class NutritionRingsCard extends StatelessWidget {
  final MacroTotals consumed;
  final NutritionTargets? targets;
  final VoidCallback onTap;

  /// The card shares its row with another, so it is half the page wide.
  final bool half;
  const NutritionRingsCard({
    super.key,
    required this.consumed,
    required this.targets,
    required this.onTap,
    this.half = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final budget = computeDayBudget(
      FoodMacros(
        calories: consumed.calories,
        proteinG: consumed.proteinG,
        carbsG: consumed.carbsG,
        fatG: consumed.fatG,
      ),
      targets,
    );
    final rings = <_Ring>[
      _Ring(l10n.nutritionCalories, consumed.calories, targets?.calories,
          budget?.calories),
      _Ring(l10n.nutritionProtein, consumed.proteinG, targets?.proteinG,
          budget?.protein, 'g'),
      _Ring(l10n.nutritionCarbs, consumed.carbsG, targets?.carbsG,
          budget?.carbs, 'g'),
      _Ring(l10n.nutritionFat, consumed.fatG, targets?.fatG, budget?.fat,
          'g'),
    ];
    // Four across only where the longest name ("Kohlenhydrate") fits its cell.
    final fourFit = MediaQuery.sizeOf(context).width - 64 >=
        4 *
            math.max(
                56,
                4 +
                    widestLabel(context, [for (final r in rings) r.label],
                        theme.textTheme.bodySmall));
    final columns = half || !fourFit ? 2 : 4;
    return ListCard(
      margin: EdgeInsets.zero,
      onTap: onTap,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.restaurant,
                  size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(l10n.nutritionTitle,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      letterSpacing: 0.6,
                    )),
              ),
              Icon(Icons.chevron_right, color: theme.colorScheme.outline),
            ],
          ),
          const SizedBox(height: 12),
          // Four rings in one row or two by two, never three and one, which is
          // what the half-width card beside a lift gave.
          // Rows of [columns], not a StatGrid: the half-width card is measured
          // by an IntrinsicHeight, which a LayoutBuilder cannot answer.
          for (var i = 0; i < rings.length; i += columns) ...[
            if (i > 0) const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in rings.skip(i).take(columns))
                  Expanded(child: _ringWidget(theme, r)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _ringWidget(ThemeData theme, _Ring r) {
    final frac = ringFraction(r.consumed, r.target);
    // Ceiling rings (calories/fat) over target recolour to danger so a Home
    // glance shows the overshoot the clamped arc would otherwise hide.
    final over = r.budget?.exceeded ?? false;
    final ringColor = over ? theme.colorScheme.error : theme.colorScheme.primary;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 48,
          height: 48,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: CircularProgressIndicator(
                  value: frac ?? 0,
                  strokeWidth: 5,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  color: ringColor,
                ),
              ),
              // The value lives inside the arc, so the ring bounds it: a
              // four-digit calorie count already fills 46 of the 48 px at
              // 1.0x, and at 2x it was being wrapped and cropped.
              if (over)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                      '+${r.budget!.over}${r.unit == null ? '' : ' ${r.unit}'}',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: theme.colorScheme.error)),
                )
              else
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child:
                      Text(r.unit == null ? '${r.consumed}' : '${r.consumed} ${r.unit}',
                          style: theme.textTheme.labelSmall),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          r.label,
          textAlign: TextAlign.center,
          // Half a small phone cannot hold the longest names; cut short they
          // still read, where breaking mid-word they did not.
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style:
              theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
        ),
      ],
    );
  }
}

class _Ring {
  final String label;
  final int consumed;
  final int? target;
  final MacroBudget? budget;

  /// Null for calories, whose name says it.
  final String? unit;
  const _Ring(this.label, this.consumed, this.target, this.budget, [this.unit]);
}
