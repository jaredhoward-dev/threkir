// What happens on the phone between a refresh's read going out and its answer
// being taken (decisions § 3449): a row sent meanwhile is on the account though
// the answer lacks it, one deleted meanwhile is gone though the answer holds
// it, and unsent work a closed store left in the files is taken up.

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_crossings_store.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gear_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';

final _june = DateTime.utc(2026, 6, 1);
final _july = DateTime.utc(2026, 7, 1);

Map<String, dynamic> _row(String id,
        {String name = 'Row', DateTime? at, DateTime? changedAt}) =>
    {
      'id': id,
      'user_id': 'u1',
      'item_name': name,
      'title': name,
      'name': name,
      'started_at': (at ?? _june).toIso8601String(),
      'last_modified_at': (changedAt ?? _june).toIso8601String(),
      'updated_at': (changedAt ?? _june).toIso8601String(),
      'recorded_at': DateTime.now().toUtc().toIso8601String(),
    };

typedef _Kind = (
  OfflineSyncStore Function(),
  Future<void> Function(OfflineSyncStore, List<Map<String, dynamic>>),
);

final _kinds = <String, _Kind>{
  'gym': (
    LocalGymStore.new,
    (s, rows) => (s as LocalGymStore).replaceFromServer(
        [for (final r in rows) (workout: r, sets: const [])]),
  ),
  'food': (
    LocalFoodStore.new,
    (s, rows) => (s as LocalFoodStore).replaceFromServer(rows),
  ),
  'gear': (
    LocalGearStore.new,
    (s, rows) => (s as LocalGearStore).replaceFromServer(rows),
  ),
  'routines': (
    LocalRoutineStore.new,
    (s, rows) => (s as LocalRoutineStore).replaceFromServer(
        [for (final r in rows) (routine: r, exercises: const [])]),
  ),
  'recipes': (
    LocalRecipeStore.new,
    (s, rows) => (s as LocalRecipeStore).replaceFromServer(
        [for (final r in rows) (recipe: r, ingredients: const [])]),
  ),
  'saved meals': (
    LocalMealTemplateStore.new,
    (s, rows) => (s as LocalMealTemplateStore).replaceFromServer(
        [for (final r in rows) (template: r, items: const [])]),
  ),
  'crossings': (
    LocalCrossingsStore.new,
    (s, rows) => (s as LocalCrossingsStore).replaceFromServer(rows),
  ),
};

SyncEntry _entry(
  OfflineSyncStore store,
  Map<String, dynamic> row,
  SyncState state, {
  DateTime? at,
}) =>
    store.entryFromJson({
      'row': row,
      'sync_state': state.wire,
      'last_modified_at': (at ?? _june).toIso8601String(),
      'sets': const [],
      'exercises': const [],
      'items': const [],
      'ingredients': const [],
    });

Future<SyncEntry> _keep(
  OfflineSyncStore store,
  Map<String, dynamic> row,
  SyncState state, {
  DateTime? at,
}) async {
  final entry = _entry(store, row, state, at: at);
  await store.persist(entry);
  return entry;
}

Future<void> _send(OfflineSyncStore store, String id) =>
    store.markSynced(store.rowsById[id]!);

class _Api extends ApiClient {
  final deleted = <String>[];
  Completer<void>? gate;
  final started = Completer<void>();
  int created = 0;

