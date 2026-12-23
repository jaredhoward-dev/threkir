import 'dart:async';
import 'dart:io';

import 'package:core_models/core_models.dart'
    show FoodEntry, serialiseStoreWrite;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/widgets/food_estimate_badge.dart';
import '../lib/widgets/nutrition_edit_sheet.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

Map<String, dynamic> _row({
  double? fat = 8,
  bool estimate = false,
  String? slot = 'breakfast',
}) =>
    {
      'id': 'a',
      'started_at': '2026-12-22T08:00:00.000Z',
      'item_name': 'Porridge',
      'meal_slot': slot,
      'calories': 390,
      'protein_g': 12.5,
      'carbs_g': 68,
      'fat_g': fat,
      'fiber_g': 7,
      'sodium_mg': 120,
      'is_estimate': estimate,
      'is_public': false,
    };

Future<LocalFoodStore> _open(
  WidgetTester tester, {
  Map<String, dynamic>? row,
  LocalFoodStore? into,
  Locale locale = const Locale('en'),
  bool worstCase = false,
  void Function(NutritionEditResult?)? onResult,
  void Function(Directory)? onDir,
}) async {
  final store = into ?? LocalFoodStore();
  final data = row ?? _row();
  await tester.runAsync(() async {
    final dir = Directory.systemTemp.createTempSync('nutrition_edit');
    addTearDown(() => dir.deleteSync(recursive: true));
    await store.init(overrideDirectory: dir);
    onDir?.call(dir);
  });
  store.rowsById['a'] = StoredFood(row: data, syncState: FoodSyncState.synced);
  final home = Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          final r = await showNutritionEditSheet(context,
              store: store, entry: FoodEntry.fromRow(data));
          onResult?.call(r);
        },
        child: const Text('open'),
      ),
    ),
  );
  await tester.pumpWidget(worstCase
      ? worstCaseApp(locale: locale, home: home)
      : MaterialApp(
          theme: AppTheme.light,
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return store;
}

Finder _field(String label) => find.widgetWithText(TextField, label);

String _textOf(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

Future<void> _type(WidgetTester tester, String label, String text) async {
  await tester.ensureVisible(_field(label));
  await tester.enterText(_field(label), text);
  await tester.pump();
}

FilledButton _saveButton(WidgetTester tester) => tester.widget<FilledButton>(
    find.ancestor(of: find.text('Save'), matching: find.bySubtype<FilledButton>()));

void main() {
  testWidgets('the amount scales every number the entry has', (tester) async {
    NutritionEditResult? result;
    var closed = false;
    final store = await _open(tester, onResult: (r) {
      result = r;
      closed = true;
    });

    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    expect(_textOf(tester, 'Amount'), '1.5');
    expect(_textOf(tester, 'Calories'), '585');
    expect(_textOf(tester, 'Protein (g)'), '18.8');

    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => closed, describe: 'the form to close');
    expect(result, NutritionEditResult.saved);
    final row = store.rows.single;
    expect(row['calories'], 585);
    expect(row['protein_g'], 18.8);
    expect(row['carbs_g'], 102);
    expect(row['fat_g'], 12);
    expect(row['fiber_g'], 10.5);
    expect(row['sodium_mg'], 180);
    expect(row['sugar_g'], isNull);
    expect(row['item_name'], 'Porridge');
    expect(store.rowsById['a']!.syncState, FoodSyncState.pendingUpdate);
  });

  testWidgets('going back to 1 restores the exact figures', (tester) async {
    await _open(tester);
    await _type(tester, 'Amount', '0.3');
    expect(_textOf(tester, 'Protein (g)'), '3.8');
    await _type(tester, 'Amount', '1');
    expect(_textOf(tester, 'Protein (g)'), '12.5');
    expect(_textOf(tester, 'Calories'), '390');
  });

  testWidgets('a figure typed at an amount keeps scaling from there',
      (tester) async {
    await _open(tester);
    await _type(tester, 'Amount', '2');
    await _type(tester, 'Calories', '700');
    await _type(tester, 'Amount', '1');
    expect(_textOf(tester, 'Calories'), '350');
    expect(_textOf(tester, 'Carbs (g)'), '68');
  });

  testWidgets('the name, meal and one figure change nothing else',
      (tester) async {
    var closed = false;
    final store = await _open(tester, onResult: (_) => closed = true);
    await _type(tester, 'Item name', ' Oats ');
    await tester.tap(find.text('Breakfast'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lunch').last);
    await tester.pumpAndSettle();
    await _type(tester, 'Calories', '400');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => closed, describe: 'the form to close');
    final row = store.rows.single;
    expect(row['item_name'], 'Oats');
    expect(row['meal_slot'], 'lunch');
    expect(row['calories'], 400);
    expect(row['protein_g'], 12.5);
    expect(row['fiber_g'], 7);
  });

  testWidgets('a decimal comma is read and shown in German', (tester) async {
    await _open(tester, locale: const Locale('de'));
    final l10n = l10nFor(const Locale('de'));
    expect(_textOf(tester, '${l10n.nutritionProtein} (g)'), '12,5');
    await _type(tester, l10n.nutritionEditAmount, '1,5');
    expect(_textOf(tester, l10n.nutritionCalories), '585');
  });

  testWidgets('emptying a figure makes it unknown, not 0', (tester) async {
    var closed = false;
    final store = await _open(tester, onResult: (_) => closed = true);
    await _type(tester, 'Fat (g)', '');
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    expect(_textOf(tester, 'Fat (g)'), '');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => closed, describe: 'the form to close');
    expect(store.rows.single['fat_g'], isNull);
    expect(store.rows.single['calories'], 585);
    expect(store.rowsById['a']!.cleared, {'fat_g'});
  });

  testWidgets('a figure that is not a number says why Save is off',
      (tester) async {
    await _open(tester);
    await _type(tester, 'Fat (g)', ',');
    expect(find.textContaining('Enter a number'), findsOneWidget);
    expect(_saveButton(tester).onPressed, isNull);
    await _type(tester, 'Fat (g)', '0');
    expect(find.textContaining('Enter a number'), findsNothing);
    expect(_saveButton(tester).onPressed, isNotNull);
  });

  testWidgets('a figure the entry never had may stay empty or be added',
      (tester) async {
    var closed = false;
    final store = await _open(tester,
        row: _row(fat: null), onResult: (_) => closed = true);
    expect(_textOf(tester, 'Fat (g)'), '');
    expect(_saveButton(tester).onPressed, isNotNull);
    await _type(tester, 'Fat (g)', '9');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => closed, describe: 'the form to close');
    expect(store.rows.single['fat_g'], 9);
  });

  testWidgets('amounts and figures the server would refuse cannot be saved',
      (tester) async {
    await _open(tester);
    for (final bad in ['', '0', '101']) {
      await _type(tester, 'Amount', bad);
      expect(_saveButton(tester).onPressed, isNull, reason: 'amount "$bad"');
    }
    await _type(tester, 'Amount', '1');
    await _type(tester, 'Calories', '1000000');
    expect(_saveButton(tester).onPressed, isNull);
    await _type(tester, 'Calories', '390');
    await _type(tester, 'Item name', ' ');
    expect(_saveButton(tester).onPressed, isNull);
  });

  testWidgets('saving with nothing changed writes nothing', (tester) async {
    NutritionEditResult? result = NutritionEditResult.saved;
    final store = await _open(tester,
        row: _row(slot: null), onResult: (r) => result = r);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(store.rowsById['a']!.syncState, FoodSyncState.synced);
  });

  testWidgets('Delete hands the entry back untouched', (tester) async {
    NutritionEditResult? result;
    final store = await _open(tester, onResult: (r) => result = r);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(result, NutritionEditResult.deleteRequested);
    expect(store.rowsById['a']!.syncState, FoodSyncState.synced);
  });

  testWidgets('closing asks only when something changed', (tester) async {
    await _open(tester);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(NutritionEditSheet), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await _type(tester, 'Fat (g)', '');
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(NutritionEditSheet), findsOneWidget);
  });

  testWidgets('a failed write says so, keeps the form and changes nothing',
      (tester) async {
    late Directory disk;
    var closed = false;
    final store = await _open(tester,
        onDir: (d) => disk = d, onResult: (_) => closed = true);
    final blocker = Directory('${disk.path}/a.json')..createSync();
    await _type(tester, 'Calories', '400');
    await tester.tap(find.text('Save'));
    const failed = "Couldn't save the change. Try again.";
    await pumpUntil(tester, () => tester.any(find.text(failed)),
        describe: 'the failure to be said');
    expect(tester.takeAnnouncements().single.message, failed);
    expect(store.rows.single['calories'], 390);
    expect(store.rowsById['a']!.syncState, FoodSyncState.synced);
    expect(store.hasPending, isFalse);

    blocker.deleteSync();
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => closed, describe: 'the retry to land');
    expect(store.rows.single['calories'], 400);
  });

  testWidgets('the form cannot be closed while a save is in flight',
      (tester) async {
    late Directory disk;
    var closed = false;
    await _open(tester,
        onDir: (d) => disk = d, onResult: (_) => closed = true);
    final gate = Completer<void>();
    unawaited(serialiseStoreWrite(disk.path, () => gate.future));
    await _type(tester, 'Calories', '400');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.tap(find.byType(CloseButton));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(NutritionEditSheet), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    gate.complete();
    await pumpUntil(tester, () => closed, describe: 'the save to land');
  });

  testWidgets('the amount says what it multiplies, and is selected on focus',
      (tester) async {
    await _open(tester);
    expect(find.text('1 is what you logged. 2 is twice as much.'),
        findsOneWidget);
    await tester.tap(_field('Amount'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field('Amount')).controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1));
  });

  testWidgets('the stepper keeps its names, says the amount, and stops at '
      'both ends', (tester) async {
    await _open(tester);
    IconButton button(IconData icon) =>
        tester.widget(find.widgetWithIcon(IconButton, icon));
    await tester.tap(find.byTooltip('Less'));
    await tester.pump();
    expect(_textOf(tester, 'Amount'), '0.5');
    expect(tester.takeAnnouncements().single.message, 'Amount 0.5');
    expect(button(Icons.remove).onPressed, isNull);
    await _type(tester, 'Amount', '0.2');
    expect(button(Icons.remove).onPressed, isNull,
        reason: 'less must never raise the amount');
    await _type(tester, 'Amount', '99.8');
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    expect(_textOf(tester, 'Amount'), '100');
    expect(button(Icons.add).onPressed, isNull);
    expect(find.byTooltip('More'), findsOneWidget);
  });

  testWidgets('a scaled nutrient stops at what its column holds',
      (tester) async {
    var closed = false;
    final store = await _open(tester,
        row: {..._row(), 'fiber_g': 2000, 'sodium_mg': 20000},
        onResult: (_) => closed = true);
    await _type(tester, 'Amount', '100');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => closed, describe: 'the form to close');
    expect(store.rows.single['fiber_g'], 99999);
    expect(store.rows.single['sodium_mg'], 999999);
  });

  testWidgets('an empty name says why Save is off', (tester) async {
    await _open(tester);
    await _type(tester, 'Item name', ' ');
    expect(find.text('Enter a name for the food.'), findsOneWidget);
    expect(_saveButton(tester).onPressed, isNull);
    await _type(tester, 'Item name', 'Oats');
    expect(find.text('Enter a name for the food.'), findsNothing);
  });

  testWidgets('an entry deleted meanwhile is not reported saved or revived',
      (tester) async {
    final store = await _open(tester);
    store.rowsById['a'] =
        StoredFood(row: _row(), syncState: FoodSyncState.pendingDelete);
    await _type(tester, 'Calories', '400');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't save the change. Try again."), findsOneWidget);
    expect(store.rowsById['a']!.syncState, FoodSyncState.pendingDelete);
  });

  testWidgets('an estimate is marked, and stays one when edited',
      (tester) async {
    var closed = false;
    final store = await _open(tester,
        row: _row(estimate: true), onResult: (_) => closed = true);
    expect(find.byType(FoodEstimateBadge), findsOneWidget);
    await tester.tap(find.byTooltip('Less'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => closed, describe: 'the form to close');
    expect(FoodEntry.fromRow(store.rows.single).isEstimate, isTrue);
  });

  worstCaseTestWidgets('food edit form', (tester, locale) async {
    await _open(tester,
        row: _row(estimate: true), locale: locale, worstCase: true);
    final l10n = l10nFor(locale);
    await _type(tester, l10n.nutritionEditAmount, '');
    await _type(tester, '${l10n.nutritionFat} (g)', ',');
    await walkScrollable(tester,
        find.descendant(
            of: find.byType(NutritionEditSheet),
            matching: find.byWidgetPredicate((w) =>
                w is Scrollable && w.axisDirection == AxisDirection.down)).first,
        'food edit form');
    for (final icon in [Icons.remove, Icons.add]) {
      final size = tester.getSize(find.widgetWithIcon(IconButton, icon));
      expect(size.shortestSide, greaterThanOrEqualTo(48));
    }
  });
}
