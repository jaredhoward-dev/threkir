import 'dart:math' as math;

import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../diary_day.dart';
import '../extended_nutrients.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../nutrition_targets.dart';
import '../nutrition_week.dart';

/// The foot of the Nutrition tab: the viewed day's fibre, sodium and the
/// like, then the calories of the seven days ending on it. Draws nothing on a
/// day with no food.
class NutritionTrendsSection extends StatelessWidget {
  /// The `YYYY-MM-DD` day the diary shows.
  final String selected;
  final bool isToday;

  /// The food of at least the seven days ending on [selected].
  final Map<String, List<FoodEntry>> entriesByDay;

  /// The days whose food has loaded. What is held of any other day is a
  /// floor, and a day with nothing held is unknown, not empty.
  final Set<String> knownDays;

  /// Each day's own calorie goal, which its exercise raises.
  final Map<String, int> goals;

  /// The viewed day's targets and active minutes.
  final NutritionTargets? targets;
  final int exerciseMinutes;

  const NutritionTrendsSection({
    super.key,
    required this.selected,
    required this.isToday,
    required this.entriesByDay,
    required this.knownDays,
    required this.goals,
    required this.targets,
    required this.exerciseMinutes,
  });

  @override
  Widget build(BuildContext context) {
    final entries = entriesByDay[selected] ?? const <FoodEntry>[];
    if (entries.isEmpty) return const SizedBox.shrink();
    final nutrients = extendedNutrientBudgets(
      [
        for (final e in entries)
          ExtendedNutrientRow(
            fiberG: e.fiberG,
            sugarG: e.sugarG,
            sodiumMg: e.sodiumMg,
            saturatedFatG: e.saturatedFatG,
            cholesterolMg: e.cholesterolMg,
          ),
      ],
      extendedNutrientTargets(targets, exerciseMinutes),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader.title(
            label: AppLocalizations.of(context).nutritionMoreHeading),
        const SizedBox(height: AppSpace.sm),
        if (nutrients.isNotEmpty) ...[
          _NutrientsCard(
              budgets: nutrients, dayPartial: !knownDays.contains(selected)),
          const SizedBox(height: 12),
        ],
        _WeekCard(
          selected: selected,
          isToday: isToday,
          days: [
            for (final iso in trailingDates(selected, 7))
              _WeekDay.of(
                iso,
                entriesByDay[iso] ?? const [],
                known: knownDays.contains(iso),
                goal: goals[iso],
              ),
          ],
          proteinTargetG: targets?.proteinG,
        ),
      ],
    );
  }
}

/// A [StatusPill] is one line and cuts words that do not fit. In Spanish and
/// French at 2x some are wider than a 320 dp card, so those shrink instead.
Widget _pill(String label, Color foreground, Color fill) => FittedBox(
      fit: BoxFit.scaleDown,
      child: StatusPill(
          label: label,
          foreground: foreground,
          fill: fill,
          size: StatusPillSize.compact),
    );

class _NutrientsCard extends StatelessWidget {
  final List<NutrientBudget> budgets;

  /// The day's food has not all loaded, so every total is a floor.
  final bool dayPartial;

