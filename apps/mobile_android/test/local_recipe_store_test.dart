import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/offline_sync_store.dart';
import '../lib/local_recipe_store.dart';

Future<({LocalRecipeStore store, Directory dir})> _store(String tag) async {
  final dir = Directory.systemTemp.createTempSync('recipe_store_$tag');
  final store = LocalRecipeStore();
  await store.init(overrideDirectory: dir);
  return (store: store, dir: dir);
}

StoredRecipeIngredient _ing(String name, {double? calories, double quantity = 1}) =>
    StoredRecipeIngredient(itemName: name, calories: calories, quantity: quantity);

/// The account's side: a create leaves a row already there alone, as
/// `createRecipe` does, and an edit made there moves its version on.
class _Server extends ApiClient {
  bool down = false;
  bool loseAnswer = false;
  bool readsDown = false;
  final rows = <String, List<String>>{};
  final parents = <String, RecipeRow>{};
  final deletes = <String>[];

  void put(String id, String name, DateTime at, List<String> foods) {
    rows[id] = foods;
    parents[id] = RecipeRow.fromJson({
      'id': id,
      'user_id': 'u',
      'servings': 1,
      'ingredient_count': foods.length,
      'name': name,
      'last_modified_at': at.toIso8601String(),
      'created_at': at.toIso8601String(),
    });
  }

  @override
  Future<RecipeRow> createRecipe({
    String? id,
    required String name,
    double servings = 1,
    String? mealSlot,
    DateTime? lastModifiedAt,
    bool replace = false,
    List<RecipeIngredientInput> ingredients = const [],
  }) async {
    if (down) throw StateError('offline');
    if (replace || !rows.containsKey(id)) {
      put(id!, name, lastModifiedAt!, [for (final it in ingredients) it.itemName]);
    }
    if (loseAnswer) throw const SocketException('answer lost');
    return parents[id]!;
  }

  @override
  Future<({RecipeRow recipe, List<RecipeIngredientRow> ingredients})?> fetchRecipeDetail(
      String id) async {
    if (readsDown) throw const SocketException('offline');
    final row = parents[id];
    if (row == null) return null;
    return (
      recipe: row,
      ingredients: [
        for (final (i, name) in rows[id]!.indexed)
          RecipeIngredientRow.fromJson({
            'id': '$id-$i',
            'recipe_id': id,
            'position': i,
            'quantity': 1,
            'item_name': name,
          }),
      ],
    );
  }

  @override
  Future<void> deleteRecipe(String id) async {
    deletes.add(id);
    rows.remove(id);
    parents.remove(id);
  }
}

