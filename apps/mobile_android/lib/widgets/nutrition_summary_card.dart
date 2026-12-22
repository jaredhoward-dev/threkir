import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppIconSize, AppSemanticColors, AppSpace, ListCard, ProgressBar;

import '../food_search.dart' show FoodMacros;
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../nutrition_budget.dart';
import '../nutrition_targets.dart';
import '../nutrition_totals.dart';

/// The diary day in one line and a bar, with the macros behind a toggle.
class NutritionSummaryCard extends StatelessWidget {
  /// Null while the day's food is not known, which is not a 0.
  final MacroTotals? consumed;

  /// Said in place of the number while [consumed] is null.
  final String? unknownMessage;

  final NutritionTargets? targets;

  /// Whether a null [targets] is an answer. Until it is, the card does not ask
  /// for body metrics the runner may have given already.
  final bool targetsKnown;

  final bool isToday;
  final bool expanded;
  final ValueChanged<bool> onExpandedChanged;
  final VoidCallback onOpenTargets;
  final VoidCallback? onAddBodyMetrics;

  const NutritionSummaryCard({
    super.key,
    required this.consumed,
    this.unknownMessage,
    required this.targets,
    required this.targetsKnown,
    required this.isToday,
    required this.expanded,
    required this.onExpandedChanged,
    required this.onOpenTargets,
    this.onAddBodyMetrics,
  }) : assert(consumed != null || unknownMessage != null);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final eaten = consumed;
    final goal = targets;
    final budget = eaten == null
        ? null
        : computeDayBudget(
            FoodMacros(
              calories: eaten.calories,
              proteinG: eaten.proteinG,
              carbsG: eaten.carbsG,
              fatG: eaten.fatG,
            ),
            goal,
          );
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Semantics(
              button: true,
              expanded: expanded,
              child: InkWell(
                key: const Key('nutritionSummaryToggle'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => onExpandedChanged(!expanded),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                      minWidth: double.infinity,
                      minHeight: kMinInteractiveDimension),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runAlignment: WrapAlignment.center,
                    spacing: AppSpace.sm,
                    children: [
                      _headline(context, l10n, tag, budget?.calories),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(l10n.nutritionMacrosToggle,
                                style: theme.textTheme.labelLarge),
                          ),
                          const SizedBox(width: AppSpace.xs),
                          Icon(expanded ? Icons.expand_less : Icons.expand_more,
                              color: theme.colorScheme.onSurfaceVariant),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (budget != null && budget.calories.remaining != null)
            _bar(context, eaten!.calories, goal!.calories, budget.calories),
          if (goal == null && targetsKnown) ...[
            Semantics(
              container: true,
              child: Text(l10n.nutritionNoTargets, style: muted),
            ),
            if (onAddBodyMetrics != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: onAddBodyMetrics,
                  icon: const Icon(Icons.straighten,
                      size: AppIconSize.standard),
                  label: Text(l10n.nutritionAddBodyMetrics),
                ),
              ),
          ],
          if (expanded) ...[
            const SizedBox(height: AppSpace.smPlus),
            if (goal != null)
              _amount(context, l10n, tag, l10n.nutritionCalories,
                  eaten?.calories, goal.calories, 'kcal', null),
            _macro(context, l10n, tag, l10n.nutritionProtein, eaten?.proteinG,
                goal?.proteinG, budget?.protein),
            _macro(context, l10n, tag, l10n.nutritionCarbs, eaten?.carbsG,
                goal?.carbsG, budget?.carbs),
            _macro(context, l10n, tag, l10n.nutritionFat, eaten?.fatG,
                goal?.fatG, budget?.fat),
            if (goal != null && goal.exerciseKcal > 0)
              Semantics(
                container: true,
                child: Row(
                  children: [
                    Icon(Icons.local_fire_department,
                        size: AppIconSize.dense,
                        color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: AppSpace.xs),
                    Expanded(
                      child: Text(
                        _grouped(
                            isToday
                                ? l10n.nutritionGoalBreakdown(
                                    goal.baseCalories, goal.exerciseKcal)
                                : l10n.nutritionDayGoalBreakdown(
                                    goal.baseCalories, goal.exerciseKcal),
                            tag),
                        style: muted,
                      ),
                    ),
                  ],
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: onOpenTargets,
                icon: const Icon(Icons.tune, size: AppIconSize.standard),
                label: Text(l10n.nutritionTargetsLink),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _headline(BuildContext context, AppLocalizations l10n, String tag,
      MacroBudget? calories) {
    final theme = Theme.of(context);
    final eaten = consumed;
    final word = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    if (eaten == null) return Text(unknownMessage!, style: word);

    final remaining = calories?.remaining;
    final over = calories?.exceeded ?? false;
    final number = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      color: over ? AppSemanticColors.of(context).danger : null,
    );
    if (remaining == 0) {
      return _marked(Icons.check, theme.colorScheme.primary,
          Text(l10n.nutritionOnTarget, style: number));
    }
    final (int n, String message) = switch (remaining) {
      null => (eaten.calories, l10n.nutritionCaloriesEaten(eaten.calories)),
      < 0 => (calories!.over, l10n.nutritionCaloriesOver(calories.over)),
      _ => (remaining, l10n.nutritionCaloriesLeft(remaining)),
    };
    final sentence = _grouped(message, tag);
    final figure = formatInteger(n.toDouble(), tag);
    final at = sentence.indexOf(figure);
    final text = Text.rich(TextSpan(style: word, children: [
      TextSpan(text: sentence.substring(0, at)),
      TextSpan(text: figure, style: number),
      TextSpan(text: sentence.substring(at + figure.length)),
    ]));
    return over ? _marked(Icons.arrow_upward, number?.color, text) : text;
  }

  /// The catalogue's int placeholders print bare digits ("1600").
  String _grouped(String message, String tag) => message.replaceAllMapped(
      RegExp(r'\d+'), (m) => formatInteger(double.parse(m[0]!), tag));

  Widget _marked(IconData icon, Color? color, Widget text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppIconSize.standard, color: color),
          const SizedBox(width: AppSpace.xs),
          Flexible(child: text),
        ],
      );

  /// The words beside a bar already say what it shows.
  Widget _bar(BuildContext context, int eaten, int goal, MacroBudget budget) =>
      ExcludeSemantics(
        child: ProgressBar(
          value: (eaten / goal).clamp(0.0, 1.0),
          fill: budget.exceeded ? AppSemanticColors.of(context).danger : null,
        ),
      );

  Widget _macro(BuildContext context, AppLocalizations l10n, String tag,
          String label, int? eaten, int? goal, MacroBudget? budget) =>
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.smPlus),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _amount(context, l10n, tag, label, eaten, goal, 'g', budget),
            if (budget != null && budget.remaining != null)
              _bar(context, eaten!, goal!, budget),
          ],
        ),
      );

  Widget _amount(BuildContext context, AppLocalizations l10n, String tag,
      String label, int? eaten, int? goal, String unit, MacroBudget? budget) {
    final theme = Theme.of(context);
    final danger = AppSemanticColors.of(context).danger;
    final small = theme.textTheme.bodySmall;
    final had = eaten == null ? '—' : formatInteger(eaten.toDouble(), tag);
    final target = goal == null ? null : formatInteger(goal.toDouble(), tag);
    final amount = target == null ? '$had $unit' : '$had / $target $unit';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xs),
      child: MergeSemantics(
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpace.sm,
          children: [
            Text(label, style: theme.textTheme.bodyMedium),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpace.sm,
              children: [
                if (budget?.exceeded ?? false)
                  _marked(
                      Icons.arrow_upward,
                      danger,
                      Text(l10n.nutritionMacroOver(budget!.over),
                          style: small?.copyWith(color: danger)))
                else if (budget?.reached ?? false)
                  _marked(Icons.check, theme.colorScheme.primary,
                      Text(l10n.nutritionMacroReached, style: small)),
                Text(amount,
                    semanticsLabel: eaten == null
                        ? unknownMessage
                        : target == null
                            ? null
                            : l10n.challengesGoalProgress(
                                '$had $unit', '$target $unit'),
                    style: theme.textTheme.bodyMedium),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