  const _NutrientsCard({required this.budgets, required this.dayPartial});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.nutritionNutrients, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          for (final n in budgets)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: MergeSemantics(child: _row(theme, l10n, tag, n)),
            ),
          const SizedBox(height: 4),
          Text(l10n.nutritionNutrientsHint,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _row(
      ThemeData theme, AppLocalizations l10n, String tag, NutrientBudget n) {
    final label = _label(l10n, n.labelKey);
    final eaten = _amount(n.consumed, n.unit, tag);
    final had = n.partial || dayPartial
        ? '${l10n.nutritionNutrientAtLeast} $eaten'
        : eaten;
    final target =
        n.target == null ? null : _amount(n.target!.toDouble(), n.unit, tag);
    // The coverage sentence rides as a semantics label rather than only as a
    // tooltip: it is the one thing qualifying the number beside it, and a
    // long-press tooltip is unreachable to a screen reader.
    final coverage = n.partial
        ? l10n.nutritionNutrientPartial(n.reportedEntries, n.totalEntries, label)
        : null;
    final chip = _chip(theme, l10n, tag, n);
    // The name and amount on one line while they fit, the pill with them or
    // under them, so large text reflows instead of running off the card.
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 2,
        children: [
          Text(label, style: theme.textTheme.bodyMedium),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 2,
            children: [
              // semantics-children: the coverage sentence qualifies the number beside it; the number still reads
              Semantics(
                label: coverage,
                child: Text(
                    target == null
                        ? '$had ${n.unit}'
                        : '$had / $target ${n.unit}',
                    semanticsLabel: target == null
                        ? null
                        : l10n.challengesGoalProgress(
                            '$had ${n.unit}', '$target ${n.unit}'),
                    style: theme.textTheme.bodyMedium),
              ),
              ?chip,
            ],
          ),
        ],
      ),
    );
  }

  Widget? _chip(
      ThemeData theme, AppLocalizations l10n, String tag, NutrientBudget n) {
    String text;
    Color bg;
    Color fg;
    if (n.exceeded) {
      text = l10n.nutritionNutrientOver(
          _amount(n.consumed - n.target!, n.unit, tag), n.unit);
      bg = theme.colorScheme.errorContainer;
      fg = theme.colorScheme.onErrorContainer;
    } else if (n.reached) {
      text = l10n.nutritionNutrientReached;
      bg = theme.colorScheme.secondaryContainer;
      fg = theme.colorScheme.onSecondaryContainer;
    } else if (dayPartial) {
      return null;
    } else if (n.remaining != null) {
      text = l10n.nutritionNutrientLeft(
          _amount(n.remaining!, n.unit, tag), n.unit);
      bg = theme.colorScheme.surfaceContainerHighest;
      fg = theme.colorScheme.onSurfaceVariant;
    } else if (n.target == null) {
      text = l10n.nutritionNutrientUntargeted;
      bg = theme.colorScheme.surfaceContainerHighest;
      fg = theme.colorScheme.onSurfaceVariant;
    } else {
      // Targeted but partially covered: the helper withheld `remaining`
      // because the unreported entries could have consumed all of it, and
      // "No daily target" would be a different — and false — claim.
      return null;
    }
    return _pill(text, fg, bg);
  }

  /// Grams carry one decimal, milligrams none — mirroring the helper's own
  /// rounding — with a trailing `.0` trimmed so a whole number reads as one.
  String _amount(double value, String unit, String tag) {
    if (unit != 'g') return formatFixed(value, 0, tag);
    return formatFixed(value, 1, tag).replaceAll(RegExp(r'[.,]0$'), '');
  }

  String _label(AppLocalizations l10n, String labelKey) => switch (labelKey) {
        'nutritionSodium' => l10n.nutritionSodium,
        'nutritionFiber' => l10n.nutritionFiber,
        'nutritionSaturatedFat' => l10n.nutritionSaturatedFat,
        'nutritionSugar' => l10n.nutritionSugar,
        'nutritionCholesterol' => l10n.nutritionCholesterol,
        _ => labelKey,
      };
}

class _WeekDay {
  final String iso;
  final bool known;
  final bool logged;

  /// Null when it cannot be said: the day has not loaded and the phone holds
  /// none of it, or no food on it carries calories.
  final double? calories;
  final double proteinG;
  final int? goal;

  const _WeekDay({
    required this.iso,
    required this.known,
    required this.logged,
    required this.calories,
    required this.proteinG,
    required this.goal,
  });

  factory _WeekDay.of(String iso, List<FoodEntry> entries,
      {required bool known, required int? goal}) {
    double? calories = known && entries.isEmpty ? 0 : null;
    var protein = 0.0;
    for (final e in entries) {
      if (e.calories != null) calories = (calories ?? 0) + e.calories!;
      protein += e.proteinG ?? 0;
    }
    return _WeekDay(
      iso: iso,
      known: known,
      logged: entries.isNotEmpty,
      calories: calories,
      proteinG: protein,
      goal: goal,
    );
  }
}

class _WeekCard extends StatelessWidget {
  static const double _barArea = 72;
  static const double _goalLine = 1.5;

  final String selected;
  final bool isToday;
  final List<_WeekDay> days;
  final int? proteinTargetG;

  const _WeekCard({
    required this.selected,
    required this.isToday,
    required this.days,
    required this.proteinTargetG,
  });

