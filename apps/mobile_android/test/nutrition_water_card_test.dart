// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/nutrition_water_card.dart';
import 'worst_case_layout.dart';

void _noop() {}

Future<void> _pump(WidgetTester tester, Widget card) =>
    tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: card)),
    ));

NutritionWaterCard _card({
  int? consumedMl,
  int targetMl = 2650,
  bool loadFailed = false,
  bool savedOnPhone = false,
  VoidCallback onAdd = _noop,
  VoidCallback onRemove = _noop,
  VoidCallback onRetry = _noop,
}) =>
    NutritionWaterCard(
      consumedMl: consumedMl,
      targetMl: targetMl,
      loadFailed: loadFailed,
      savedOnPhone: savedOnPhone,
      onAdd: onAdd,
      onRemove: onRemove,
      onRetry: onRetry,
    );

bool _enabled(WidgetTester tester, IconData icon) =>
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, icon))
        .onPressed !=
    null;

void main() {
  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    worstCaseTestWidgets('Nutrition water, $name', (tester, locale) async {
      for (final card in [
        _card(consumedMl: 750),
        _card(consumedMl: 12750, savedOnPhone: true),
        _card(loadFailed: true, savedOnPhone: true),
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
        expectNoOverflow(tester, 'Nutrition water');
      }
    });
  }

  testWidgets('one row: the amount of the target, less and more',
      (tester) async {
    final handle = tester.ensureSemantics();
    var added = 0, removed = 0;
    await _pump(
        tester,
        _card(
            consumedMl: 750,
            onAdd: () => added++,
            onRemove: () => removed++));
    expect(find.text('0.75 / 2.65 L'), findsOneWidget);
    expect(find.text('Goal reached'), findsNothing);
    expect(tester.getSize(find.byType(NutritionWaterCard)).height,
        lessThanOrEqualTo(80));
    await tester.tap(find.byTooltip('Add water'));
    await tester.tap(find.byTooltip('Remove water'));
    expect((added, removed), (1, 1));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });

  testWidgets('a reached goal is said in words', (tester) async {
    await _pump(tester, _card(consumedMl: 2650));
    expect(find.text('Goal reached'), findsOneWidget);
  });

  testWidgets('no target shows the amount alone', (tester) async {
    await _pump(tester, _card(consumedMl: 750, targetMl: 0));
    expect(find.text('0.75 L'), findsOneWidget);
    expect(find.text('Goal reached'), findsNothing);
  });

  testWidgets('nothing drunk is a 0 that cannot go lower', (tester) async {
    await _pump(tester, _card(consumedMl: 0));
    expect(find.text('0 / 2.65 L'), findsOneWidget);
    expect(_enabled(tester, Icons.remove), isFalse);
    expect(_enabled(tester, Icons.add), isTrue);
  });

  testWidgets('a count not known yet prints no amount', (tester) async {
    await _pump(tester, _card());
    expect(find.textContaining('2.65'), findsNothing);
    expect(_enabled(tester, Icons.remove), isFalse);
    expect(_enabled(tester, Icons.add), isTrue);
  });

  testWidgets('a failed load says so, retries, and still takes a glass',
      (tester) async {
    var added = 0, retried = 0;
    await _pump(
        tester,
        _card(
            loadFailed: true,
            onAdd: () => added++,
            onRetry: () => retried++));
    expect(find.text("Couldn't load your water for this day."), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.tap(find.byTooltip('Add water'));
    expect((added, retried), (1, 1));
  });

  testWidgets('a change waiting for a connection says it is saved',
      (tester) async {
    await _pump(tester, _card(consumedMl: 750, savedOnPhone: true));
    expect(find.byKey(const Key('nutritionWaterWaiting')), findsOneWidget);
  });
}
