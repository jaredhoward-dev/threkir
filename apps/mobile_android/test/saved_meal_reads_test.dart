// A read of the saved meals or recipes is all of them, so one it lacks was
// deleted elsewhere and leaves the phone (decisions § NUM-PAGES).

import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/saved_meal_reads.dart';

final _start = DateTime.utc(2026, 6, 1);

/// Holds [changedAt], each saved meal's or recipe's last change by its id.
class _Api extends ApiClient {
  final Map<String, DateTime> changedAt = {};
  bool refused = false;

  /// Runs once the answer is settled, before the phone has it.
  Future<void> Function()? whileOut;

  @override
  String? get userId => 'u1';

  Future<List<T>> _answer<T>(T Function(String id) row) async {
    final rows = [for (final id in changedAt.keys) row(id)];
    await whileOut?.call();
    if (refused) throw const SocketException('no network');
    return rows;
  }

  @override
  Future<List<({MealTemplateRow template, List<MealTemplateItemRow> items})>>
      fetchAllMealTemplates() => _answer((id) => (
            template: MealTemplateRow(
              id: id,
              userId: 'u1',
              name: id,
              itemCount: 1,
              lastModifiedAt: changedAt[id]!,
              createdAt: _start,
            ),
            items: [
              MealTemplateItemRow(
                  id: '$id-1', templateId: id, position: 0, itemName: 'Oats'),
            ],
          ));

  @override
  Future<List<({RecipeRow recipe, List<RecipeIngredientRow> ingredients})>>
      fetchAllRecipes() => _answer((id) => (
            recipe: RecipeRow(
              id: id,
              userId: 'u1',
              name: id,
              servings: 1,
              ingredientCount: 1,
              lastModifiedAt: changedAt[id]!,
              createdAt: _start,
            ),
            ingredients: [
              RecipeIngredientRow(
                  id: '$id-1',
                  recipeId: id,
                  position: 0,
                  itemName: 'Oats',
                  quantity: 1),
            ],
          ));
}

void main() {
  final kinds = <String,
      (
    OfflineSyncStore Function(),
    Future<bool> Function(ApiClient, OfflineSyncStore),
    List<String> Function(SyncEntry),
  )>{
    'saved meals': (
      LocalMealTemplateStore.new,
      (api, s) => readSavedMeals(api, s as LocalMealTemplateStore, () => false),
      (row) => [
            for (final i in (row as StoredMealTemplate).items) i.itemName,
          ],
    ),
    'recipes': (
      LocalRecipeStore.new,
      (api, s) => readSavedRecipes(api, s as LocalRecipeStore, () => false),
      (row) => [for (final i in (row as StoredRecipe).ingredients) i.itemName],
    ),
  };

  for (final MapEntry(key: kind, value: (open, read, foods))
      in kinds.entries) {
    group(kind, () {
      late Directory dir;
      late OfflineSyncStore store;
      late _Api api;

      Future<SyncEntry> keep(String id, SyncState state) async {
        final row = store.entryFromJson({
          'row': {
            'id': id,
            'name': id,
            'last_modified_at': _start.toIso8601String(),
          },
          'sync_state': state.wire,
          'last_modified_at': _start.toIso8601String(),
          'items': const [],
          'ingredients': const [],
        });
        await store.persist(row);
        return row;
      }

      setUp(() async {
        dir = Directory.systemTemp.createTempSync('saved_meal_reads');
        store = open();
        await store.init(overrideDirectory: dir);
        api = _Api();
        api.changedAt.addAll({
          for (var i = 0; i < 250; i++) 'm$i': _start.add(Duration(days: i)),
        });
        expect(await read(api, store), isTrue);
      });

      tearDown(() => dir.deleteSync(recursive: true));

      test('past the hundredth reach the phone with their foods', () {
        expect(store.rowsById, hasLength(250));
        for (final row in store.rowsById.values) {
          expect(foods(row), ['Oats']);
        }
      });

      test('the oldest deleted elsewhere goes, for good', () async {
        api.changedAt.remove('m0');
        expect(await read(api, store), isTrue);
        final reopened = open();
        await reopened.init(overrideDirectory: dir);
        for (final s in [store, reopened]) {
          expect(s.rowsById, hasLength(249));
          expect(s.rowsById.keys, isNot(contains('m0')));
        }
      });

      test('a read that fails takes nothing away', () async {
        api.changedAt.clear();
        api.refused = true;
        expect(await read(api, store), isFalse);
        expect(store.rowsById, hasLength(250));
      });

      test('one made here and sent while the read was out stays', () async {
        api.changedAt.remove('m0');
        api.whileOut = () async =>
            store.markSynced(await keep('made', SyncState.pendingCreate));
        expect(await read(api, store), isTrue);
        expect(store.rowsById.keys, contains('made'));
        expect(store.rowsById.keys, isNot(contains('m0')));
        final reopened = open();
        await reopened.init(overrideDirectory: dir);
        expect(reopened.rowsById.keys, contains('made'));
      });

      test('work still to be sent is kept, whatever the answer holds',
          () async {
        await keep('mine', SyncState.pendingCreate);
        await keep('m3', SyncState.pendingDelete);
        expect(await read(api, store), isTrue);
        expect(store.rowsById['mine']!.syncState, SyncState.pendingCreate);
        expect(store.rowsById['m3']!.syncState, SyncState.pendingDelete);
      });
    });
  }
}
