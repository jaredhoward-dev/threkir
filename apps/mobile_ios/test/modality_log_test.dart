import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/deleted_items.dart' show recentlyDeletedSwitch;
import '../lib/food_composer.dart' show mealSlotForTime;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/modality_log.dart';
import '../lib/preferences.dart';
import '../lib/widgets/nutrition_log_sheet.dart';
import '../lib/widgets/top_banner.dart' show kTopBannerMaxDuration;
import 'pump_until.dart';
import 'store_write_watch.dart';

class _Api extends ApiClient {
  _Api({this.consented = true, this.trash});
  final bool consented;

  /// What the `recently_deleted` switch answers; null is no answer.
  final bool? trash;
  int switchAsked = 0;

  @override
  Future<bool?> recentlyDeletedOn() async {
    switchAsked++;
    return trash;
  }

  @override
  String? get userId => 'u1';

  @override
  Future<bool> fetchHealthDataConsented() async => consented;

  final deleted = <String>[];

  @override
  Future<void> deleteMealTemplate(String id) async => deleted.add(id);

  @override
  Future<void> deleteRecipe(String id) async => deleted.add(id);

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    deleted.add(id);
    return TrashMove.moved;
  }
}

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final Directory root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

/// Leaves the first load asked for, the saved meals', waiting on [stuck].
class _StuckFirstPathProvider extends _FakePathProvider {
  _StuckFirstPathProvider(super.root);
  final stuck = Completer<String?>();
  int _calls = 0;

  @override
  Future<String?> getApplicationDocumentsPath() =>
      _calls++ == 0 ? stuck.future : super.getApplicationDocumentsPath();
}

class _CountingFoodStore extends LocalFoodStore {
  final rowsAtSync = <int>[];
  Completer<void>? holdSync;

