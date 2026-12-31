import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/deleted_items.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';

/// The server's side of a delete: what is live, what is in the trash, and
/// every call that reached it, in order.
class _Server extends ApiClient {
  bool on = true;
  bool? answersSwitch;
  Object? moveError;
  Object? eraseError;
  Object? removeError;
  final live = <String>{'a'};
  final trash = <String>{};
  final calls = <String>[];
  int asked = 0;
  String? runner = 'u1';

  @override
  String? get userId => runner;

  @override
  Future<bool?> recentlyDeletedOn() async {
    asked++;
    return answersSwitch;
  }

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    calls.add('move $kind');
    if (moveError case final e?) throw e;
    if (!on) return TrashMove.off;
    if (!live.remove(id)) return TrashMove.notFound;
    trash.add(id);
    return TrashMove.moved;
  }

  @override
  Future<void> deleteFromTrash(String kind, String id) async {
    calls.add('erase $kind');
    if (eraseError case final e?) throw e;
    trash.remove(id);
  }

  Future<void> _remove(String id) async {
    calls.add('remove');
    if (removeError case final e?) throw e;
    live.remove(id);
  }

  @override
  Future<void> deleteFoodLog(String id) => _remove(id);
  @override
  Future<void> deleteGymWorkout(String id) => _remove(id);
  @override
  Future<void> deleteGymRoutine(String id) => _remove(id);
  @override
  Future<void> deleteMealTemplate(String id) => _remove(id);
  @override
  Future<void> deleteRecipe(String id) => _remove(id);
  @override
  Future<void> requireGymRoutineGone(String id) async {
    if (live.contains(id)) throw GymRoutineDeleteRefused(id);
  }
}

const _stamp = '2027-01-09T10:00:00Z';

typedef _Kind = ({
  OfflineSyncStore Function() open,
  Future<void> Function(OfflineSyncStore, List<String>) fromServer,
  Future<void> Function(OfflineSyncStore, DeletePromise) delete,
});

final _kinds = <DeletedItemKind, _Kind>{
  DeletedItemKind.gymWorkout: (
    open: LocalGymStore.new,
    fromServer: (s, ids) => (s as LocalGymStore).replaceFromServer([
          for (final id in ids)
            (
              workout: {
                'id': id,
                'started_at': _stamp,
                'last_modified_at': _stamp,
              },
              sets: const [],
            ),
        ]),
    delete: (s, p) => (s as LocalGymStore).deleteLocal('a', promise: p),
  ),
  DeletedItemKind.food: (
    open: LocalFoodStore.new,
    fromServer: (s, ids) => (s as LocalFoodStore).replaceFromServer([
          for (final id in ids)
            {
              'id': id,
              'item_name': 'Porridge',
              'started_at': _stamp,
              'last_modified_at': _stamp,
            },
        ]),
    delete: (s, p) => (s as LocalFoodStore).deleteLocal('a', promise: p),
  ),
  DeletedItemKind.gymRoutine: (
    open: LocalRoutineStore.new,
    fromServer: (s, ids) => (s as LocalRoutineStore).replaceFromServer([
          for (final id in ids)
            (
              routine: {
                'id': id,
                'title': 'Push day',
                'last_modified_at': _stamp,
              },
              exercises: const [],
            ),
        ]),
    delete: (s, p) => (s as LocalRoutineStore).deleteLocal('a', promise: p),
  ),
  DeletedItemKind.savedMeal: (
    open: LocalMealTemplateStore.new,
    fromServer: (s, ids) => (s as LocalMealTemplateStore).replaceFromServer([
          for (final id in ids)
            (
              template: {
                'id': id,
                'name': 'Race breakfast',
                'last_modified_at': _stamp,
              },
              items: const [],
            ),
        ]),
    delete: (s, p) =>
        (s as LocalMealTemplateStore).deleteLocal('a', promise: p),
  ),
  DeletedItemKind.recipe: (
    open: LocalRecipeStore.new,
    fromServer: (s, ids) => (s as LocalRecipeStore).replaceFromServer([
          for (final id in ids)
            (
              recipe: {
                'id': id,
                'name': 'Rice bowl',
                'servings': 2,
                'last_modified_at': _stamp,
              },
              ingredients: const [],
            ),
        ]),
    delete: (s, p) => (s as LocalRecipeStore).deleteLocal('a', promise: p),
  ),
};

