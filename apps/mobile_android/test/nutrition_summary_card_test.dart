// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, ProgressBar;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/nutrition_targets.dart';
import '../lib/nutrition_totals.dart';
import '../lib/widgets/nutrition_summary_card.dart';
import 'worst_case_layout.dart';

const _targets = NutritionTargets(
    calories: 2650,
    baseCalories: 2150,
    exerciseKcal: 500,
    proteinG: 140,
    carbsG: 360,
    fatG: 75);

MacroTotals _ate(int kcal, {int protein = 53, int fat = 34}) =>
    MacroTotals(calories: kcal, proteinG: protein, carbsG: 130, fatG: fat);

NutritionSummaryCard _card({
  MacroTotals? consumed,
  String? unknownMessage,
  NutritionTargets? targets = _targets,
  bool targetsKnown = true,
  bool isToday = true,
  bool expanded = false,
  ValueChanged<bool>? onExpandedChanged,
  VoidCallback? onOpenTargets,
  VoidCallback? onAddBodyMetrics,
}) =>
    NutritionSummaryCard(
      consumed: consumed,
      unknownMessage: unknownMessage,
      targets: targets,
      targetsKnown: targetsKnown,
      isToday: isToday,
      expanded: expanded,
      onExpandedChanged: onExpandedChanged ?? (_) {},
      onOpenTargets: onOpenTargets ?? () {},
      onAddBodyMetrics: onAddBodyMetrics,
    );

Future<void> _pump(WidgetTester tester, Widget card, {ThemeData? theme}) =>
    tester.pumpWidget(MaterialApp(
      theme: theme ?? AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: card)),
    ));

Finder _text(String s) => find.text(s, findRichText: true);

void main() {
  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    worstCaseTestWidgets('Nutrition summary, $name', (tester, locale) async {
      for (final card in [
        _card(consumed: _ate(1050), expanded: true),
        _card(consumed: _ate(12770, protein: 150, fat: 190), expanded: true),
        _card(consumed: _ate(2650)),
        _card(
            consumed: _ate(1050),
            targets: null,
            expanded: true,
            onAddBodyMetrics: () {}),
        _card(unknownMessage: l10nFor(locale).commonLoading, expanded: true),
      ]) {
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          theme: theme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: card,
            ),
          ),
        ));
        await tester.pump();
        expectNoOverflow(tester, 'Nutrition summary');
      }
    });
  }

  testWidgets('closed, it is the calories left, one bar and the toggle',
      (tester) async {
    bool? asked;
    await _pump(tester,
        _card(consumed: _ate(1050), onExpandedChanged: (v) => asked = v));
    expect(_text('1,600 kcal left'), findsOneWidget);
    expect(tester.widget<ProgressBar>(find.byType(ProgressBar)).value,
        closeTo(1050 / 2650, 0.001));
    expect(find.text('Protein'), findsNothing);
    expect(find.text('Targets'), findsNothing);
    expect(tester.getSize(find.byType(NutritionSummaryCard)).height,
        lessThanOrEqualTo(90));
    await tester.tap(find.text('Macros'));
    expect(asked, isTrue);
  });

  testWidgets('open, it shows each macro, the goal and the Targets link',
      (tester) async {
    bool? asked;
    var targets = 0;
    await _pump(
        tester,
        _card(
            consumed: _ate(1050),
            expanded: true,
            onExpandedChanged: (v) => asked = v,
            onOpenTargets: () => targets++));
    expect(find.text('1,050 / 2,650 kcal'), findsOneWidget);
    expect(find.text('53 / 140 g'), findsOneWidget);
    expect(find.text('130 / 360 g'), findsOneWidget);
    expect(find.text('34 / 75 g'), findsOneWidget);
    expect(find.byType(ProgressBar), findsNWidgets(4));
    expect(find.text('Goal 2150 + 500 kcal burned today'), findsOneWidget);
    await tester.tap(find.text('Targets'));
    expect(targets, 1);
    await tester.tap(find.text('Macros'));
    expect(asked, isFalse);
  });

  testWidgets('another day says that day, and no exercise says nothing',
      (tester) async {
    await _pump(
        tester, _card(consumed: _ate(1), isToday: false, expanded: true));
    expect(find.text('Goal 2150 + 500 kcal burned that day'), findsOneWidget);
    await _pump(
        tester,
        _card(
            consumed: _ate(1),
            expanded: true,
            targets: const NutritionTargets(
                calories: 2150,
                baseCalories: 2150,
                exerciseKcal: 0,
                proteinG: 140,
                carbsG: 360,
                fatG: 75)));
    expect(find.textContaining('burned'), findsNothing);
  });

  testWidgets('over target is said in words and marked, not only coloured',
      (tester) async {
    await _pump(tester,
        _card(consumed: _ate(2770, protein: 150, fat: 90), expanded: true),
        theme: AppTheme.dark);
    expect(_text('120 kcal over'), findsOneWidget);
    expect(find.text('15 over target'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsNWidgets(2));
    expect(find.text('Target reached'), findsOneWidget);
    for (final bar
        in tester.widgetList<ProgressBar>(find.byType(ProgressBar))) {
      expect(bar.value, inInclusiveRange(0, 1));
    }
  });

  testWidgets('exactly on target says so', (tester) async {
    await _pump(tester, _card(consumed: _ate(2650)));
    expect(find.text('On target'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsNothing);
  });

  testWidgets('no targets: plain totals and the offer, closed or open, no bars',
      (tester) async {
    var added = 0;
    for (final expanded in [false, true]) {
      await _pump(
          tester,
          _card(
              consumed: _ate(1050),
              targets: null,
              expanded: expanded,
              onAddBodyMetrics: () => added++));
      expect(_text('1,050 kcal eaten'), findsOneWidget);
      expect(find.byType(ProgressBar), findsNothing);
      await tester.tap(find.text('Add body metrics'));
    }
    expect(added, 2);
    expect(find.text('53 g'), findsOneWidget);
  });

  testWidgets('targets not known yet: no offer', (tester) async {
    await _pump(
        tester,
        _card(
            consumed: _ate(1050),
            targets: null,
            targetsKnown: false,
            onAddBodyMetrics: () {}));
    expect(_text('1,050 kcal eaten'), findsOneWidget);
    expect(find.text('Add body metrics'), findsNothing);
  });

  testWidgets('a day not known yet prints no 0 and no empty bar',
      (tester) async {
    await _pump(tester, _card(unknownMessage: 'Loading…', expanded: true));
    expect(find.text('Loading…'), findsOneWidget);
    expect(find.text('— / 140 g'), findsOneWidget);
    expect(find.byType(ProgressBar), findsNothing);
    expect(find.textContaining(RegExp(r'^0\b'), findRichText: true),
        findsNothing);
    expect(find.textContaining('kcal left', findRichText: true), findsNothing);
  });

  testWidgets('the toggle reads its figure and its state, at 48 dp',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester,
        _card(consumed: _ate(1050), expanded: true, onAddBodyMetrics: () {}));
    expect(
      tester.getSemantics(find.byKey(const Key('nutritionSummaryToggle'))),
      isSemantics(
        label: '1,600 kcal left\nMacros',
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
        hasTapAction: true,
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });
}
