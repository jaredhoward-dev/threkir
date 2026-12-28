// What a store that has closed leaves behind (decisions § 3457): nothing a
// sign-out cannot reach, and no unsent work another store writes over.

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_food_store.dart';
import '../lib/local_gear_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';

final _june = DateTime.utc(2026, 6, 1);

Map<String, dynamic> _row(String id, {String name = 'Row', DateTime? at}) => {
      'id': id,
      'user_id': 'u1',
      'kind': 'shoe',
      'name': name,
      'title': name,
      'item_name': name,
      'started_at': _june.toIso8601String(),
      'last_modified_at': (at ?? _june).toIso8601String(),
      'updated_at': _june.toIso8601String(),
      'created_at': _june.toIso8601String(),
    };

Future<void> _keep(
  OfflineSyncStore store,
  String name,
  SyncState state, {
  DateTime? at,
}) =>
    store.persist(store.entryFromJson({
      'row': _row('g1', name: name, at: at),
      'sync_state': state.wire,
      'last_modified_at': (at ?? _june).toIso8601String(),
      'sets': const [],
      'exercises': const [],
    }));

class _Api extends ApiClient {
  final calls = <String>[];
  Completer<void> started = Completer<void>();
  Completer<void>? gate;

  Future<void> _sent(String call) async {
    calls.add(call);
    if (!started.isCompleted) started.complete();
    await gate?.future;
  }

  @override
  Future<GearRow> createGear({
    required String kind,
    required String name,
    String? id,
    String? brand,
    String? model,
    DateTime? purchasedAt,
    int? targetDistanceM,
    String? notes,
  }) async {
    await _sent('create $name');
    return GearRow.fromJson({..._row(id!, name: name), 'owner_id': 'u1'});
  }

  @override
  Future<void> updateGear(
    String id, {
    String? name,
    String? brand,
    String? model,
    DateTime? purchasedAt,
    DateTime? retiredAt,
    bool clearRetiredAt = false,
    int? targetDistanceM,
    String? notes,
  }) =>
      _sent('update $name');

  @override
  Future<void> deleteGear(String id) => _sent('delete $id');
}

/// The account keeps the first create of an entry and answers with it.
class _FoodApi extends ApiClient {
  FoodLogRow? held;
  Completer<void> started = Completer<void>();
  Completer<void>? gate;
  final updates = <String?>[];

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
    held ??= FoodLogRow(
      id: id!,
      userId: 'u1',
      startedAt: startedAt,
      itemName: itemName,
      isEstimate: isEstimate,
      loggedByConnector: false,
      isPublic: isPublic,
      lastModifiedAt: lastModifiedAt!,
      createdAt: _june,
    );
    if (!started.isCompleted) started.complete();
    await gate?.future;
    return held!;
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
  }) async =>
      updates.add(itemName);
}

