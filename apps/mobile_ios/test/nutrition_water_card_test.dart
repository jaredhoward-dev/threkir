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

List<String> _traversal(WidgetTester tester) => [
      for (final n in tester.semantics.simulatedAccessibilityTraversal())
        n.label.isEmpty ? n.tooltip : n.label,
    ];

List<String> _spoken(WidgetTester tester) =>
    [for (final a in tester.takeAnnouncements()) a.message];

NutritionWaterCard _card({
  String day = '2026-12-22',
  int? consumedMl,
  int targetMl = 2650,
  bool loadFailed = false,
  bool savedOnPhone = false,
  VoidCallback onAdd = _noop,
  VoidCallback onRemove = _noop,
  Future<void> Function()? onRetry,
}) =>
    NutritionWaterCard(
      day: day,
      consumedMl: consumedMl,
      targetMl: targetMl,
      loadFailed: loadFailed,
      savedOnPhone: savedOnPhone,
      onAdd: onAdd,
      onRemove: onRemove,
      onRetry: onRetry ?? () async {},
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
        for (final icon in [Icons.remove, Icons.add]) {
          final button = find.widgetWithIcon(IconButton, icon);
          final size = tester.getSize(button);
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
          expect(button.hitTestable(), findsOneWidget);
          final rect = tester.getRect(button);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(320));
        }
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

  testWidgets('the amount is read in words, not with its slash',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, _card(consumedMl: 750));
    expect(_traversal(tester).first, 'Water\n0.75 L of 2.65 L');
    await _pump(tester, _card(consumedMl: 750, targetMl: 0));
    expect(_traversal(tester).first, 'Water\n0.75 L');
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
            onRetry: () async => retried++));
    expect(find.text("Couldn't load your water for this day."), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.tap(find.byTooltip('Add water'));
    expect((added, retried), (1, 1));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a change waiting for a connection says it is saved',
      (tester) async {
    await _pump(tester, _card(consumedMl: 750, savedOnPhone: true));
    expect(find.byKey(const Key('nutritionWaterWaiting')), findsOneWidget);
  });

  testWidgets('quick taps are read out once, as the amount they reach',
      (tester) async {
    await _pump(tester, _card(consumedMl: 2000));
    for (final ml in [2250, 2500, 2750]) {
      await tester.tap(find.byTooltip('Add water'));
      await _pump(tester, _card(consumedMl: ml));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(_spoken(tester), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(_spoken(tester), ['Water 2.75 L of 2.65 L. Goal reached']);

    await _pump(tester, _card(consumedMl: 2750, savedOnPhone: true));
    await tester.pump(const Duration(seconds: 1));
    expect(_spoken(tester),
        ["Saved on this phone. It will sync when you're back online."]);
  });

  testWidgets('a load failure is read out, and so is a retry that fails',
      (tester) async {
    await _pump(tester, _card());
    await _pump(tester, _card(loadFailed: true));
    await tester.pump(const Duration(seconds: 1));
    expect(_spoken(tester), ["Couldn't load your water for this day."]);
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(seconds: 1));
    expect(_spoken(tester), ["Couldn't load your water for this day."]);
    await tester.tap(find.text('Retry'));
    await _pump(tester, _card(consumedMl: 500));
    await tester.pump(const Duration(seconds: 1));
    expect(_spoken(tester), ['Water 0.5 L of 2.65 L']);
  });

  testWidgets('loading a count or stepping to another day is not read out',
      (tester) async {
    await _pump(tester, _card());
    await _pump(tester, _card(consumedMl: 500));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Add water'));
    await _pump(tester, _card(consumedMl: 750));
    await _pump(tester,
        _card(day: '2026-12-21', consumedMl: 1500, savedOnPhone: true));
    await tester.pump(const Duration(seconds: 1));
    expect(_spoken(tester), isEmpty);
  });

  testWidgets('a reader meets the row, its buttons, then the status lines',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, _card(loadFailed: true, savedOnPhone: true));
    expect(_traversal(tester), [
      'Water',
      'Remove water',
      'Add water',
      "Couldn't load your water for this day.",
      'Retry',
      "Saved on this phone. It will sync when you're back online.",
    ]);
    handle.dispose();
  });
}
