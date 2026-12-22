import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/food_composer.dart' show mealSlotForTime;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/modality_log.dart';
import '../lib/preferences.dart';
import '../lib/widgets/nutrition_log_sheet.dart';
import 'pump_until.dart';

class _Api extends ApiClient {
  _Api({this.consented = true});
  final bool consented;

  @override
  String? get userId => 'u1';

  @override
  Future<bool> fetchHealthDataConsented() async => consented;
}

class _CountingFoodStore extends LocalFoodStore {
  final rowsAtSync = <int>[];

  @override
  Future<int> syncWithServer(ApiClient api) async {
    rowsAtSync.add(rows.length);
    return 0;
  }
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  late _CountingFoodStore store;

  Future<void> open(WidgetTester tester,
      {ApiClient? api, List<(String, String, int)> logged = const []}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    final dir = Directory.systemTemp.createTempSync('modality_log_');
    addTearDown(() => dir.deleteSync(recursive: true));
    store = _CountingFoodStore();
    await store.init(overrideDirectory: dir);
    final now = DateTime.now();
    await tester.runAsync(() async {
      for (final (name, slot, daysAgo) in logged) {
        await store.createLocal(
          startedAt: now.subtract(Duration(days: daysAgo)),
          itemName: name,
          mealSlot: slot,
          calories: 390,
        );
      }
    });
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => logFoodFrom(
            context,
            api: api ?? _Api(),
            store: store,
            preferences: prefs,
            settingsSync: null,
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> addPorridge(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Porridge'));
    await tester.tap(find.text('Porridge'));
    await pumpUntil(
        tester, () => tester.any(find.text(l10n.nutritionAddedCount(1))),
        describe: 'the food to be added');
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
  }

  testWidgets('the form offers the foods in the log, this meal\'s first',
      (tester) async {
    final slot = mealSlotForTime(DateTime.now());
    final other = slot == 'lunch' ? 'dinner' : 'lunch';
    await open(tester,
        logged: [('Porridge', slot, 3), ('Pasta', other, 1)]);
    expect(find.text(l10n.nutritionRecentHeading), findsOneWidget);
    expect(tester.getTopLeft(find.text('Porridge')).dy,
        lessThan(tester.getTopLeft(find.text('Pasta')).dy));

    await addPorridge(tester);
    expect(store.rows, hasLength(3));
    expect(store.rows.first['item_name'], 'Porridge');
    expect(store.rows.first['calories'], 390.0);
    expect(store.rows.first['meal_slot'], slot);
  });

  final waysOut = <String, Future<void> Function(WidgetTester)>{
    'Done': (t) =>
        t.tap(find.widgetWithText(FilledButton, l10n.nutritionAddDone)),
    'the close button': (t) => t.tap(find.byType(CloseButton)),
    'system Back': (t) => t.binding.handlePopRoute(),
  };
  for (final MapEntry(key: name, value: leave) in waysOut.entries) {
    testWidgets('an add syncs once the form closes by $name', (tester) async {
      await open(tester, logged: [('Porridge', 'lunch', 1)]);
      await addPorridge(tester);
      expect(store.rowsAtSync, isEmpty);
      await leave(tester);
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
      expect(store.rowsAtSync, [2]);
    });
  }

  testWidgets('closing with nothing added does not sync', (tester) async {
    await open(tester, logged: [('Porridge', 'lunch', 1)]);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(NutritionLogSheet), findsNothing);
    expect(store.rowsAtSync, isEmpty);
  });

  testWidgets('without health-data consent it asks and shows no form',
      (tester) async {
    await open(tester,
        api: _Api(consented: false), logged: [('Porridge', 'lunch', 1)]);
    expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
    expect(find.text('Porridge'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(find.byType(NutritionLogSheet), findsNothing);
  });
}
