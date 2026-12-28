import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/offline_sync_store.dart';
import '../lib/local_meal_template_store.dart';

Future<({LocalMealTemplateStore store, Directory dir})> _store(String tag) async {
  final dir = Directory.systemTemp.createTempSync('meal_template_store_$tag');
  final store = LocalMealTemplateStore();
  await store.init(overrideDirectory: dir);
  return (store: store, dir: dir);
}

StoredMealTemplateItem _item(String name, {double? calories, String? slot}) =>
    StoredMealTemplateItem(itemName: name, calories: calories, mealSlot: slot);

/// The account's side: a create leaves a row already there alone, as
/// `createMealTemplate` does, and an edit made there moves its version on.
class _Server extends ApiClient {
  bool down = false;
  bool loseAnswer = false;
  bool readsDown = false;
  final rows = <String, List<String>>{};
  final parents = <String, MealTemplateRow>{};
  final deletes = <String>[];

  void put(String id, String name, DateTime at, List<String> foods) {
    rows[id] = foods;
    parents[id] = MealTemplateRow.fromJson({
      'id': id,
      'user_id': 'u',
      'item_count': foods.length,
      'name': name,
      'last_modified_at': at.toIso8601String(),
      'created_at': at.toIso8601String(),
    });
  }

  @override
  Future<MealTemplateRow> createMealTemplate({
    String? id,
    required String name,
    String? mealSlot,
    DateTime? lastModifiedAt,
    bool replace = false,
    List<MealTemplateItemInput> items = const [],
  }) async {
    if (down) throw StateError('offline');
    if (replace || !rows.containsKey(id)) {
      put(id!, name, lastModifiedAt!, [for (final it in items) it.itemName]);
    }
    if (loseAnswer) throw const SocketException('answer lost');
    return parents[id]!;
  }

  @override
  Future<({MealTemplateRow template, List<MealTemplateItemRow> items})?> fetchMealTemplateDetail(
      String id) async {
    if (readsDown) throw const SocketException('offline');
    final row = parents[id];
    if (row == null) return null;
    return (
      template: row,
      items: [
        for (final (i, name) in rows[id]!.indexed)
          MealTemplateItemRow.fromJson({
            'id': '$id-$i',
            'template_id': id,
            'position': i,
            'item_name': name,
          }),
      ],
    );
  }