void main() {
  for (final MapEntry(key: kind, value: k) in _kinds.entries) {
    group(kind.wire, () {
      late Directory dir;
      late _Server server;
      late OfflineSyncStore store;

      setUp(() async {
        dir = await Directory.systemTemp.createTemp('trash_deletes_');
        server = _Server();
        store = k.open();
        await store.init(overrideDirectory: dir);
        await k.fromServer(store, ['a']);
      });
      tearDown(() => dir.delete(recursive: true));

      Future<OfflineSyncStore> relaunch() async {
        final next = k.open();
        await next.init(overrideDirectory: dir);
        return next;
      }

      test('goes to the trash when it is sent, however late', () async {
        await k.delete(store, DeletePromise.none);
        expect(server.calls, isEmpty);

        final later = await relaunch();
        expect(await later.syncWithServer(server), 1);
        expect(server.calls, ['move ${kind.wire}']);
        expect(server.trash, {'a'});
        expect(later.wentToTrash('a'), isTrue);
        expect(later.hasPending, isFalse);
      });

      test('is the permanent delete it always was while the switch is off',
          () async {
        server.on = false;
        await k.delete(store, DeletePromise.none);
        await store.syncWithServer(server);
        expect(server.calls, ['move ${kind.wire}', 'remove']);
        expect(server.live, isEmpty);
        expect(store.wentToTrash('a'), isFalse);
      });

      test('chosen for good stays for good, after a relaunch too', () async {
        await k.delete(store, DeletePromise.forGood);
        final later = await relaunch();
        // Another phone put it in the trash meanwhile.
        server
          ..live.clear()
          ..trash.add('a');
        await later.syncWithServer(server);
        expect(server.calls, ['erase ${kind.wire}', 'remove']);
        expect(server.live, isEmpty);
        expect(server.trash, isEmpty);
        expect(later.hasPending, isFalse);
      });

      group('promised as restorable', () {
        late List<(DeletedItemKind, String)> told;
        setUp(() {
          told = [];
          OfflineSyncStore.onDeleteNotKept = (k, name) => told.add((k, name));
          addTearDown(() => OfflineSyncStore.onDeleteNotKept = null);
        });

        test('goes to the trash like any other', () async {
          await k.delete(store, DeletePromise.restorable);
          await (await relaunch()).syncWithServer(server);
          expect(server.trash, {'a'});
          expect(told, isEmpty);
        });

        test('is put back, never deleted, once there is no trash', () async {
          final was = store.rowsById['a']!.toJson();
          await k.delete(store, DeletePromise.restorable);
          server.on = false;

          final later = await relaunch();
          expect(await later.syncWithServer(server), 0);
          expect(server.calls, ['move ${kind.wire}']);
          expect(server.live, {'a'});
          expect(later.rowsById['a']!.toJson(), was,
              reason: 'its clock too, or a newer copy would lose to it');
          expect(told, hasLength(1));
          expect(told.single.$1, kind);

          // Nothing is left to send, now or after another start.
          expect(later.hasPending, isFalse);
          await later.syncWithServer(server);
          final again = await relaunch();
          await again.syncWithServer(server);
          expect(server.calls, hasLength(1));
          expect(told, hasLength(1));
          expect(again.rowsById['a']!.toJson(), was);
        });

        test('another open store over the same files shows it again too',
            () async {
          await k.delete(store, DeletePromise.restorable);
          final other = await relaunch();
          server.on = false;
          await store.syncWithServer(server);
          expect(other.rowsById['a']!.syncState, SyncState.synced);
          await other.syncWithServer(server);
          expect(server.calls, hasLength(1));
        });

        test('keeps its word when putting it back cannot be written', () async {
          await k.delete(store, DeletePromise.restorable);
          server.on = false;
          // A directory in the way of the rename fails the write.
          final file = File('${dir.path}/a.json');
          final bytes = file.readAsStringSync();
          file.deleteSync();
          Directory('${file.path}/x').createSync(recursive: true);
          await store.syncWithServer(server);
          expect(store.rowsById['a']!.isTombstone, isTrue);
          Directory(file.path).deleteSync(recursive: true);
          file.writeAsStringSync(bytes);

          await store.syncWithServer(server);
          expect(server.calls, isNot(contains('remove')));
          expect(store.rowsById['a']!.syncState, SyncState.synced);
          expect(told, hasLength(1));
        });
      });

      test('a tombstone from an older build promised nothing', () async {
        await k.delete(store, DeletePromise.restorable);
        final file = File('${dir.path}/a.json');
        final json = jsonDecode(file.readAsStringSync()) as Map
          ..remove('delete_promise')
          ..remove('before_delete');
        file.writeAsStringSync(jsonEncode(json));
        server.on = false;
        await (await relaunch()).syncWithServer(server);
        expect(server.calls, ['move ${kind.wire}', 'remove']);
      });

      test('a failed move waits, and never deletes the item for good',
          () async {
        server.moveError = StateError('timeout');
        await k.delete(store, DeletePromise.none);
        expect(await store.syncWithServer(server), 0);
        expect(server.calls, ['move ${kind.wire}']);
        expect(server.live, {'a'});
        expect(store.hasPending, isTrue);

        server.moveError = null;
        await store.syncWithServer(server);
        expect(server.trash, {'a'});
        expect(store.hasPending, isFalse);
      });

      test('a failed delete for good waits as one', () async {
        for (final fail in [
          () => server.eraseError = StateError('down'),
          () => server.removeError = StateError('down'),
        ]) {
          fail();
          await k.delete(store, DeletePromise.forGood);
          expect(await store.syncWithServer(server), 0);
          expect(store.hasPending, isTrue);
          server
            ..eraseError = null
            ..removeError = null;
        }
        await store.syncWithServer(server);
        expect(server.calls, isNot(contains('move ${kind.wire}')));
        expect(server.live, isEmpty);
      });

      test('two phones deleting it, or one deleting what is in the trash, end '
          'quietly', () async {
        await k.delete(store, DeletePromise.none);
        server
          ..live.clear()
          ..trash.add('a');
        expect(await store.syncWithServer(server), 1);
        expect(store.hasPending, isFalse);
        expect(server.trash, {'a'});
        expect(store.wentToTrash('a'), isFalse);
      });

      test('restored on another device, it comes back here', () async {
        await k.delete(store, DeletePromise.none);
        await store.syncWithServer(server);
        expect(store.rowsById, isEmpty);

        await k.fromServer(store, ['a']);
        expect(store.rowsById['a']?.syncState, SyncState.synced);
        expect(store.wentToTrash('a'), isFalse);

        // And deleting it again is a new choice.
        server.live.add('a');
        await k.delete(store, DeletePromise.forGood);
        await store.syncWithServer(server);
        expect(server.trash, isEmpty);
      });
    });
  }

  test('a workout never sent has nothing to move', () async {
    final dir = await Directory.systemTemp.createTemp('trash_unsent_');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalGymStore();
    await store.init(overrideDirectory: dir);
    final w = await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2027));
    expect(store.isOnlyHere(w.id), isTrue);
    expect(store.isOnServer(w.id), isFalse);

    await store.deleteLocal(w.id);
    final server = _Server();
    expect(await store.syncWithServer(server), 0);
    expect(server.calls, isEmpty);
  });

  test('an edit still waiting when the food was deleted is sent once it is back',
      () async {
    final dir = await Directory.systemTemp.createTemp('trash_edit_');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalFoodStore();
    await store.init(overrideDirectory: dir);
    await _kinds[DeletedItemKind.food]!.fromServer(store, ['a']);
    await store.updateLocal('a', itemName: 'Oats');
    final was = store.rowsById['a']!.toJson();
    expect(store.rowsById['a']!.syncState, SyncState.pendingUpdate);
    await store.deleteLocal('a', promise: DeletePromise.restorable);
    await store.syncWithServer(_Server()..on = false);
    expect(store.rowsById['a']!.toJson(), was);
  });

  test('a routine put back keeps the version its unsent edit was made on',
      () async {
    final dir = await Directory.systemTemp.createTemp('trash_routine_edit_');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalRoutineStore();
    await store.init(overrideDirectory: dir);
    await _kinds[DeletedItemKind.gymRoutine]!.fromServer(store, ['a']);
    await store.updateLocal(store.byId('a')!,
        mark: store.accountMark(),
        title: 'Pull day',
        exercises: [
          StoredRoutineExercise(
              exerciseName: 'Row', exerciseKey: 'row', sets: const []),
        ]);
    final was = store.rowsById['a']!.toJson();
    expect(was['base_modified_at'], _stamp);
    await store.deleteLocal('a', promise: DeletePromise.restorable);
    await store.syncWithServer(_Server()..on = false);
    expect(store.rowsById['a']!.toJson(), was);
  });

  test('a routine the trash cannot take because it is still there comes back',
      () async {
    final dir = await Directory.systemTemp.createTemp('trash_refused_');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalRoutineStore();
    await store.init(overrideDirectory: dir);
    await _kinds[DeletedItemKind.gymRoutine]!.fromServer(store, ['a']);
    await store.deleteLocal('a');
    await store.syncWithServer(_NotMine());
    expect(store.byId('a')?.syncState, SyncState.synced);
  });

  group('RecentlyDeletedSwitch', () {
    test('keeps the last answer, asks at most once in a while, and forgets it '
        'for another runner', () async {
      final known = RecentlyDeletedSwitch((api) => api.recentlyDeletedOn());
      final server = _Server();
      await known.ask(server);
      expect(known.onFor('u1'), isNull, reason: 'no answer is not "off"');

      server.answersSwitch = true;
      await known.ask(server);
      expect(known.onFor('u1'), isTrue);
      await known.ask(server);
      expect(server.asked, 2);

      expect(known.onFor('u2'), isNull);
      expect(known.onFor(null), isNull);
      known.sawOff();
      expect(known.onFor('u1'), isFalse);
    });

    test('an answer that arrives after signing out is dropped', () async {
      final known = RecentlyDeletedSwitch((api) => api.recentlyDeletedOn());
      final server = _Server()..answersSwitch = true;
      final asking = known.ask(server);
      server.runner = 'u2';
      await asking;
      expect(known.onFor('u1'), isNull);
      expect(known.onFor('u2'), isNull);
    });
  });

  test('only the stores send these deletes, and only through sendDelete', () {
    final raw = RegExp(
        r'\.(deleteFoodLog|deleteGymWorkout|discardGymSession|deleteGymRoutine|deleteSessionPlan)\(');
    final found = <String>{};
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      for (final line in f.readAsLinesSync()) {
        if (!raw.hasMatch(line) || line.contains('permanently: ')) continue;
        found.add('${f.path}: ${line.trim()}');
      }
    }
    expect(found, isEmpty);
  });
}

class _NotMine extends _Server {
  @override
  Future<TrashMove> moveToTrash(String kind, String id) async =>
      TrashMove.notFound;
}
