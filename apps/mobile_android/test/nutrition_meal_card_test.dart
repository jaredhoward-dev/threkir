import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppMenuButton, AppTheme;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/food_estimate_badge.dart';
import '../lib/widgets/nutrition_meal_card.dart';
import 'worst_case_layout.dart';

const _porridge = FoodEntry(
  id: 'a',
  itemName: 'Porridge with banana',
  mealSlot: 'breakfast',
  calories: 390,
  proteinG: 12,
  carbsG: 68,
  fatG: 8,
);
const _coffee = FoodEntry(
  id: 'b',
  itemName: 'Flat white',
  mealSlot: 'breakfast',
  calories: 120,
  proteinG: 7,
  isEstimate: true,
);

Widget _card({
  List<FoodEntry> entries = const [],
  List<FoodEntry> usual = const [],
  void Function(String)? log,
}) {
  final say = log ?? (_) {};
  return Scaffold(
    body: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: NutritionMealCard(
          slot: 'breakfast',
          entries: entries,
          usual: usual,
          onAdd: () => say('add'),
          onAddUsual: (e) => say('usual ${e.id}'),
          onOpenEntry: (e) => say('open ${e.id}'),
          onSeeDetail: () => say('detail'),
          onSaveAsMeal: () => say('meal'),
          onSaveAsRecipe: () => say('recipe'),
        ),
      ),
    ),
  );
}

Widget _app(Widget home) => MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

void main() {
  testWidgets('an empty meal offers its usual foods and no menu',
      (tester) async {
    final log = <String>[];
    await tester.pumpWidget(
        _app(_card(usual: const [_porridge, _coffee], log: log.add)));

    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.textContaining('kcal'), findsNothing);
    expect(find.byType(AppMenuButton), findsNothing);

    await tester.tap(find.text('Porridge with banana'));
    await tester.tap(find.byTooltip('Add food to Breakfast'));
    expect(log, ['usual a', 'add']);
  });

  testWidgets('an empty meal with no usual foods is still drawn',
      (tester) async {
    await tester.pumpWidget(_app(_card()));
    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.byTooltip('Add food to Breakfast'), findsOneWidget);
  });

  testWidgets('a meal with food shows its totals and rows, not its usuals',
      (tester) async {
    await tester.pumpWidget(_app(_card(
      entries: const [_porridge, _coffee],
      usual: const [FoodEntry(id: 'c', itemName: 'Toast')],
    )));

    expect(find.text('510 kcal'), findsOneWidget);
    expect(
        find.text(
            'Protein\u00A019\u00A0g · Carbs\u00A068\u00A0g · Fat\u00A08\u00A0g'),
        findsOneWidget);
    expect(find.text('390'), findsOneWidget);
    expect(find.byType(FoodEstimateBadge), findsOneWidget);
    expect(find.text('Toast'), findsNothing);
  });

  testWidgets('a food with no calories claims none', (tester) async {
    await tester.pumpWidget(_app(
        _card(entries: const [FoodEntry(id: 'c', itemName: 'Mystery bar')])));
    expect(find.text('Mystery bar'), findsOneWidget);
    expect(find.textContaining('0'), findsNothing);
    expect(find.textContaining('kcal'), findsNothing);
    expect(find.textContaining('Protein'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('0|kcal|Protein|Carbs|Fat')),
        findsNothing);
    expect(find.byTooltip('More for Breakfast'), findsOneWidget);
  });

  testWidgets('a meal totals only the amounts some food carries',
      (tester) async {
    await tester.pumpWidget(_app(_card(entries: const [
      FoodEntry(id: 'c', itemName: 'Mystery bar', proteinG: 20),
      FoodEntry(id: 'd', itemName: 'Black tea', proteinG: 1, fatG: 0),
    ])));
    expect(find.textContaining('kcal'), findsNothing);
    expect(find.text('Protein\u00A021\u00A0g · Fat\u00A00\u00A0g'),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('kcal|Carbs')), findsNothing);
  });

  testWidgets('a recorded zero is shown as zero', (tester) async {
    await tester.pumpWidget(_app(_card(entries: const [
      FoodEntry(id: 'c', itemName: 'Water', calories: 0),
    ])));
    expect(find.text('0 kcal'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.textContaining('Protein'), findsNothing);
  });

  testWidgets('the whole row opens the entry', (tester) async {
    final log = <String>[];
    await tester
        .pumpWidget(_app(_card(entries: const [_porridge], log: log.add)));

    await tester.tap(find.text('390'));
    final row = tester.getRect(
        find.ancestor(of: find.text('390'), matching: find.byType(InkWell)));
    await tester.tapAt(row.centerLeft + const Offset(2, 0));
    expect(log, ['open a', 'open a']);
  });

  testWidgets('the menu acts on this meal', (tester) async {
    final log = <String>[];
    await tester
        .pumpWidget(_app(_card(entries: const [_porridge], log: log.add)));

    for (final label in ['See details', 'Save as a meal', 'Save as a recipe']) {
      await tester.tap(find.byTooltip('More for Breakfast'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(log, ['detail', 'meal', 'recipe']);
  });

  testWidgets('a screen reader hears each control once, by name',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(_card(usual: const [_porridge])));
    expect(
      tester.getSemantics(
          find.bySemanticsLabel('Add Porridge with banana to Breakfast')),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expect(find.bySemanticsLabel('Porridge with banana'), findsNothing);
    expect(tester.getSemantics(find.text('Breakfast')),
        isSemantics(label: 'Breakfast', isHeader: true));

    await tester.pumpWidget(_app(_card(entries: const [_coffee])));
    expect(
      tester.getSemantics(find.text('Flat white')),
      isSemantics(
        label: 'Flat white\nThe amounts for this food are an estimate\n'
            '120 kcal',
        isButton: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  const long = FoodEntry(
    id: 'd',
    itemName: 'Wholemeal sourdough toast with crunchy peanut butter and jam',
    calories: 1290,
    proteinG: 110,
    carbsG: 228,
    fatG: 116,
    isEstimate: true,
  );

  for (final dark in [false, true]) {
    worstCaseTestWidgets('meal card${dark ? ', dark' : ''}',
        (tester, locale) async {
      final theme = dark ? AppTheme.dark : AppTheme.light;
      await tester.pumpWidget(worstCaseApp(
          locale: locale,
          theme: theme,
          home: _card(entries: const [long, _porridge])));
      expectNoOverflow(tester, 'with food');
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

      await tester.pumpWidget(worstCaseApp(
          locale: locale,
          theme: theme,
          home: _card(usual: const [long, _porridge, _coffee])));
      expectNoOverflow(tester, 'empty');
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    }, locales: dark ? const [Locale('de')] : null);
  }
}
