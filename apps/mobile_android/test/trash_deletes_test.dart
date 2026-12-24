import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/deleted_items.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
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
  Future<void> requireGymRoutineGone(String id) async {
    if (live.contains(id)) throw GymRoutineDeleteRefused(id);
  }
}

const _stamp = '2027-01-09T10:00:00Z';

typedef _Kind = ({
  OfflineSyncStore Function() open,
  Future<void> Function(OfflineSyncStore, List<String>) fromServer,
  Future<void> Function(OfflineSyncStore, bool forGood) delete,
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
    delete: (s, g) => (s as LocalGymStore).deleteLocal('a', forGood: g),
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
    delete: (s, g) => (s as LocalFoodStore).deleteLocal('a', forGood: g),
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
    delete: (s, g) => (s as LocalRoutineStore).deleteLocal('a', forGood: g),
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
        await k.delete(store, false);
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
        await k.delete(store, false);
        await store.syncWithServer(server);
        expect(server.calls, ['move ${kind.wire}', 'remove']);
        expect(server.live, isEmpty);
        expect(store.wentToTrash('a'), isFalse);
      });

      test('chosen for good stays for good, after a relaunch too', () async {
        await k.delete(store, true);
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

      test('a failed move waits, and never deletes the item for good',
          () async {
        server.moveError = StateError('timeout');
        await k.delete(store, false);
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
          await k.delete(store, true);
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
        await k.delete(store, false);
        server
          ..live.clear()
          ..trash.add('a');
        expect(await store.syncWithServer(server), 1);
        expect(store.hasPending, isFalse);
        expect(server.trash, {'a'});
        expect(store.wentToTrash('a'), isFalse);
      });

      test('restored on another device, it comes back here', () async {
        await k.delete(store, false);
        await store.syncWithServer(server);
        expect(store.rowsById, isEmpty);

        await k.fromServer(store, ['a']);
        expect(store.rowsById['a']?.syncState, SyncState.synced);
        expect(store.wentToTrash('a'), isFalse);

        // And deleting it again is a new choice.
        server.live.add('a');
        await k.delete(store, true);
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
    final w = await store.createLocal(startedAt: DateTime.utc(2027));
    expect(store.isOnlyHere(w.id), isTrue);
    expect(store.isOnServer(w.id), isFalse);

    await store.deleteLocal(w.id);
    final server = _Server();
    expect(await store.syncWithServer(server), 0);
    expect(server.calls, isEmpty);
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
        r'\.(deleteFoodLog|deleteGymWorkout|deleteGymRoutine|deleteSessionPlan)\(');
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
    // An edited routine is replaced under its own id, which is not a delete.
    expect(found, {
      'lib/local_routine_store.dart: await api.deleteGymRoutine(stored.id);',
    });
  });
}

class _NotMine extends _Server {
  @override
  Future<TrashMove> moveToTrash(String kind, String id) async =>
      TrashMove.notFound;
}