  @override
  Future<void> deleteGear(String id) async => deleted.add(id);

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
    created++;
    if (!started.isCompleted) started.complete();
    await gate?.future;
    return GearRow.fromJson({
      'id': id,
      'owner_id': 'u1',
      'kind': kind,
      'name': name,
      'created_at': _june.toIso8601String(),
      'updated_at': _june.toIso8601String(),
    });
  }
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('refresh_race'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<T> open<T extends OfflineSyncStore>(T Function() make) async {
    final store = make();
    await store.init(overrideDirectory: dir);
    return store;
  }

  for (final MapEntry(key: name, value: (make, fill)) in _kinds.entries) {
    group('$name:', () {
      test('a row sent while the read is out stays', () async {
        final store = await open(make);
        await fill(store, [_row('old')]);
        await _keep(store, _row('waiting'), SyncState.pendingCreate);

        await store.refreshWith(() async {
          await _send(store, 'waiting');
          await _keep(store, _row('made'), SyncState.pendingCreate);
          await _send(store, 'made');
          return [_row('old')];
        }, (rows) => fill(store, rows));

        expect(store.rowsById.keys, unorderedEquals(['old', 'waiting', 'made']));
        final relaunched = await open(make);
        expect(relaunched.rowsById.keys,
            unorderedEquals(['old', 'waiting', 'made']));
      });

      test('a row sent before the read, and gone from the server, goes',
          () async {
        final store = await open(make);
        await _keep(store, _row('gone'), SyncState.pendingCreate);
        await _send(store, 'gone');

        await store.refreshWith(
            () async => [_row('w1')], (rows) => fill(store, rows));

        expect(store.rowsById.keys, ['w1']);
        expect((await open(make)).rowsById.keys, ['w1']);
      });

      test('a row deleted while the read is out does not come back', () async {
        final store = await open(make);
        await fill(store, [_row('w1'), _row('bin')]);

        await store.refreshWith(() async {
          await store.dropRow('bin');
          return [_row('w1'), _row('bin')];
        }, (rows) => fill(store, rows));

        expect(store.rowsById.keys, ['w1']);
        expect((await open(make)).rowsById.keys, ['w1']);
      });
    });
  }

  group('a row sent while the read is out', () {
    final (make, fill) = _kinds['gym']!;

    test('by another open store is taken, and stays there', () async {
      final first = await open(make);
      final second = await open(make);
      await first.refreshWith(() async {
        await _keep(second, _row('made'), SyncState.pendingCreate);
        await _send(second, 'made');
        return [_row('w1')];
      }, (rows) => fill(first, rows));

      expect(first.rowsById.keys, unorderedEquals(['w1', 'made']));
      expect(second.rowsById.keys, contains('made'));
      expect((await open(make)).rowsById.keys, unorderedEquals(['w1', 'made']));
    });

    test('and then deleted in that other store is not taken', () async {
      final first = await open(make);
      final second = await open(make);
      await first.refreshWith(() async {
        await _keep(second, _row('made'), SyncState.pendingCreate);
        await _send(second, 'made');
        await _keep(second, _row('made'), SyncState.pendingDelete);
        return [_row('w1')];
      }, (rows) => fill(first, rows));

      expect(first.rowsById.keys, ['w1']);
      expect((await open(make)).rowsById['made']!.syncState,
          SyncState.pendingDelete);
    });

    test('is not written after a sign-out', () async {
      final store = await open(make);
      await _keep(store, _row('waiting'), SyncState.pendingCreate);
      await store.refreshWith(() async {
        await _send(store, 'waiting');
        await (await open(make)).clear();
        return [_row('w1')];
      }, (rows) => fill(store, rows));
      expect(store.rowsById, isEmpty);
      expect((await open(make)).rowsById, isEmpty);
    });

    test('and edited since keeps the edit to send', () async {
      final store = await open(make);
      await _keep(store, _row('w1'), SyncState.pendingCreate);
      await store.refreshWith(() async {
        await _send(store, 'w1');
        await _keep(store, _row('w1', name: 'Edited'), SyncState.pendingUpdate,
            at: _july);
        return <Map<String, dynamic>>[];
      }, (rows) => fill(store, rows));
      expect(store.rowsById['w1']!.syncState, SyncState.pendingUpdate);
      expect((store.rowsById['w1'] as StoredGymWorkout).row['title'], 'Edited');
    });

    test('stays over an empty answer, which clears the rest', () async {
      final store = await open(make);
      await fill(store, [_row('old')]);
      await _keep(store, _row('waiting'), SyncState.pendingCreate);
      await store.refreshWith(() async {
        await _send(store, 'waiting');
        return <Map<String, dynamic>>[];
      }, (rows) => fill(store, rows));
      expect(store.rowsById.keys, ['waiting']);
    });

    test('stays inside a full page that has no room for it', () async {
      final store = LocalGymStore();
      await store.init(overrideDirectory: dir);
      final older = DateTime.utc(2026, 1, 1);
      await fill(store, [_row('gone', at: _july), _row('older', at: older)]);
      await store.refreshFromServer(() async {
        await _keep(store, _row('made', at: _july), SyncState.pendingCreate);
        await _send(store, 'made');
        return [(workout: _row('w1'), sets: const [])];
      }, fetchLimit: 1);
      expect(store.rowsById.keys, unorderedEquals(['w1', 'made', 'older']));
    });

    test('goes with the next refresh once the server no longer has it',
        () async {
      final store = await open(make);
      await _keep(store, _row('waiting'), SyncState.pendingCreate);
      await expectLater(
        store.refreshWith<List<Map<String, dynamic>>>(() async {
          await _send(store, 'waiting');
          throw StateError('offline');
        }, (rows) => fill(store, rows)),
        throwsStateError,
      );
      expect(store.rowsById.keys, ['waiting']);
      await store.refreshWith(
          () async => [_row('w1')], (rows) => fill(store, rows));
      expect(store.rowsById.keys, ['w1']);
    });

    test('as an edit is not undone by an answer from before it', () async {
      for (final kind in ['gear', 'food']) {
        final (make, fill) = _kinds[kind]!;
        final store = await open(make);
        await fill(store, [_row('g1')]);
        await store.refreshWith(() async {
          await _keep(store, {..._row('g1'), 'name': 'New', 'item_name': 'New'},
              SyncState.pendingUpdate,
              at: _july);
          await _send(store, 'g1');
          return [_row('g1')];
        }, (rows) => fill(store, rows));
        final row = store.rowsById['g1']!.toJson()['row'] as Map;
        expect(row['name'], 'New', reason: kind);
        await store.clear();
      }
    });
  });

  test('a delete taken back while the read is out does not hide the row',
      () async {
    final (make, fill) = _kinds['gym']!;
    final store = await open(make);
    await _keep(store, _row('w1'), SyncState.pendingDelete);
    await store.refreshWith(() async {
      await store.forgetDelete('w1');
      return [_row('w1')];
    }, (rows) => fill(store, rows));
    expect(store.rowsById['w1']!.syncState, SyncState.synced);
  });

  group('unsent work left in the files by a store that has closed', () {
    Future<LocalGearStore> gear() => open(LocalGearStore.new);

    test('is shown and sent by the store that refreshes', () async {
      final first = await gear();
      final second = await gear();
      final made = await second.createLocal(kind: 'shoe', name: 'Mine');
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById.keys, unorderedEquals(['g1', made.id]));
      expect(first.rowsById[made.id]!.syncState, SyncState.pendingCreate);
      expect(first.isOnlyHere(made.id), isTrue);
      final api = _Api();
      expect(await first.syncWithServer(api), 1);
      expect(api.created, 1);
      expect((await gear()).hasPending, isFalse);
    });

    test('is taken when the answer changes nothing', () async {
      final first = await gear();
      final server = [_row('g1')];
      await first.replaceFromServer(server);
      final second = await gear();
      await second.updateLocal('g1', {'name': 'Edited'});
      second.dispose();

      await first.refreshWith(() async => server, first.replaceFromServer);

      expect(first.rowsById['g1']!.syncState, SyncState.pendingUpdate);
      expect(first.rowsById['g1']!.row['name'], 'Edited');
    });

    test('hides and sends a delete', () async {
      final first = await gear();
      await first.replaceFromServer([_row('g1')]);
      final second = await gear();
      await second.deleteLocal('g1');
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rows, isEmpty);
      final api = _Api();
      await first.syncWithServer(api);
      expect(api.deleted, ['g1']);
      expect((await gear()).rowsById, isEmpty);
    });

    test('is left alone while another open store holds it', () async {
      final first = await gear();
      final second = await gear();
      final made = await second.createLocal(kind: 'shoe', name: 'Mine');

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById.keys, ['g1']);
      expect((await gear()).rowsById.keys, contains(made.id));
    });

    test('is left alone while that store is still sending it', () async {
      final first = await gear();
      final second = await gear();
      final made = await second.createLocal(kind: 'shoe', name: 'Mine');
      final api = _Api()..gate = Completer<void>();
      final drain = second.syncWithServer(api);
      await api.started.future;
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);
      expect(first.rowsById.keys, ['g1']);
      await first.syncWithServer(api);
      expect(api.created, 1);

      api.gate!.complete();
      expect(await drain, 1);
      expect((await gear()).rowsById[made.id]!.syncState, SyncState.synced);
    });

    test('is not written back by a send that outlives a sign-out', () async {
      final first = await gear();
      final second = await gear();
      await second.createLocal(kind: 'shoe', name: 'One');
      await second.createLocal(kind: 'shoe', name: 'Two');
      final api = _Api()..gate = Completer<void>();
      final drain = second.syncWithServer(api);
      await api.started.future;
      second.dispose();
      await first.clear();
      api.gate!.complete();
      await drain;

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(api.created, 1);
      expect(first.rowsById.keys, ['g1']);
      expect((await gear()).rowsById.keys, ['g1']);
    });

    test('does not replace this store\'s own unsent work', () async {
      final first = await gear();
      await first.replaceFromServer([_row('g1')]);
      final second = await gear();
      await first.updateLocal('g1', {'name': 'First'});
      await second.updateLocal('g1', {'name': 'Second'});
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById['g1']!.row['name'], 'First');
      expect((await gear()).rowsById['g1']!.row['name'], 'Second');
    });

    test('is not taken after a sign-out', () async {
      final first = await gear();
      final second = await gear();
      await second.createLocal(kind: 'shoe', name: 'Mine');
      second.dispose();
      await first.refreshWith(() async {
        await first.clear();
        return [_row('g1')];
      }, first.replaceFromServer);
      expect(first.rowsById, isEmpty);
      await first.refreshWith(() async => [_row('g2')], first.replaceFromServer);
      expect(first.rowsById.keys, ['g2']);
    });

    test('is not a delete once that delete has been taken back', () async {
      final first = await gear();
      await first.replaceFromServer([_row('g1')]);
      final second = await gear();
      await second.deleteLocal('g1');
      second.dispose();

      await first.forgetDelete('g1');
      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById['g1']!.syncState, SyncState.synced);
    });
  });
}