void main() {
  test('createLocal mints a v4 UUID + marks pendingCreate, drops blanks',
      () async {
    final f = await _store('create');
    try {
      final r = await f.store.createLocal(
        mark: f.store.accountMark(),
        name: 'Chilli',
        servings: 4,
        mealSlot: 'dinner',
        ingredients: [_ing('Beans', calories: 300), _ing('  '), _ing('Mince')],
      );
      expect(r.id, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(r.syncState, RecipeSyncState.pendingCreate);
      expect(r.ingredients, hasLength(2));
      expect(r.ingredientCount, 2);
      expect(r.servings, 4);
      expect(r.mealSlot, 'dinner');
      expect(f.store.recipes, hasLength(1));
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('createLocal clamps servings below 1 to 1', () async {
    final f = await _store('servings_clamp');
    try {
      final r = await f.store.createLocal(mark: f.store.accountMark(), name: 'X', servings: 0, ingredients: [_ing('Egg')]);
      expect(r.servings, 1);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('recipes reload from disk + sort most-recently-modified first', () async {
    final f = await _store('reload');
    try {
      final a = await f.store.createLocal(mark: f.store.accountMark(), name: 'A', ingredients: [_ing('Beans')]);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final b = await f.store.createLocal(mark: f.store.accountMark(), name: 'B', ingredients: [_ing('Rice')]);
      final reopened = LocalRecipeStore();
      await reopened.init(overrideDirectory: f.dir);
      expect(reopened.recipes.map((r) => r.id), [b.id, a.id]);
      expect(reopened.byId(a.id)!.ingredients.single.itemName, 'Beans');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('ingredient macros + quantity round-trip on disk', () async {
    final f = await _store('roundtrip');
    try {
      final r = await f.store.createLocal(mark: f.store.accountMark(), name: 'Stew', servings: 2, ingredients: [
        StoredRecipeIngredient(
          itemName: 'Mince',
          quantity: 3,
          calories: 640,
          proteinG: 48,
          carbsG: 52,
          fatG: 18,
          externalId: 'off:123',
        ),
      ]);
      final reopened = LocalRecipeStore();
      await reopened.init(overrideDirectory: f.dir);
      final it = reopened.byId(r.id)!.ingredients.single;
      expect(it.quantity, 3);
      expect(it.calories, 640);
      expect(it.proteinG, 48);
      expect(it.externalId, 'off:123');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('deleteLocal on a pendingCreate recipe drops it outright', () async {
    final f = await _store('delete_local');
    try {
      final r = await f.store.createLocal(mark: f.store.accountMark(), name: 'X', ingredients: [_ing('Egg')]);
      await f.store.deleteLocal(r.id);
      expect(f.store.byId(r.id), isNull);
      expect(f.store.recipes, isEmpty);
      expect(f.store.hasPending, isFalse);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('deleteLocal on a synced recipe writes a pendingDelete tombstone',
      () async {
    final f = await _store('delete_synced');
    try {
      await f.store.replaceFromServer([
        (
          recipe: <String, dynamic>{
            'id': 'r-1',
            'name': 'Synced',
            'servings': 2,
            'ingredient_count': 1,
            'last_modified_at': DateTime.utc(2026, 5, 1).toIso8601String(),
            'created_at': DateTime.utc(2026, 5, 1).toIso8601String(),
          },
          ingredients: [_ing('Yogurt')],
        ),
      ]);
      expect(f.store.byId('r-1')!.syncState, RecipeSyncState.synced);
      await f.store.deleteLocal('r-1');
      expect(f.store.byId('r-1'), isNull);
      expect(f.store.hasPending, isTrue);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('replaceFromServer preserves a local pendingCreate', () async {
    final f = await _store('newer_wins');
    try {
      final pending =
          await f.store.createLocal(mark: f.store.accountMark(), name: 'Local', ingredients: [_ing('Toast')]);
      await f.store.replaceFromServer([
        (
          recipe: <String, dynamic>{
            'id': 'r-server',
            'name': 'Server',
            'servings': 1,
            'ingredient_count': 1,
            'last_modified_at': DateTime.utc(2026, 4, 1).toIso8601String(),
            'created_at': DateTime.utc(2026, 4, 1).toIso8601String(),
          },
          ingredients: [_ing('Apple')],
        ),
      ]);
      expect(f.store.byId(pending.id), isNotNull,
          reason: 'pendingCreate preserved across replaceFromServer');
      expect(f.store.byId('r-server'), isNotNull);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('an update left on disk is written in place, and a failed one keeps '
      'the server copy', () async {
    final f = await _store('update_in_place');
    try {
      await f.store.persist(StoredRecipe(
        row: {
          'id': 'x-1',
          'name': 'Chilli',
          'created_at': '2026-04-01T00:00:00.000Z',
          'last_modified_at': '2026-04-02T00:00:00.000Z',
        },
        ingredients: [_ing('Beans'), _ing('Mince')],
        syncState: SyncState.pendingUpdate,
      ));
      final store = LocalRecipeStore();
      await store.init(overrideDirectory: f.dir);
      final server = _Server()
        ..rows['x-1'] = ['Beans']
        ..down = true;

      await store.syncWithServer(server);
      expect(server.rows['x-1'], ['Beans']);
      expect(store.byId('x-1')!.syncState, SyncState.pendingUpdate);

      server.down = false;
      await store.syncWithServer(server);
      expect(server.rows['x-1'], ['Beans', 'Mince']);
      expect(server.deletes, isEmpty);
      expect(store.byId('x-1')!.syncState, SyncState.synced);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  group('a create retried after its answer was lost', () {
    late Directory dir;
    late LocalRecipeStore store;
    late _Server server;
    late String id;

    setUp(() async {
      final f = await _store('lost_answer');
      dir = f.dir;
      store = f.store;
      addTearDown(() => dir.deleteSync(recursive: true));
      server = _Server()..loseAnswer = true;
      id = (await store.createLocal(mark: store.accountMark(), name: 'Chilli', ingredients: [_ing('Beans')]))
          .id;
      await store.syncWithServer(server);
      server.loseAnswer = false;
      expect(store.byId(id)!.syncState, SyncState.pendingCreate);
      expect(server.rows[id], ['Beans']);
    });

    void editElsewhere() => server.put(
        id,
        'Chilli for two',
        store.byId(id)!.lastModifiedAt.add(const Duration(microseconds: 1)),
        ['Beans', 'Rice']);

    test('keeps an edit made elsewhere, and this phone takes it', () async {
      editElsewhere();
      await store.syncWithServer(server);

      expect(server.parents[id]!.name, 'Chilli for two');
      expect(server.rows[id], ['Beans', 'Rice']);

      final reopened = LocalRecipeStore();
      await reopened.init(overrideDirectory: dir);
      for (final s in [store, reopened]) {
        final held = s.byId(id)!;
        expect(held.syncState, SyncState.synced);
        expect(held.name, 'Chilli for two');
        expect(held.ingredients.map((it) => it.itemName), ['Beans', 'Rice']);
        expect(held.lastModifiedAt, server.parents[id]!.lastModifiedAt.toUtc());
      }
    });

    test('holds an edit made elsewhere when this phone\'s clock runs ahead',
        () async {
      server.put(id, 'Chilli for two', DateTime.utc(2020), ['Rice']);
      await store.syncWithServer(server);
      expect(server.rows[id], ['Rice']);
      expect(store.byId(id)!.name, 'Chilli for two');
    });

    test('waits when the account\'s version cannot be read', () async {
      editElsewhere();
      server.readsDown = true;
      await store.syncWithServer(server);
      expect(store.byId(id)!.syncState, SyncState.pendingCreate);
      expect(server.rows[id], ['Beans', 'Rice']);

      server.readsDown = false;
      await store.syncWithServer(server);
      expect(store.byId(id)!.syncState, SyncState.synced);
      expect(store.byId(id)!.name, 'Chilli for two');
    });

    test('is sent once more and settles when nothing was edited', () async {
      server.readsDown = true;
      await store.syncWithServer(server);
      expect(store.byId(id)!.syncState, SyncState.synced);
      expect(server.rows[id], ['Beans']);
    });

    Future<void> editHere() async {
      final held = store.byId(id)!;
      await store.persist(StoredRecipe(
        row: {...held.row, 'name': 'Edited here'},
        ingredients: [_ing('Lentils')],
        syncState: SyncState.pendingUpdate,
      ));
    }

    test('sends an edit made here since', () async {
      await editHere();
      await store.syncWithServer(server);
      expect(server.parents[id]!.name, 'Edited here');
      expect(server.rows[id], ['Lentils']);
      expect(store.byId(id)!.syncState, SyncState.synced);
    });

    test('with an edit on both sides, the one made here goes up', () async {
      editElsewhere();
      await editHere();
      await store.syncWithServer(server);
      expect(server.parents[id]!.name, 'Edited here');
      expect(server.rows[id], ['Lentils']);
    });
  });
}