  @override
  Future<int> syncWithServer(ApiClient api) async {
    rowsAtSync.add(rows.length);
    await holdSync?.future;
    return 0;
  }
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  late _CountingFoodStore store;
  late Directory documents;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('modality_log_docs_');
    PathProviderPlatform.instance = _FakePathProvider(documents);
    recentlyDeletedSwitch.debugSet(null, null);
  });
  tearDown(() => recentlyDeletedSwitch.debugSet(null, null));
  tearDown(() => documents.deleteSync(recursive: true));

  /// A saved meal and a saved recipe already on the server.
  Future<void> seedSaved(WidgetTester tester) => tester.runAsync(() async {
        final templates = LocalMealTemplateStore();
        await templates.init();
        await templates.replaceFromServer([
          (
            template: {
              'id': 'meal-1',
              'name': 'Usual breakfast',
              'meal_slot': 'breakfast',
              'item_count': 2,
              'last_modified_at': '2026-12-01T08:00:00Z',
            },
            items: [
              StoredMealTemplateItem(itemName: 'Oats', calories: 300),
              StoredMealTemplateItem(itemName: 'Coffee', calories: 5),
            ],
          ),
        ]);
        final recipes = LocalRecipeStore();
        await recipes.init();
        await recipes.replaceFromServer([
          (
            recipe: {
              'id': 'recipe-1',
              'name': 'Chili',
              'servings': 2,
              'ingredient_count': 1,
              'last_modified_at': '2026-12-01T08:00:00Z',
            },
            ingredients: [
              StoredRecipeIngredient(itemName: 'Beans', calories: 400),
            ],
          ),
        ]);
      });

  Future<void> waitForAnswer(WidgetTester tester) async {
    await pumpUntil(
        tester,
        () =>
            tester.any(find.byType(NutritionLogSheet)) ||
            tester.any(find.byType(AlertDialog)),
        describe: 'the form or the consent question');
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester,
      {ApiClient? api,
      List<(String, String, int)> logged = const [],
      Duration loadWait = Duration.zero,
      bool tapTwice = false}) async {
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
          mark: store.accountMark(),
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
    if (loadWait > Duration.zero) {
      await tester.pump();
      await pumpUntilStoreWritesSettle(tester);
      expect(find.byType(NutritionLogSheet), findsNothing);
      if (tapTwice) {
        await tester.tap(find.text('open'));
        await tester.pump();
        await pumpUntilStoreWritesSettle(tester);
      }
      await tester.pump(loadWait);
    }
    await waitForAnswer(tester);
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
      await pumpUntilStoreWritesSettle(tester);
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

    await tester.tap(find.text('open'));
    await waitForAnswer(tester);
    expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
    await tester.pumpAndSettle();
  });

  testWidgets('a saved meal logs its foods from the form', (tester) async {
    await seedSaved(tester);
    await open(tester);
    expect(find.text('Chili'), findsOneWidget);
    await tester.tap(find.text('Usual breakfast'));
    await pumpUntil(
        tester, () => tester.any(find.text(l10n.nutritionAddedCount(2))),
        describe: 'both foods to be added');
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(store.rows.map((r) => r['item_name']).toSet(), {'Oats', 'Coffee'});
    expect(store.rows.map((r) => r['meal_slot']).toSet(), {'breakfast'});
    await pumpUntil(tester, () => store.rowsAtSync.isNotEmpty,
        describe: 'the foods to sync');
  });

  for (final (name, id, confirm) in [
    ('Usual breakfast', 'meal-1', l10n.nutritionDeleteTemplate),
    ('Chili', 'recipe-1', l10n.nutritionDeleteRecipe),
  ]) {
    testWidgets('deleting $name and adding nothing still reaches the server',
        (tester) async {
      await seedSaved(tester);
      final api = _Api();
      await open(tester, api: api);
      await tester.tap(find.byTooltip(l10n.platePhotoRemoveItem(name)));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text(confirm)));
      await tester.pumpAndSettle();
      // Closed without waiting for the delete to reach the disk.
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
      await pumpUntil(tester, () => api.deleted.isNotEmpty,
          describe: 'the delete to sync');
      await pumpUntilStoreWritesSettle(tester);
      expect(api.deleted, [id]);
      expect(store.rowsAtSync, isEmpty);
    });
  }

  testWidgets('the form asks the trash switch itself, offers both outcomes '
      'and says the meal can be restored once the delete is sent',
      (tester) async {
    await seedSaved(tester);
    final api = _Api(trash: true);
    await open(tester, api: api);
    expect(api.switchAsked, 1);
    await tester
        .tap(find.byTooltip(l10n.platePhotoRemoveItem('Usual breakfast')));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(find.text(l10n.recentlyDeletedChoice), findsOneWidget);
    expect(
        find.descendant(
            of: dialog, matching: find.text(l10n.recentlyDeletedForGood)),
        findsOneWidget);
    await tester.tap(find.descendant(
        of: dialog, matching: find.text(l10n.nutritionDeleteTemplate)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await pumpUntil(
        tester,
        () => tester
            .any(find.text(l10n.recentlyDeletedMoved('Usual breakfast'))),
        describe: 'the restore to be said');
    expect(api.deleted, ['meal-1']);
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump(kTopBannerMaxDuration);
    await tester.pumpAndSettle();
  });

  for (final (name, trash) in [('is off', false), ('does not answer', null)]) {
    testWidgets('a trash switch that $name offers no restore', (tester) async {
      await seedSaved(tester);
      final api = _Api(trash: trash);
      await open(tester, api: api);
      expect(api.switchAsked, 1);
      await tester
          .tap(find.byTooltip(l10n.platePhotoRemoveItem('Usual breakfast')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.recentlyDeletedChoice), findsNothing);
      expect(find.text(l10n.recentlyDeletedForGood), findsNothing);
      expect(find.text(l10n.nutritionDeleteTemplateMessage('Usual breakfast')),
          findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text(l10n.commonCancel)));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await pumpUntilStoreWritesSettle(tester);
    });
  }

  testWidgets('a saved-meal store that fails to load leaves the rest',
      (tester) async {
    await seedSaved(tester);
    final dir = Directory('${documents.path}/meal_templates');
    dir.deleteSync(recursive: true);
    File(dir.path).writeAsStringSync('not a directory');
    await open(tester, logged: [('Porridge', 'lunch', 1)]);
    expect(find.text('Porridge'), findsOneWidget);
    expect(find.text('Chili'), findsOneWidget);
    expect(find.text('Usual breakfast'), findsNothing);
  });

  testWidgets('a load that never ends leaves the form opening without it',
      (tester) async {
    await seedSaved(tester);
    final paths = _StuckFirstPathProvider(documents);
    PathProviderPlatform.instance = paths;
    final api = _Api();
    await open(tester,
        api: api,
        logged: [('Porridge', 'lunch', 1)],
        loadWait: const Duration(seconds: 2));
    expect(find.text('Usual breakfast'), findsNothing);
    expect(find.text('Chili'), findsOneWidget);

    await addPorridge(tester);
    await tester.tap(find.byTooltip(l10n.platePhotoRemoveItem('Chili')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.nutritionDeleteRecipe)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await pumpUntil(tester, () => api.deleted.isNotEmpty,
        describe: 'the recipe delete to sync past the stuck load');
    expect(store.rowsAtSync, [2]);
    await pumpUntilStoreWritesSettle(tester);

    // The load ends after the form has closed. A store disposed by then throws
    // on its notify, which the load reports as a failure.
    final printed = <String?>[];
    final print = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add(message);
    try {
      paths.stuck.complete(documents.path);
      await tester.pump();
      await pumpUntilStoreWritesSettle(tester);
      await tester.pump();
    } finally {
      debugPrint = print;
    }
    expect(printed, isEmpty);
  });

  testWidgets('two taps during a slow load open one form', (tester) async {
    PathProviderPlatform.instance = _StuckFirstPathProvider(documents);
    await open(tester, loadWait: const Duration(seconds: 2), tapTwice: true);
    expect(
        find.byType(NutritionLogSheet, skipOffstage: false), findsOneWidget);
  });

  testWidgets('a closed form opens again, even while its sync still runs',
      (tester) async {
    await open(tester, logged: [('Porridge', 'lunch', 1)]);
    final hold = store.holdSync = Completer<void>();
    await addPorridge(tester);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(NutritionLogSheet), findsNothing);
    expect(store.rowsAtSync, [2]);

    await tester.tap(find.text('open'));
    await waitForAnswer(tester);
    expect(find.byType(NutritionLogSheet), findsOneWidget);
    hold.complete();
    await tester.pump();
  });
}
