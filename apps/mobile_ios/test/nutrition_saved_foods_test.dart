// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/deleted_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/nutrition_saved_foods.dart';
import '../lib/offline_sync_store.dart' show SyncState;
import '../lib/widgets/nutrition_log_sheet.dart' show SavedFoodOption;
import 'pump_until.dart';
import 'worst_case_layout.dart';

class _FullDiskTemplates extends LocalMealTemplateStore {
  @override
  Future<void> persist(StoredMealTemplate stored) async =>
      throw const FileSystemException('No space left on device');
}

class _FullDiskRecipes extends LocalRecipeStore {
  @override
  Future<void> persist(StoredRecipe stored) async =>
      throw const FileSystemException('No space left on device');
}

class _FullDiskFoods extends LocalFoodStore {
  @override
  Future<void> persist(StoredFood stored) async =>
      throw const FileSystemException('No space left on device');
}

const _oats = FoodEntry(
  id: 'oats',
  itemName: 'Oats',
  mealSlot: 'breakfast',
  calories: 300,
  proteinG: 10.5,
  productRef: 'off:123',
);
const _coffee = FoodEntry(id: 'coffee', itemName: 'Coffee', calories: 5);

class _Me extends ApiClient {
  @override
  String? get userId => 'u1';
}

void main() {
  final l10n = l10nFor(const Locale('en'));
  final lunch = DateTime(2026, 12, 20, 12, 30);
  late Directory dir;
  late LocalFoodStore foods;
  late LocalMealTemplateStore templates;
  late LocalRecipeStore recipes;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('nutrition_saved_');
    Directory sub(String name) =>
        Directory('${dir.path}/$name')..createSync(recursive: true);
    foods = LocalFoodStore();
    templates = LocalMealTemplateStore();
    recipes = LocalRecipeStore();
    await foods.init(overrideDirectory: sub('food'));
    await templates.init(overrideDirectory: sub('templates'));
    await recipes.init(overrideDirectory: sub('recipes'));
  });

  tearDown(() => dir.deleteSync(recursive: true));

  List<SavedFoodOption> options({LocalFoodStore? into}) => savedFoodOptions(
        foods: into ?? foods,
        templates: templates,
        recipes: recipes,
        mark: (into ?? foods).accountMark(),
        l10n: l10n,
      );

  FoodEntry logged(String name) => foods.rows
      .map(FoodEntry.fromRow)
      .singleWhere((e) => e.itemName == name);

  group('savedFoodOptions', () {
    test('lists meals then recipes with their size and known calories',
        () async {
      await templates.createLocal(mark: templates.accountMark(), name: 'Usual', items: [
        StoredMealTemplateItem(itemName: 'Oats', calories: 300),
        StoredMealTemplateItem(itemName: 'Coffee'),
      ]);
      await templates.createLocal(
          mark: templates.accountMark(),
          name: 'No amounts', items: [StoredMealTemplateItem(itemName: 'Tea')]);
      await recipes.createLocal(mark: recipes.accountMark(), name: 'Chili', servings: 2, ingredients: [
        StoredRecipeIngredient(itemName: 'Beans', quantity: 3, calories: 100),
      ]);

      final all = options();
      expect(all.map((o) => o.isRecipe), [false, false, true]);
      final byName = {for (final o in all) o.name: o};
      expect(byName['Usual']!.detail, '2 items');
      expect(byName['Usual']!.kcal, 300);
      expect(byName['No amounts']!.kcal, isNull);
      expect(byName['Chili']!.detail, l10n.nutritionRecipeMeta(1, 2));
      expect(byName['Chili']!.kcal, 150);
    });

    test('logs nothing for the next account after a sign-out', () async {
      await templates.createLocal(
          mark: templates.accountMark(),
          name: 'Usual',
          items: [StoredMealTemplateItem(itemName: 'Oats')]);
      final option = options().single;
      await foods.clear();

      await expectLater(option.onLog('lunch', lunch), throwsStateError);
      expect(foods.rows, isEmpty);
    });

    test('a meal logs each food at the slot and time given', () async {
      await templates.createLocal(
        mark: templates.accountMark(),
        name: 'Usual',
        mealSlot: 'breakfast',
        items: [
          StoredMealTemplateItem(
            itemName: 'Oats',
            mealSlot: 'breakfast',
            calories: 300,
            proteinG: 10.5,
            externalId: 'off:123',
          ),
          StoredMealTemplateItem(itemName: 'Coffee', mealSlot: 'snack'),
        ],
      );

      expect(await options().single.onLog('lunch', lunch), isTrue);

      expect(foods.rows, hasLength(2));
      final oats = logged('Oats');
      expect(oats.mealSlot, 'lunch');
      expect(oats.startedAt!.isAtSameMomentAs(lunch), isTrue);
      expect(oats.calories, 300);
      expect(oats.proteinG, 10.5);
      expect(oats.carbsG, isNull);
      expect(oats.fiberG, isNull);
      expect(oats.productRef, 'off:123');
      expect(oats.externalId, isNull);
      expect(oats.isEstimate, isFalse);
      final coffee = logged('Coffee');
      expect(coffee.mealSlot, 'lunch');
      expect(coffee.startedAt!.isAtSameMomentAs(lunch), isTrue);
      expect(coffee.calories, isNull);
    });

    test('with no meal chosen each food goes back to the meal it was saved in',
        () async {
      await templates.createLocal(mark: templates.accountMark(), name: 'Usual', mealSlot: 'breakfast', items: [
        StoredMealTemplateItem(itemName: 'Oats'),
        StoredMealTemplateItem(itemName: 'Banana', mealSlot: 'snack'),
      ]);
      await templates.createLocal(
          mark: templates.accountMark(),
          name: 'Loose', items: [StoredMealTemplateItem(itemName: 'Tea')]);
      await recipes.createLocal(
          mark: recipes.accountMark(),
          name: 'Chili',
          servings: 2,
          mealSlot: 'dinner',
          ingredients: [StoredRecipeIngredient(itemName: 'Beans')]);

      final all = options();
      expect({for (final o in all) o.name: o.savedSlots}, {
        'Usual': ['breakfast', 'snack'],
        'Loose': ['snack'],
        'Chili': ['dinner'],
      });
      for (final o in all) {
        expect(await o.onLog(null, lunch), isTrue);
      }
      expect({
        for (final e in foods.rows.map(FoodEntry.fromRow))
          e.itemName: e.mealSlot,
      }, {
        'Oats': 'breakfast',
        'Banana': 'snack',
        'Tea': null,
        'Chili': 'dinner',
      });
    });

    test('a recipe logs one serving as one entry at the slot given', () async {
      await recipes.createLocal(
        mark: recipes.accountMark(),
        name: 'Chili',
        servings: 2,
        mealSlot: 'dinner',
        ingredients: [
          StoredRecipeIngredient(
              itemName: 'Beans', quantity: 3, calories: 100, proteinG: 7),
          StoredRecipeIngredient(
              itemName: 'Beef', calories: 250, externalId: 'off:9'),
        ],
      );

      expect(await options().single.onLog('lunch', lunch), isTrue);

      final e = FoodEntry.fromRow(foods.rows.single);
      expect(e.itemName, 'Chili');
      expect(e.mealSlot, 'lunch');
      expect(e.startedAt!.isAtSameMomentAs(lunch), isTrue);
      expect(e.calories, 275);
      expect(e.proteinG, 10.5);
      expect(e.carbsG, isNull);
      expect(e.fatG, isNull);
      expect(e.productRef, isNull);
    });

    test('a guess is still marked a guess when logged from a saved food',
        () async {
      await foods.createLocal(
        mark: foods.accountMark(),
        startedAt: DateTime(2026, 12, 1),
        itemName: 'Curry',
        calories: 612.34,
        isEstimate: true,
      );
      await foods.createLocal(
        mark: foods.accountMark(),
        startedAt: DateTime(2026, 12, 1),
        itemName: 'Rice',
        calories: 200,
      );
      StoredMealTemplateItem item(String name, double kcal) =>
          StoredMealTemplateItem(itemName: name, calories: kcal);
      await templates.createLocal(mark: templates.accountMark(), name: 'Takeaway', items: [
        item('Curry', 612.3),
        item('Rice', 200),
      ]);
      await templates
          .createLocal(mark: templates.accountMark(), name: 'Weighed', items: [item('Curry', 500)]);
      await recipes.createLocal(mark: recipes.accountMark(), name: 'Bowl', ingredients: [
        StoredRecipeIngredient(itemName: 'Rice', calories: 200),
        StoredRecipeIngredient(itemName: 'Curry', calories: 612.3),
      ]);
      await recipes.createLocal(mark: recipes.accountMark(), name: 'Plain', ingredients: [
        StoredRecipeIngredient(itemName: 'Rice', calories: 200),
      ]);

      for (final o in options()) {
        expect(await o.onLog('dinner', lunch), isTrue);
      }

      final marks = {
        for (final e in foods.rows.map(FoodEntry.fromRow))
          if (e.startedAt!.isAtSameMomentAs(lunch))
            (e.itemName, e.calories): e.isEstimate,
      };
      expect(marks, {
        ('Curry', 612.3): true,
        ('Rice', 200.0): false,
        ('Curry', 500.0): false,
        ('Bowl', 812.3): true,
        ('Plain', 200.0): false,
      });
    });

    test('an empty saved food reports that nothing was logged', () async {
      await templates.createLocal(mark: templates.accountMark(), name: 'Empty meal');
      await recipes.createLocal(mark: recipes.accountMark(), name: 'Empty recipe');
      for (final o in options()) {
        expect(await o.onLog('lunch', lunch), isFalse);
      }
      expect(foods.rows, isEmpty);
    });

    test('a write that fails throws, for the form to report', () async {
      await templates.createLocal(
          mark: templates.accountMark(),
          name: 'Usual', items: [StoredMealTemplateItem(itemName: 'Oats')]);
      await recipes.createLocal(
          mark: recipes.accountMark(),
          name: 'Chili',
          ingredients: [StoredRecipeIngredient(itemName: 'Beans')]);
      for (final o in options(into: _FullDiskFoods())) {
        await expectLater(
            o.onLog('lunch', lunch), throwsA(isA<FileSystemException>()));
      }
    });

    test('the live options list a meal the moment another open store '
        'restores it', () async {
      final live = LiveSavedFoods(options, [templates, recipes]);
      addTearDown(live.dispose);
      expect(live.value, isEmpty);
      var told = 0;
      live.addListener(() => told++);

      final elsewhere = LocalMealTemplateStore();
      await elsewhere.init(overrideDirectory: templates.dir);
      addTearDown(elsewhere.dispose);
      await elsewhere.installRestored(
        StoredMealTemplate(
          row: {
            'id': 't1',
            'name': 'Race breakfast',
            'item_count': 1,
            'last_modified_at': '2026-12-01T08:00:00Z',
          },
          items: [StoredMealTemplateItem(itemName: 'Oats', calories: 300)],
          syncState: SyncState.synced,
          lastModifiedAt: DateTime.utc(2026, 12, 1, 8),
        ),
        mark: elsewhere.accountMark(),
      );

      expect(told, greaterThan(0));
      expect(live.value.single.name, 'Race breakfast');
      expect(live.value.single.id, 'saved_meal:t1');
    });

    test('only a saved food the trash will keep offers a restore, and the '
        'delete carries what the runner was told', () async {
      addTearDown(() => recentlyDeletedSwitch.debugSet(null, null));
      await templates.replaceFromServer([
        (
          template: {
            'id': 'held',
            'name': 'Usual',
            'last_modified_at': '2026-12-01T10:00:00Z',
          },
          items: const [],
        ),
      ]);
      await templates.createLocal(
          mark: templates.accountMark(),
          name: 'New',
          items: [StoredMealTemplateItem(itemName: 'Oats')]);
      List<SavedFoodOption> asked(ApiClient? api) => savedFoodOptions(
            foods: foods,
            templates: templates,
            recipes: recipes,
            mark: foods.accountMark(),
            l10n: l10n,
            api: api,
          );
      SavedFoodOption named(List<SavedFoodOption> all, String name) =>
          all.singleWhere((o) => o.name == name);

      recentlyDeletedSwitch.debugSet('u1', true);
      expect(named(asked(null), 'Usual').canRestore!(), isFalse);
      final mine = asked(_Me());
      expect(named(mine, 'Usual').canRestore!(), isTrue);
      expect(named(mine, 'New').canRestore!(), isFalse,
          reason: 'it never left this phone');
      recentlyDeletedSwitch.debugSet('u1', false);
      expect(named(mine, 'Usual').canRestore!(), isFalse);

      await named(mine, 'Usual').onDelete!(DeletePromise.restorable);
      expect(
          File('${templates.dir!.path}/held.json').readAsStringSync(),
          contains('"delete_promise":"restorable"'));
      expect(templates.rowsById['held']!.syncState, SyncState.pendingDelete);
    });

    test('delete removes the saved food and leaves the food log alone',
        () async {
      await templates.createLocal(
          mark: templates.accountMark(),
          name: 'Usual', items: [StoredMealTemplateItem(itemName: 'Oats')]);
      await recipes.createLocal(
          mark: recipes.accountMark(),
          name: 'Chili',
          ingredients: [StoredRecipeIngredient(itemName: 'Beans')]);
      final all = options();
      for (final o in all) {
        await o.onLog('lunch', lunch);
        await o.onDelete!(DeletePromise.none);
      }
      expect(templates.templates, isEmpty);
      expect(recipes.recipes, isEmpty);
      expect(foods.rows, hasLength(2));
    });

    test('a delete that cannot be written throws', () async {
      final fullTemplates = _FullDiskTemplates();
      final fullRecipes = _FullDiskRecipes();
      fullTemplates.rowsById['t'] = StoredMealTemplate(
          row: {'id': 't', 'name': 'Usual'},
          items: [],
          syncState: SyncState.synced);
      fullRecipes.rowsById['r'] = StoredRecipe(
          row: {'id': 'r', 'name': 'Chili'},
          ingredients: [],
          syncState: SyncState.synced);
      final all = savedFoodOptions(
          foods: foods,
          templates: fullTemplates,
          recipes: fullRecipes,
          mark: foods.accountMark(),
          l10n: l10n);
      expect(all, hasLength(2));
      for (final o in all) {
        await expectLater(
            o.onDelete!(DeletePromise.none),
            throwsA(isA<FileSystemException>()));
      }
    });
  });

  group('saving one meal', () {
    late BuildContext screen;

    Future<void> host(WidgetTester tester) => tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Builder(builder: (context) {
            screen = context;
            return const SizedBox();
          })),
        ));

    Future<bool> settle(WidgetTester tester, Future<bool> saving) async {
      bool? result;
      unawaited(saving.then((v) => result = v));
      await pumpUntil(tester, () => result != null, describe: 'the save');
      await tester.pumpAndSettle();
      return result!;
    }

    testWidgets('as a saved meal keeps each food as it was', (tester) async {
      await host(tester);
      final saving = saveEntriesAsMeal(screen,
          templates: templates, entries: const [_oats, _coffee]);
      await tester.pumpAndSettle();
      expect(find.text('Save as a meal'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  Usual ');
      await tester.tap(find.text('Save meal'));
      expect(await settle(tester, saving), isTrue);

      final t = templates.templates.single;
      expect(t.name, 'Usual');
      expect(t.mealSlot, 'breakfast');
      expect(t.itemCount, 2);
      expect(t.items.map((it) => it.itemName), ['Oats', 'Coffee']);
      expect(t.items.first.calories, 300);
      expect(t.items.first.proteinG, 10.5);
      expect(t.items.first.carbsG, isNull);
      expect(t.items.first.externalId, 'off:123');
      expect(t.items.last.proteinG, isNull);
    });

    testWidgets('a name past the limit keeps the dialog and the name, from the '
        'button and the keyboard', (tester) async {
      await host(tester);
      final saving = saveEntriesAsMeal(screen,
          templates: templates, entries: const [_oats]);
      await tester.pumpAndSettle();
      final long = 'm' * 121;
      await tester.enterText(find.byType(TextField), long);
      await tester.pump();
      for (final submit in [
        () => tester.tap(find.text('Save meal')),
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      ]) {
        await submit();
        await tester.pump();
        await tester.pump();
        expect(find.text('Too long: 121/120. Shorten the text to continue.'),
            findsOneWidget);
        expect(find.text(long), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
      expect(templates.templates, isEmpty);
      await tester.tap(find.text('Cancel'));
      expect(await settle(tester, saving), isFalse);
    });

    testWidgets('a sign-out while the name is asked for saves nothing and '
        'says so', (tester) async {
      await host(tester);
      final saving = saveEntriesAsMeal(screen,
          templates: templates, entries: const [_oats]);
      await tester.pumpAndSettle();
      var cleared = false;
      unawaited(templates.clear().then((_) => cleared = true));
      await pumpUntil(tester, () => cleared, describe: 'the sign-out');
      await tester.tap(find.text('Save meal'));
      bool? result;
      unawaited(saving.then((v) => result = v));
      await pumpUntil(tester, () => result != null, describe: 'the save');
      await tester.pump();
      expect(result, isFalse);
      expect(find.textContaining('save the meal'), findsOneWidget);
      expect(templates.rowsById, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('as a recipe keeps the servings typed', (tester) async {
      await host(tester);
      final saving = saveEntriesAsRecipe(screen,
          recipes: recipes, entries: const [_oats, _coffee]);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Big pot');
      await tester.enterText(find.byType(TextField).last, '4');
      await tester.pump();
      await tester.tap(find.text('Save recipe'));
      expect(await settle(tester, saving), isTrue);

      final r = recipes.recipes.single;
      expect(r.name, 'Big pot');
      expect(r.servings, 4);
      expect(r.mealSlot, 'breakfast');
      expect(r.ingredients.map((it) => it.quantity), [1, 1]);
      expect(r.ingredients.first.calories, 300);
      expect(r.ingredients.first.fatG, isNull);
      expect(r.ingredients.first.externalId, 'off:123');
    });

    testWidgets('a recipe refuses servings outside 1 to 99', (tester) async {
      await host(tester);
      final saving = saveEntriesAsRecipe(screen,
          recipes: recipes, entries: const [_oats]);
      await tester.pumpAndSettle();
      TextButton save() => tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save recipe'));
      for (final typed in ['0', '100']) {
        await tester.enterText(find.byType(TextField).last, typed);
        await tester.pump();
        expect(find.text('Enter a number of servings between 1 and 99.'),
            findsOneWidget);
        expect(save().onPressed, isNull);
      }
      await tester.enterText(find.byType(TextField).last, '2');
      await tester.pump();
      expect(save().onPressed, isNotNull);
      await tester.tap(find.text('Cancel'));
      expect(await settle(tester, saving), isFalse);
      expect(recipes.recipes, isEmpty);
    });

    testWidgets('a second tap neither opens nor saves a second time',
        (tester) async {
      await host(tester);
      for (final (save, label) in [
        (
          () => saveEntriesAsMeal(screen,
              templates: templates, entries: const [_oats]),
          'Save meal'
        ),
        (
          () => saveEntriesAsRecipe(screen,
              recipes: recipes, entries: const [_oats]),
          'Save recipe'
        ),
      ]) {
        final first = save();
        expect(await save(), isFalse);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text(label));
        expect(await settle(tester, first), isTrue);

        final again = save();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        expect(await settle(tester, again), isFalse);
      }
      expect(templates.templates, hasLength(1));
      expect(recipes.recipes, hasLength(1));
    });

    testWidgets('an empty meal asks nothing', (tester) async {
      await host(tester);
      expect(
          await saveEntriesAsMeal(screen,
              templates: templates, entries: const []),
          isFalse);
      expect(
          await saveEntriesAsRecipe(screen, recipes: recipes, entries: const []),
          isFalse);
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a save that fails says so and can be tried again',
        (tester) async {
      await host(tester);
      final fullTemplates = _FullDiskTemplates();
      final fullRecipes = _FullDiskRecipes();
      for (final (save, label, message) in [
        (
          () => saveEntriesAsMeal(screen,
              templates: fullTemplates, entries: const [_oats]),
          'Save meal',
          'save the meal'
        ),
        (
          () => saveEntriesAsRecipe(screen,
              recipes: fullRecipes, entries: const [_oats]),
          'Save recipe',
          'save the recipe'
        ),
      ]) {
        for (var attempt = 0; attempt < 2; attempt++) {
          bool? result;
          unawaited(save().then((v) => result = v));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
          await tester.pump();
          await pumpUntil(tester, () => result != null, describe: 'the save');
          expect(result, isFalse);
          await tester.pump();
          expect(find.textContaining(message), findsOneWidget);
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        }
      }
    });
  });

  for (final recipe in [false, true]) {
    worstCaseTestWidgets(recipe ? 'Save as recipe' : 'Save as meal',
        (tester, locale) async {
      late BuildContext screen;
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(body: Builder(builder: (context) {
          screen = context;
          return const SizedBox();
        })),
      ));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      unawaited(recipe
          ? saveEntriesAsRecipe(screen,
              recipes: recipes, entries: const [_oats])
          : saveEntriesAsMeal(screen,
              templates: templates, entries: const [_oats]));
      await tester.pumpAndSettle();
      if (recipe) {
        await tester.enterText(find.byType(TextField).last, '100');
        await tester.pumpAndSettle();
      }
      final strings = l10nFor(locale);
      final save = find.text(recipe
          ? strings.nutritionSaveRecipe
          : strings.nutritionSaveTemplate);
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
    });
  }
}
