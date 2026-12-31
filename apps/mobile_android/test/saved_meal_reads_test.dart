// A read of the saved meals or recipes brings the newest hundred. What it left
// out is not deleted (decisions § 3628).

import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/saved_meal_reads.dart';

final _start = DateTime.utc(2026, 6, 1);

/// Holds [changedAt], each saved meal's or recipe's last change by its id, and
/// answers for it newest first, then by id from the end.
class _Api extends ApiClient {
  final Map<String, DateTime> changedAt = {};

  /// Deleted between the list and the read of its foods.
  final Set<String> noDetail = {};

  @override
  String? get userId => 'u1';

  List<String> _newest(int limit) => (changedAt.keys.toList()
        ..sort((a, b) {
          final byChange = changedAt[b]!.compareTo(changedAt[a]!);
          return byChange != 0 ? byChange : b.compareTo(a);
        }))
      .take(limit)
      .toList();

  MealTemplateRow _template(String id) => MealTemplateRow(
        id: id,
        userId: 'u1',
        name: id,
        itemCount: 0,
        lastModifiedAt: changedAt[id]!,
        createdAt: _start,
      );

  RecipeRow _recipe(String id) => RecipeRow(
        id: id,
        userId: 'u1',
        name: id,
        servings: 1,
        ingredientCount: 0,
        lastModifiedAt: changedAt[id]!,
        createdAt: _start,
      );

  @override
  Future<List<MealTemplateRow>> fetchMealTemplates({int limit = 100}) async =>
      [for (final id in _newest(limit)) _template(id)];

  @override
  Future<({MealTemplateRow template, List<MealTemplateItemRow> items})?>
      fetchMealTemplateDetail(String id) async => noDetail.contains(id)
          ? null
          : (template: _template(id), items: const <MealTemplateItemRow>[]);

  @override
  Future<List<RecipeRow>> fetchRecipes({int limit = 100}) async =>
      [for (final id in _newest(limit)) _recipe(id)];

  @override
  Future<({RecipeRow recipe, List<RecipeIngredientRow> ingredients})?>
      fetchRecipeDetail(String id) async => noDetail.contains(id)
          ? null
          : (recipe: _recipe(id), ingredients: const <RecipeIngredientRow>[]);
}

void main() {
  final kinds = <String,
      (
    OfflineSyncStore Function(),
    Future<bool> Function(ApiClient, OfflineSyncStore),
  )>{
    'saved meals': (
      LocalMealTemplateStore.new,
      (api, s) => readSavedMeals(api, s as LocalMealTemplateStore, () => false),
    ),
    'recipes': (
      LocalRecipeStore.new,
      (api, s) => readSavedRecipes(api, s as LocalRecipeStore, () => false),
    ),
  };

  for (final MapEntry(key: kind, value: (open, read)) in kinds.entries) {
    group(kind, () {
      late Directory dir;
      late OfflineSyncStore store;
      late _Api api;

      setUp(() async {
        dir = Directory.systemTemp.createTempSync('saved_meal_reads');
        store = open();
        await store.init(overrideDirectory: dir);
        api = _Api();
        api.changedAt.addAll({
          'old': _start,
          'same': _start.add(const Duration(days: 1)),
          for (var i = 0; i < 98; i++) 'm$i': _start.add(Duration(days: 2 + i)),
        });
        expect(await read(api, store), isTrue);
        expect(store.rowsById, hasLength(100));
      });

      tearDown(() => dir.deleteSync(recursive: true));

      test('past the hundredth stay, and one deleted in reach goes', () async {
        api.changedAt
          ..remove('m50')
          ..addAll({
            for (var i = 0; i < 3; i++)
              'new$i': _start.add(Duration(days: 200 + i)),
          });
        expect(await read(api, store), isTrue);
        expect(store.rowsById.keys, containsAll(['old', 'same', 'new2']));
        expect(store.rowsById.keys, isNot(contains('m50')));

        final reopened = open();
        await reopened.init(overrideDirectory: dir);
        expect(reopened.rowsById.keys, contains('old'));
      });

      test('changed at the same moment as the hundredth stay', () async {
        api.changedAt['twin'] = api.changedAt['same']!;
        api.changedAt['new'] = _start.add(const Duration(days: 200));
        expect(await read(api, store), isTrue);
        expect(store.rowsById.keys, containsAll(['twin', 'same']));
      });

      test('changed on the account take its version, however old the copy here',
          () async {
        final changed = _start.add(const Duration(days: 200));
        api.changedAt['old'] = changed;
        api.changedAt['new'] = changed;
        expect(await read(api, store), isTrue);
        expect(store.rowsById['old']!.lastModifiedAt, changed);
        expect(store.rowsById.keys, contains('same'));
      });

      test('past the hundredth stay when one of it has just been deleted',
          () async {
        api.changedAt['new'] = _start.add(const Duration(days: 200));
        api.noDetail.add('m50');
        expect(await read(api, store), isTrue);
        expect(store.rowsById.keys, contains('old'));
        expect(store.rowsById.keys, isNot(contains('m50')));
      });

      test('a read short of a hundred is all of them', () async {
        api.changedAt.removeWhere((id, _) => id != 'm1');
        expect(await read(api, store), isTrue);
        expect(store.rowsById.keys, ['m1']);
      });
    });
  }
}
