// Several stores can be open over the same files: routine screens each build
// their own, and a store opened later reads an unsent record into an instance
// of its own. These pin what one store's send does to the others, and that
// `syncRowBriefly` waits for a send already under way. Food is the vehicle;
// all of it lives in `OfflineSyncStore`.

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/changed_items.dart';
import '../lib/local_food_store.dart';
import '../lib/offline_sync_store.dart';

/// Holds each write open while [gate] is set, and fails it when the gate
/// completes with an error, as a request whose answer was lost.
class _Api extends ApiClient {
  final List<String> calls = [];
  Completer<void> started = Completer<void>();
  Completer<void>? gate;

  Future<void> _sent(String call) async {
    calls.add(call);
    if (!started.isCompleted) started.complete();
    await gate?.future;
  }

  @override
  Future<FoodLogRow> logFood({
    String? id,
    required DateTime startedAt,
    required String itemName,
    String? mealSlot,
    double? calories,
    double? proteinG,
    double? carbsG,
    double? fatG,
    double? fiberG,
    double? sugarG,
    double? sodiumMg,
    double? saturatedFatG,
    double? cholesterolMg,
    bool isEstimate = false,
    bool isPublic = false,
    String? productRef,
    DateTime? lastModifiedAt,
  }) async {
    await _sent('create:$id');
    final now = DateTime.now().toUtc();
    return FoodLogRow(
      id: id!,
      userId: 'u1',
      startedAt: startedAt,
      itemName: itemName,
      isEstimate: isEstimate,
      loggedByConnector: false,
      isPublic: isPublic,
      lastModifiedAt: lastModifiedAt ?? now,
      createdAt: now,
    );
  }

  @override
  Future<void> updateFoodLog(
    String id, {
    String? itemName,
    String? mealSlot,
    double? calories,
    bool clearCalories = false,
    double? proteinG,
    bool clearProteinG = false,
    double? carbsG,
    bool clearCarbsG = false,
    double? fatG,
    bool clearFatG = false,
    double? fiberG,
    double? sugarG,
    double? sodiumMg,
    double? saturatedFatG,
    double? cholesterolMg,
    bool? isPublic,
    DateTime? lastModifiedAt,
  }) =>
      _sent('update:$id $itemName');

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteFoodLog(String id) => _sent('delete:$id');
}

Map<String, dynamic> _serverRow(String id) => {
      'id': id,
      'user_id': 'u1',
      'started_at': DateTime.utc(2026, 6, 1, 12).toIso8601String(),
      'item_name': 'Porridge',
      'is_public': false,
      'is_estimate': false,
      'logged_by_connector': false,
      'last_modified_at': DateTime.utc(2026, 6, 1).toIso8601String(),
      'created_at': DateTime.utc(2026, 6, 1).toIso8601String(),
    };