void main() {
  late Directory dir;
  late _Api api;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('closed_store_');
    api = _Api();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<T> open<T extends OfflineSyncStore>(T store) async {
    await store.init(overrideDirectory: dir);
    return store;
  }

  Future<LocalGearStore> gear() => open(LocalGearStore());

  /// What a relaunch finds: a new store reads the files and nothing else.
  Future<SyncEntry?> onDisk(OfflineSyncStore fresh, [String id = 'g1']) async =>
      (await open(fresh)).rowsById[id];

  String? named(SyncEntry? entry) =>
      (entry?.toJson()['row'] as Map?)?['name'] as String?;

  group('a store that closes', () {
    test('while a save waits for its drain leaves nothing past a sign-out',
        () async {
      final screen = await gear();
      await screen.createLocal(mark: screen.accountMark(), kind: 'shoe', name: 'One');
      api.gate = Completer<void>();
      final drain = screen.syncWithServer(api);
      await api.started.future;
      final later = await screen.createLocal(mark: screen.accountMark(), kind: 'shoe', name: 'Two');
      final brief = screen.syncRowBriefly(api, later.id);
      screen.dispose();

      final first = api.gate!;
      api
        ..gate = Completer<void>()
        ..started = Completer<void>();
      first.complete();
      await drain;
      await api.started.future;
      expect(api.calls, ['create One', 'create Two']);

      await (await gear()).clear();
      api.gate!.complete();
      await brief;

      expect(dir.listSync(), isEmpty);
    });

    test('while a refresh is out leaves nothing past a sign-out', () async {
      final screen = await gear();
      final answer = Completer<List<Map<String, dynamic>>>();
      final refresh =
          screen.refreshWith(() => answer.future, screen.replaceFromServer);
      screen.dispose();
      await (await gear()).clear();
      answer.complete([_row('g1')]);

      expect(await refresh, isNull);
      expect(dir.listSync(), isEmpty);
    });

    test('sends nothing more, and the next store sends its work', () async {
      final screen = await open(LocalRoutineStore());
      final made = await screen.createLocal(mark: screen.accountMark(), title: 'Push day');
      final tab = LocalRoutineStore();
      screen.dispose();
      expect(await screen.syncWithServer(api), 0);
      expect(await screen.syncRowBriefly(api, made.id), isFalse);

      await open(tab);
      expect(tab.byId(made.id)!.syncState, SyncState.pendingCreate);
      expect(tab.isOnlyHere(made.id), isTrue);
    });

    test('keeps going to the end of work it was held open for', () async {
      final screen = await gear();
      final saved = Completer<void>();
      final work = screen.holdOpen(() async {
        await saved.future;
        await screen.createLocal(mark: screen.accountMark(), kind: 'shoe', name: 'Mine');
        return screen.syncWithServer(api);
      });
      screen.dispose();
      saved.complete();

      expect(await work, 1);
      expect(await screen.holdOpen(() => screen.syncWithServer(api)), 0);
      expect(OfflineSyncStore.debugNotClosed(dir.path.split('/').last),
          isEmpty);
    });

    group('leaves unsent work that another store', () {
      late LocalGearStore app;
      late LocalGearStore other;
      late LocalGearStore screen;

      setUp(() async {
        app = await gear();
        other = await gear();
        screen = await gear();
        await screen.createLocal(
            mark: screen.accountMark(), kind: 'shoe', name: 'Left');
      });

      test('sends in its next drain, once, with no refresh before it',
          () async {
        expect(app.hasPending, isFalse);
        screen.dispose();
        expect((app.hasPending, app.pendingCount), (true, 1));

        expect(await app.syncWithServer(api), 1);

        expect(api.calls, ['create Left']);
        expect(named(app.rowsById.values.single), 'Left');
        expect((app.hasPending, other.hasPending), (false, false));
        expect(await app.syncWithServer(api), 0);
        expect(await other.syncWithServer(api), 0);
        expect(api.calls, hasLength(1));
      });

      test('is not what a row reads as while its sent state is being written',
          () async {
        final settled = <(bool, int)>[];
        var done = false;
        final sending =
            screen.syncWithServer(api).whenComplete(() => done = true);
        while (!done) {
          if (screen.rowsById.values.single.syncState == SyncState.synced) {
            settled.add((screen.hasPending, app.pendingCount));
          }
          await Future<void>.delayed(Duration.zero);
        }
        expect(await sending, 1);
        expect(settled, isNotEmpty);
        expect(settled.toSet(), {(false, 0)});
      });

      test('is sent once when two stores drain together', () async {
        screen.dispose();
        final sent = await Future.wait(
            [app.syncWithServer(api), other.syncWithServer(api)]);
        expect(sent.fold(0, (a, b) => a + b), 1);
        expect(api.calls, ['create Left']);
      });

      test('leaves alone while its own send is still out', () async {
        api.gate = Completer<void>();
        final sending = screen.syncWithServer(api);
        await api.started.future;
        screen.dispose();

        expect(app.hasPending, isFalse);
        expect(await app.syncWithServer(api), 0);
        api.gate!.complete();
        expect(await sending, 1);
        expect(api.calls, ['create Left']);
        expect(app.hasPending, isFalse);
      });

      test('never sends for the account that signs in next', () async {
        screen.dispose();
        final clearing = app.clear();
        expect(await app.syncWithServer(api), 0);
        await clearing;
        expect(await app.syncWithServer(api), 0);
        expect(api.calls, isEmpty);
        expect(app.hasPending, isFalse);
      });
    });

    test('takes a late write, made on the row as the files have it', () async {
      final screen = await gear();
      await screen.replaceFromServer([_row('g1', name: 'Old')]);
      final app = await gear();
      screen.dispose();
      await app.updateLocal('g1', {'name': 'New'});

      screen.addListener(() {});
      await screen.updateLocal('g1', {'brand': 'Late'});

      final row = app.rowsById['g1']!.row;
      expect((row['name'], row['brand']), ('New', 'Late'));
      expect(named(await onDisk(LocalGearStore())), 'New');
    });
  });

  group('unsent work a closed store left is not written over by', () {
    late LocalGearStore app;

    /// Two versions nobody has sent, the closed store's the later in the file
    /// though its clock, set back meanwhile, says otherwise.
    Future<void> bothEdited({
      SyncState mine = SyncState.pendingUpdate,
      SyncState left = SyncState.pendingUpdate,
    }) async {
      app = await gear();
      final closing = await gear();
      await _keep(app, 'Mine', mine, at: _june.add(const Duration(days: 2)));
      await _keep(closing, 'Left', left, at: _june);
      closing.dispose();
    }

    Future<void> expectLeft() async {
      expect(named(app.rowsById['g1']), 'Left');
      final kept = await onDisk(LocalGearStore());
      expect((named(kept), kept?.syncState), ('Left', SyncState.pendingUpdate));
    }

    test('a send, which it then follows', () async {
      await bothEdited();
      await app.syncWithServer(api);
      await expectLeft();
      await app.syncWithServer(api);
      expect(api.calls, ['update Mine', 'update Left']);
      expect(app.hasPending, isFalse);
    });

    test('a delete sent before it', () async {
      await bothEdited(mine: SyncState.pendingDelete);
      await app.syncWithServer(api);
      expect(api.calls, ['delete g1']);
      await expectLeft();
    });

    test('a restore', () async {
      await bothEdited(mine: SyncState.synced);
      final other = await gear();
      other.rowsById['g1'] = app.rowsById['g1']!;
      await app.installRestored(
          StoredGear(row: _row('g1'), syncState: SyncState.synced), mark: app.accountMark());
      await expectLeft();
    });

    test('a row found gone', () async {
      await bothEdited(mine: SyncState.synced);
      final other = await gear();
      other.rowsById['g1'] = app.rowsById['g1']!;
      await app.dropGone('g1');
      expect(other.rowsById, isEmpty);
      await expectLeft();
    });

    test('a delete taken back', () async {
      await bothEdited(mine: SyncState.pendingDelete);
      await app.forgetDelete('g1');
      await expectLeft();
    });

    test('an edit, which is laid on it', () async {
      await bothEdited(mine: SyncState.synced);
      await app.updateLocal('g1', {'brand': 'Mine'});
      final kept = await onDisk(LocalGearStore()) as StoredGear;
      expect((kept.row['name'], kept.row['brand']), ('Left', 'Mine'));
    });

    test('a backup', () async {
      app = await gear();
      final closing = await gear();
      await _keep(closing, 'Left', SyncState.pendingUpdate);
      closing.dispose();
      expect(
        await app.restoreFromBackup([
          {'row': _row('g1', name: 'Archived')},
        ], mark: app.accountMark()),
        0,
      );
      await expectLeft();
    });
  });

  test('a peer that held the edit just sent takes the later one too', () async {
    final app = await gear();
    await _keep(app, 'Mine', SyncState.pendingUpdate);
    final peer = await gear();
    api.gate = Completer<void>();
    final drain = app.syncWithServer(api);
    await api.started.future;
    final closing = await gear();
    await _keep(closing, 'Left', SyncState.pendingUpdate);
    closing.dispose();
    api.gate!.complete();
    await drain;
    await peer.syncWithServer(api);
    expect(api.calls, ['update Mine', 'update Left']);
    expect(app.hasPending, isFalse);
  });

  group('a create sent while another store left a later version', () {
    test('is followed by that version as an edit', () async {
      final food = await open(LocalFoodStore());
      final at = _june.add(const Duration(hours: 1));
      await _keep(food, 'Porridge', SyncState.pendingCreate, at: at);
      final server = _FoodApi()..gate = Completer<void>();
      final drain = food.syncWithServer(server);
      await server.started.future;
      final closing = await open(LocalFoodStore());
      await _keep(closing, 'Porridge and honey', SyncState.pendingCreate,
          at: at.add(const Duration(hours: 1)));
      closing.dispose();
      server.gate!.complete();
      await drain;

      expect(food.isOnlyHere('g1'), isFalse);
      final relaunched = await open(LocalFoodStore());
      expect(relaunched.isOnlyHere('g1'), isFalse);
      await food.syncWithServer(server);
      expect(server.updates, ['Porridge and honey']);
      expect(food.hasPending, isFalse);
    });

    test('says so in the file before it leaves', () async {
      final app = await gear();
      await _keep(app, 'Mine', SyncState.pendingCreate);
      final closing = await gear();
      await _keep(closing, 'Left', SyncState.pendingCreate);
      closing.dispose();
      api.gate = Completer<void>();
      final drain = app.syncWithServer(api);
      await api.started.future;

      final killed = await gear();
      expect(named(killed.rowsById['g1']), 'Left');
      expect(killed.isOnlyHere('g1'), isFalse);
      killed.dispose();
      api.gate!.complete();
      await drain;
    });

    test('says so on a retry too, for a version left since the first attempt',
        () async {
      final app = await gear();
      await _keep(app, 'Mine', SyncState.pendingCreate);
      api.gate = Completer<void>();
      final failing = app.syncWithServer(api);
      await api.started.future;
      api.gate!.completeError(const SocketException('offline'));
      await failing;

      final closing = await gear();
      await _keep(closing, 'Left', SyncState.pendingCreate);
      closing.dispose();
      api
        ..started = Completer<void>()
        ..gate = Completer<void>();
      final retry = app.syncWithServer(api);
      await api.started.future;

      final killed = await gear();
      expect(named(killed.rowsById['g1']), 'Left');
      expect(killed.isOnlyHere('g1'), isFalse);
      killed.dispose();
      api.gate!.complete();
      await retry;
    });

    test('is what a routine or a workout is then an edit of', () {
      final sentAt = _june.toIso8601String();
      Map<String, dynamic> record(String name) => {
            'row': _row('g1', name: name),
            'sync_state': 'pending_create',
            'last_modified_at': sentAt,
          };
      final routines = LocalRoutineStore();
      expect(
        routines
            .laidOverSent(routines.entryFromJson(record('Left')),
                routines.entryFromJson(record('Mine')))
            .baseModifiedAt,
        sentAt,
      );
      final gym = LocalGymStore();
      expect(
        gym
            .laidOverSent(gym.entryFromJson(record('Left')),
                gym.entryFromJson(record('Mine')))
            .editedSinceSent,
        isTrue,
      );
      expect(
        gym
            .laidOverSent(
                gym.entryFromJson({...record('Left'), 'restored': true}),
                gym.entryFromJson(record('Mine')))
            .restored,
        isTrue,
        reason: 'a restored workout must not bring removed sets back',
      );
    });
  });
}
