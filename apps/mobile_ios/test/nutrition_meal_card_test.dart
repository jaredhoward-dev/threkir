import 'dart:async';

import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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
  Future<void> Function()? onAdd,
  Future<void> Function(FoodEntry)? onAddUsual,
  String? notLoaded,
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
          onAdd: onAdd ?? () async => say('add'),
          onAddUsual: onAddUsual ?? (e) async => say('usual ${e.id}'),
          notLoadedMessage: notLoaded,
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
    expect(find.text('390 kcal'), findsOneWidget);
    expect(find.text('120 kcal · Estimate'), findsOneWidget);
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

  testWidgets('a meal with food shows its totals and rows',
      (tester) async {
    await tester.pumpWidget(_app(_card(
      entries: const [_porridge, _coffee],
    )));

    expect(find.text('510 kcal'), findsOneWidget);
    expect(
        find.text(
            'Protein\u00A019\u00A0g · Carbs\u00A068\u00A0g · Fat\u00A08\u00A0g'),
        findsOneWidget);
    expect(find.text('390'), findsOneWidget);
    expect(find.byType(FoodEstimateBadge), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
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
          find.bySemanticsLabel(
              'Add Porridge with banana to Breakfast\n390 kcal')),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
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
        hint: 'Edit food',
        isButton: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('a tapped usual food is ticked where it was, and so is the rest',
      (tester) async {
    const toast = FoodEntry(id: 't', itemName: 'Toast');
    const usual = [_porridge, _coffee, toast];
    final log = <String>[];
    await tester.pumpWidget(_app(_card(usual: usual, log: log.add)));
    List<Rect> places() => [
          for (final b in find.bySubtype<OutlinedButton>().evaluate())
            tester.getRect(find.byWidget(b.widget)),
        ];
    final before = places();

    await tester.pumpWidget(_app(_card(
      usual: usual,
      log: log.add,
      entries: const [
        FoodEntry(id: 'new', itemName: 'porridge  with BANANA', calories: 390),
      ],
    )));
    expect(places(), before);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(
      tester.getSemantics(
          find.bySemanticsLabel('Porridge with banana added\n390 kcal')),
      isSemantics(isButton: true, isEnabled: false, hasTapAction: false),
    );
    await tester.tapAt(before.first.center);
    expect(log, isEmpty);
    await tester.tapAt(before.last.center);
    expect(log, ['usual t']);
  });

  testWidgets('a long usual food is whole at large text, two lines otherwise',
      (tester) async {
    useWorstCasePhone(tester);
    const long = 'Greek yoghurt with honey and walnuts';
    final card = _card(usual: const [
      FoodEntry(id: 'g', itemName: long, calories: 320),
      _coffee,
    ]);
    bool cut() =>
        tester.renderObject<RenderParagraph>(find.text(long)).didExceedMaxLines;
    await tester
        .pumpWidget(worstCaseApp(locale: const Locale('en'), home: card));
    expect(cut(), isFalse);
    await tester.pumpWidget(_app(card));
    expect(tester.widget<Text>(find.text(long)).maxLines, 2);
  });

  testWidgets('at most four usual foods are offered', (tester) async {
    await tester.pumpWidget(_app(_card(usual: [
      for (var i = 0; i < 6; i++) FoodEntry(id: '$i', itemName: 'Food $i'),
    ])));
    expect(find.text('Food 3'), findsOneWidget);
    expect(find.text('Food 4'), findsNothing);
  });

  testWidgets('only the tapped control waits, at its own size', (tester) async {
    final add = Completer<void>();
    final usual = Completer<void>();
    var adds = 0;
    final taps = <String>[];
    await tester.pumpWidget(_app(_card(
      usual: const [_porridge, _coffee],
      onAdd: () {
        adds++;
        return add.future;
      },
      onAddUsual: (e) {
        taps.add(e.id);
        return e.id == 'a' ? usual.future : Future.value();
      },
    )));
    final porridge = find.ancestor(
        of: find.text('Porridge with banana'),
        matching: find.bySubtype<OutlinedButton>());
    final plus = find.byType(IconButton);
    final sizes = [tester.getSize(porridge), tester.getSize(plus)];
    final spinner = find.byType(CircularProgressIndicator);

    await tester.tap(porridge);
    await tester.pump();
    expect(find.descendant(of: porridge, matching: spinner), findsOneWidget);
    expect(spinner, findsOneWidget);
    await tester.tap(porridge);
    await tester.tap(find.text('Flat white'));
    expect(taps, ['a', 'b']);

    await tester.tap(plus);
    await tester.pump();
    await tester.tap(plus);
    expect(adds, 1);
    expect(find.descendant(of: plus, matching: spinner), findsOneWidget);
    expect([tester.getSize(porridge), tester.getSize(plus)], sizes);

    usual.completeError(StateError('refused'));
    await tester.pump();
    await tester.pump();
    expect(find.descendant(of: porridge, matching: spinner), findsNothing);
    add.completeError(StateError('refused'));
    await tester.pump();
    await tester.pump();
    expect(spinner, findsNothing);
    await tester.tap(porridge);
    await tester.tap(plus);
    expect(taps, ['a', 'b', 'a']);
    expect(adds, 2);
    await tester.pump();
  });

  testWidgets('a wait that outlives the card is dropped', (tester) async {
    final add = Completer<void>();
    await tester.pumpWidget(_app(_card(onAdd: () => add.future)));
    await tester.tap(find.byType(IconButton));
    await tester.pumpWidget(const SizedBox());
    add.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a day not read shows what the phone holds, and no totals',
      (tester) async {
    final log = <String>[];
    await tester.pumpWidget(_app(_card(
      entries: const [_porridge],
      usual: const [_coffee],
      notLoaded: 'Not read yet',
      log: log.add,
    )));
    expect(find.text('Not read yet'), findsOneWidget);
    expect(find.text('Porridge with banana'), findsOneWidget);
    expect(find.text('390 kcal'), findsNothing);
    expect(find.textContaining('Protein'), findsNothing);
    await tester.tap(find.byTooltip('Add food to Breakfast'));
    await tester.tap(find.text('Flat white'));
    expect(log, ['add', 'usual b']);
    await tester.pump();

    await tester.tap(find.byTooltip('More for Breakfast'));
    await tester.pumpAndSettle();
    expect(find.text('See details'), findsOneWidget);
    expect(find.text('Save as a meal'), findsNothing);
  });

  testWidgets('a screen reader goes down the card from its heading',
      (tester) async {
    await tester.pumpWidget(_app(_card(
      entries: const [_porridge],
      usual: const [_porridge, _coffee],
    )));
    final read = [
      for (final n in tester.semantics.simulatedAccessibilityTraversal())
        n.label.isEmpty ? n.tooltip : n.label.replaceAll('\u00A0', ' '),
    ];
    expect(read, [
      'Breakfast\n390 kcal',
      'Add food to Breakfast',
      'Porridge with banana added\n390 kcal',
      'Add Flat white to Breakfast\n120 kcal\n'
          'The amounts for this food are an estimate',
      'Porridge with banana\n390 kcal',
      'Protein 12 g · Carbs 68 g · Fat 8 g',
      'More for Breakfast',
    ]);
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
          home: _card(
              entries: const [long, _porridge],
              usual: const [long, _porridge, _coffee])));
      expectNoOverflow(tester, 'with food');
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

      await tester.pumpWidget(worstCaseApp(
          locale: locale,
          theme: theme,
          home: _card(
              usual: const [long, _porridge, _coffee],
              notLoaded: l10nFor(locale).nutritionOfflineCached)));
      expectNoOverflow(tester, 'empty');
      await tester.pumpWidget(worstCaseApp(
          locale: locale,
          theme: theme,
          home: _card(entries: const [_porridge], usual: const [_porridge])));
      final ticked = tester.getTopLeft(find.byIcon(Icons.check));
      await tester.pumpWidget(worstCaseApp(
          locale: locale, theme: theme, home: _card(usual: const [_porridge])));
      final plus = find.descendant(
          of: find.bySubtype<OutlinedButton>(),
          matching: find.byIcon(Icons.add));
      expect(tester.getTopLeft(plus), ticked, reason: 'the first food moves it');
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    }, locales: dark ? const [Locale('de')] : null);
  }
}