void main() {
  late Directory tmp;
  late _Api api;
  late LocalFoodStore first;

  Future<LocalFoodStore> open() async {
    final store = LocalFoodStore();
    await store.init(overrideDirectory: tmp);
    return store;
  }

  String? nameIn(LocalFoodStore store, String id) =>
      store.rowsById[id]?.row['item_name'] as String?;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('store_peers_');
    api = _Api();
    first = await open();
    await first.replaceFromServer([_serverRow('f')]);
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  final asked = ChangeRequest(
    id: 'r',
    itemKind: 'food',
    itemId: 'f',
    action: 'edit',
    status: 'waiting',
  );

  test('an answer waits for a send already under way instead of calling the '
      'edit unsendable', () async {
    await first.updateLocal('f', itemName: 'Mine');
    api.gate = Completer<void>();
    final drain = first.syncWithServer(api);
    await api.started.future;

    final ready = ChangedItems(
      api: api,
      foodStore: first,
      sendWait: const Duration(seconds: 30),
    ).prepare(asked);
    api.gate!.complete();
    expect(await ready, isTrue);
    await drain;
    expect(api.calls, ['update:f Mine']);
    expect(first.rowsById['f']!.syncState, SyncState.synced);
  });

  test('a send that outlasts the wait still answers that it is not sent',
      () async {
    await first.updateLocal('f', itemName: 'Mine');
    api.gate = Completer<void>();
    final drain = first.syncWithServer(api);
    await api.started.future;

    expect(
      await first.syncRowBriefly(api, 'f',
          wait: const Duration(milliseconds: 20)),
      isFalse,
    );
    expect(api.calls, ['update:f Mine'], reason: 'no second send was started');
    api.gate!.complete();
    await drain;
  });

  test('a newer edit saved in another open store during a send is the one '
      'left on disk', () async {
    await first.updateLocal('f', itemName: 'First edit');
    final second = await open();
    api.gate = Completer<void>();
    final drain = first.syncWithServer(api);
    await api.started.future;

    await second.persist(StoredFood(
      row: {..._serverRow('f'), 'item_name': 'Second edit'},
      syncState: SyncState.pendingUpdate,
      lastModifiedAt: DateTime.now().toUtc(),
    ));
    api.gate!.complete();
    await drain;
    await first.debugWritesSettled();

    expect(first.rowsById['f']!.syncState, SyncState.synced);
    expect(nameIn(second, 'f'), 'Second edit');
    final afterKill = await open();
    expect(nameIn(afterKill, 'f'), 'Second edit');
    expect(afterKill.rowsById['f']!.syncState, SyncState.pendingUpdate);
  });

  test('an edit made in another open store during a send is taken up by the '
      'one sending, and sent once', () async {
    await first.updateLocal('f', itemName: 'First edit');
    final second = await open();
    api.gate = Completer<void>();
    final drain = first.syncWithServer(api);
    await api.started.future;

    await second.updateLocal('f', itemName: 'Second edit');
    api.gate!.complete();
    await drain;
    expect(nameIn(first, 'f'), 'Second edit');
    expect(first.rowsById['f']!.syncState, SyncState.pendingUpdate);

    await first.syncWithServer(api);
    await second.syncWithServer(api);
    expect(api.calls, ['update:f First edit', 'update:f Second edit']);
    expect(second.rowsById['f']!.syncState, SyncState.synced);
  });

  test('a newer edit in another open store outlives a delete sent meanwhile',
      () async {
    await first.deleteLocal('f');
    api.gate = Completer<void>();
    final drain = first.syncWithServer(api);
    await api.started.future;

    final second = await open();
    await second.persist(StoredFood(
      row: {..._serverRow('f'), 'item_name': 'Kept'},
      syncState: SyncState.pendingUpdate,
      lastModifiedAt: DateTime.now().toUtc(),
    ));
    api.gate!.complete();
    await drain;
    await first.debugWritesSettled();

    expect(first.rowsById['f'], isNull);
    final afterKill = await open();
    expect(nameIn(afterKill, 'f'), 'Kept');
  });

  test('a row whose create another open store has sent is deleted on the '
      'server too', () async {
    final made = await first.createLocal(
        mark: first.accountMark(),
        startedAt: DateTime.utc(2026, 6, 2), itemName: 'Fresh');
    final second = await open();
    expect(second.isOnlyHere(made.id), isTrue);

    api.gate = Completer<void>();
    final drain = first.syncWithServer(api);
    await api.started.future;
    expect(second.isOnlyHere(made.id), isFalse);

    await second.deleteLocal(made.id);
    expect(second.rowsById[made.id]?.isTombstone, isTrue);
    // The answer to the create is lost.
    api.gate!.completeError(const SocketException('connection lost'));
    await drain;
    api.gate = null;

    await second.syncWithServer(api);
    expect(api.calls, ['create:${made.id}', 'delete:${made.id}']);
    expect(second.rowsById[made.id], isNull);
  });

  test('a delete one store sends is gone from another that held the same '
      'unsent delete, which does not send it again', () async {
    await first.deleteLocal('f');
    final second = await open();
    expect(second.rowsById['f']?.isTombstone, isTrue);

    await first.syncWithServer(api);
    expect(api.calls, ['delete:f']);
    expect(first.rowsById['f'], isNull);
    expect(second.rowsById['f'], isNull);

    await second.syncWithServer(api);
    expect(api.calls, ['delete:f']);
    expect((await open()).rowsById['f'], isNull);
  });
}