  /// How far the logged days ran from their own goals, on average. Null while
  /// one of them has no goal: it would drop out of the average unseen.
  int? get _deltaPerDay {
    final logged = [
      for (final d in days)
        if ((d.calories ?? 0) > 0) d,
    ];
    if (logged.isEmpty || logged.any((d) => d.goal == null)) return null;
    final meanGoal =
        logged.fold(0, (sum, d) => sum + d.goal!) / logged.length;
    return weeklyIntakeSummary([for (final d in logged) d.calories!], meanGoal)
        .deltaPerDay;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    // A summary of the week says nothing until all of the week has loaded.
    final weekKnown = days.every((d) => d.known);
    final delta = weekKnown ? _deltaPerDay : null;
    final protein =
        weeklyProteinSummary([for (final d in days) d.proteinG], proteinTargetG);
    final showProtein = weekKnown && protein.daysMetGoal != null;
    // Bars and goal lines share one scale, so a goal no day reached still
    // shows.
    final maxCal = [
      1.0,
      for (final d in days) ...[d.calories ?? 0, (d.goal ?? 0).toDouble()],
    ].reduce(math.max);
    return ListCard(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              isToday
                  ? l10n.nutritionWeeklyTrend
                  : l10n.nutritionDayTrendEnding(
                      formatDateMed(_start(selected), tag)),
              style: theme.textTheme.titleSmall),
          // Under the title: beside it the two pills left a French reader
          // 66 dp for the words.
          if (delta != null || showProtein) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (delta != null) _deltaChip(theme, l10n, delta),
                if (showProtein) _proteinChip(theme, l10n, protein),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              for (final d in days)
                Expanded(child: _day(theme, l10n, tag, d, maxCal)),
            ],
          ),
        ],
      ),
    );
  }

  DateTime _start(String iso) => diaryWindow(iso)!.start;

  Widget _day(ThemeData theme, AppLocalizations l10n, String tag, _WeekDay d,
      double maxCal) {
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final name = formatDowDateShort(_start(d.iso), tag);
    final calories = d.calories;
    final goal = d.goal;
    final amount =
        calories == null ? null : formatInteger(calories, tag);
    final goalText = goal == null
        ? null
        : l10n.commonLabelValue(l10n.nutritionGoalLine,
            '${formatInteger(goal.toDouble(), tag)} kcal');
    return Semantics(
      container: true,
      label: amount == null
          ? name
          : !d.logged
              ? l10n.nutritionCalendarDayEmpty(name)
              : l10n.nutritionCalendarDayLogged(
                  name,
                  d.known
                      ? amount
                      : '${l10n.nutritionNutrientAtLeast} $amount'),
      value: goalText,
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: _barArea,
            width: double.infinity,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                if (goal != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: (goal / maxCal) * (_barArea - _goalLine),
                    child: Tooltip(
                      message: goalText!,
                      child: Container(
                        height: _goalLine,
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ),
                if (calories == null)
                  Text('?', style: muted)
                else
                  Container(
                    height: math.max(2, (calories / maxCal) * _barArea),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    // Hollow while the rest of the day has not loaded.
                    decoration: ShapeDecoration(
                      color: d.known ? theme.colorScheme.primary : null,
                      shape: RoundedRectangleBorder(
                        side: d.known
                            ? BorderSide.none
                            : BorderSide(
                                color: theme.colorScheme.primary, width: 1.5),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(formatDowNarrow(_start(d.iso), tag), style: muted),
        ],
      ),
    );
  }

  Widget _deltaChip(ThemeData theme, AppLocalizations l10n, int delta) {
    final onGoal = delta == 0;
    return _pill(
      onGoal
          ? l10n.nutritionWeekOnGoal
          : delta < 0
              ? l10n.nutritionWeekUnderGoal(-delta)
              : l10n.nutritionWeekOverGoal(delta),
      onGoal
          ? theme.colorScheme.onSecondaryContainer
          : theme.colorScheme.onSurfaceVariant,
      onGoal
          ? theme.colorScheme.secondaryContainer
          : theme.colorScheme.surfaceContainerHighest,
    );
  }

  Widget _proteinChip(
      ThemeData theme, AppLocalizations l10n, WeeklyProteinSummary p) {
    final allMet = p.daysMetGoal == p.loggedDays;
    return _pill(
      l10n.nutritionWeekProtein(p.daysMetGoal!, p.loggedDays),
      allMet
          ? theme.colorScheme.onSecondaryContainer
          : theme.colorScheme.onSurfaceVariant,
      allMet
          ? theme.colorScheme.secondaryContainer
          : theme.colorScheme.surfaceContainerHighest,
    );
  }
}