  @override
  Future<void> deleteMealTemplate(String id) async {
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
      final t = await f.store.createLocal(
        mark: f.store.accountMark(),
        name: 'Pre-run breakfast',
        mealSlot: 'breakfast',
        items: [_item('Oats', calories: 300), _item('  '), _item('Banana')],
      );
      expect(t.id, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(t.syncState, MealTemplateSyncState.pendingCreate);
      expect(t.items, hasLength(2));
      expect(t.itemCount, 2);
      expect(t.mealSlot, 'breakfast');
      expect(f.store.templates, hasLength(1));
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('templates reload from disk + sort most-recently-modified first',
      () async {
    final f = await _store('reload');
    try {
      final a = await f.store.createLocal(mark: f.store.accountMark(), name: 'A', items: [_item('Oats')]);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final b = await f.store.createLocal(mark: f.store.accountMark(), name: 'B', items: [_item('Rice')]);
      final reopened = LocalMealTemplateStore();
      await reopened.init(overrideDirectory: f.dir);
      expect(reopened.templates.map((t) => t.id), [b.id, a.id]);
      expect(reopened.byId(a.id)!.items.single.itemName, 'Oats');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('item macros + slot round-trip on disk', () async {
    final f = await _store('roundtrip');
    try {
      final t = await f.store.createLocal(mark: f.store.accountMark(), name: 'Lunch', items: [
        StoredMealTemplateItem(
          itemName: 'Chicken bowl',
          mealSlot: 'lunch',
          calories: 640,
          proteinG: 48,
          carbsG: 52,
          fatG: 18,
          externalId: 'off:123',
        ),
      ]);
      final reopened = LocalMealTemplateStore();
      await reopened.init(overrideDirectory: f.dir);
      final it = reopened.byId(t.id)!.items.single;
      expect(it.mealSlot, 'lunch');
      expect(it.calories, 640);
      expect(it.proteinG, 48);
      expect(it.externalId, 'off:123');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('deleteLocal on a pendingCreate template drops it outright', () async {
    final f = await _store('delete_local');
    try {
      final t = await f.store.createLocal(mark: f.store.accountMark(), name: 'X', items: [_item('Egg')]);
      await f.store.deleteLocal(t.id);
      expect(f.store.byId(t.id), isNull);
      expect(f.store.templates, isEmpty);
      expect(f.store.hasPending, isFalse);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('deleteLocal on a synced template writes a pendingDelete tombstone',
      () async {
    final f = await _store('delete_synced');
    try {
      await f.store.replaceFromServer([
        (
          template: <String, dynamic>{
            'id': 't-1',
            'name': 'Synced',
            'item_count': 1,
            'last_modified_at': DateTime.utc(2026, 5, 1).toIso8601String(),
            'created_at': DateTime.utc(2026, 5, 1).toIso8601String(),
          },
          items: [_item('Yogurt')],
        ),
      ]);
      expect(f.store.byId('t-1')!.syncState, MealTemplateSyncState.synced);
      await f.store.deleteLocal('t-1');
      expect(f.store.byId('t-1'), isNull);
      expect(f.store.hasPending, isTrue);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('replaceFromServer preserves a local pendingCreate', () async {
    final f = await _store('newer_wins');
    try {
      final pending =
          await f.store.createLocal(mark: f.store.accountMark(), name: 'Local', items: [_item('Toast')]);
      await f.store.replaceFromServer([
        (
          template: <String, dynamic>{
            'id': 't-server',
            'name': 'Server',
            'item_count': 1,
            'last_modified_at': DateTime.utc(2026, 4, 1).toIso8601String(),
            'created_at': DateTime.utc(2026, 4, 1).toIso8601String(),
          },
          items: [_item('Apple')],
        ),
      ]);
      expect(f.store.byId(pending.id), isNotNull,
          reason: 'pendingCreate preserved across replaceFromServer');
      expect(f.store.byId('t-server'), isNotNull);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('a write before init() refuses loudly and leaves no in-memory row',
      () async {
    final store = LocalMealTemplateStore();
    await expectLater(
      store.createLocal(mark: store.accountMark(), name: 'Never saved', items: [_item('Oats')]),
      throwsA(isA<StateError>().having((e) => e.message, 'message',
          allOf(contains('local_meal_template_store'), contains('init()')))),
    );
    expect(store.templates, isEmpty,
        reason: 'a row that could never reach disk must not appear saved');
  });

  test('rewriteAll before init() refuses instead of returning silently',
      () async {
    final store = LocalMealTemplateStore();
    await expectLater(
      store.rewriteAll(),
      throwsA(isA<StateError>().having((e) => e.message, 'message',
          allOf(contains('local_meal_template_store'), contains('init()')))),
    );
    expect(store.rowsById, isEmpty);
  });

  test('replaceFromServer before init() leaves the resident rows alone',
      () async {
    final f = await _store('replace_gate');
    try {
      final local =
          await f.store.createLocal(mark: f.store.accountMark(), name: 'Local', items: [_item('Toast')]);
      f.store.dir = null;
      await expectLater(
        f.store.replaceFromServer([
          (
            template: <String, dynamic>{
              'id': 't-server',
              'name': 'Server',
              'item_count': 1,
              'last_modified_at': DateTime.utc(2026, 4, 1).toIso8601String(),
              'created_at': DateTime.utc(2026, 4, 1).toIso8601String(),
            },
            items: [_item('Apple')],
          ),
        ]),
        throwsA(isA<StateError>().having((e) => e.message, 'message',
            contains('replaceFromServer'))),
      );
      expect(f.store.rowsById.keys, [local.id],
          reason: 'a cache fill that cannot reach disk must not half-replace '
              'the resident rows');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  test('an update left on disk is written in place, and a failed one keeps '
      'the server copy', () async {
    final f = await _store('update_in_place');
    try {
      await f.store.persist(StoredMealTemplate(
        row: {
          'id': 'x-1',
          'name': 'Chilli',
          'created_at': '2026-04-01T00:00:00.000Z',
          'last_modified_at': '2026-04-02T00:00:00.000Z',
        },
        items: [_item('Beans'), _item('Mince')],
        syncState: SyncState.pendingUpdate,
      ));
      final store = LocalMealTemplateStore();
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
    late LocalMealTemplateStore store;
    late _Server server;
    late String id;

    setUp(() async {
      final f = await _store('lost_answer');
      dir = f.dir;
      store = f.store;
      addTearDown(() => dir.deleteSync(recursive: true));
      server = _Server()..loseAnswer = true;
      id = (await store.createLocal(mark: store.accountMark(), name: 'Chilli', items: [_item('Beans')]))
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

      final reopened = LocalMealTemplateStore();
      await reopened.init(overrideDirectory: dir);
      for (final s in [store, reopened]) {
        final held = s.byId(id)!;
        expect(held.syncState, SyncState.synced);
        expect(held.name, 'Chilli for two');
        expect(held.items.map((it) => it.itemName), ['Beans', 'Rice']);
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
      await store.persist(StoredMealTemplate(
        row: {...held.row, 'name': 'Edited here'},
        items: [_item('Lentils')],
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
