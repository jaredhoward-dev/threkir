// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/backup.dart';
import '../lib/local_run_store.dart';
import '../lib/run_deletion.dart';
import '../lib/sync_service.dart' show drainPendingDeletes;

const _me = 'me';

Run _run(String id) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      source: RunSource.app,
    );

/// A server whose deletes answer when the test says so.
class _Server extends ApiClient {
  final Map<String, Completer<void>> gates = {};
  final List<String> asked = [];
  Set<String> holds = {};
  Object? ownersError;
  Object? deleteError;
  Future<void> Function(String id)? onDelete;

  @override
  String? get userId => _me;

  @override
  Future<Map<String, String>> fetchRunOwners(Iterable<String> ids) async {
    if (ownersError case final e?) throw e;
    return {
      for (final id in ids)
        if (holds.contains(id)) id: _me,
    };
  }

  Future<void> _delete(String id) async {
    asked.add(id);
    await onDelete?.call(id);
    await gates[id]?.future;
    if (deleteError case final e?) throw e;
  }

  @override
  Future<void> deleteRun(Run run) => _delete(run.id);

  @override
  Future<void> deleteRunById(String runId) => _delete(runId);
}

/// A time limit that runs out when the test says so.
class _HeldTimer implements Timer {
  _HeldTimer(this._callback);

  final void Function() _callback;

  @override
  bool isActive = true;

  @override
  int tick = 0;

  @override
  void cancel() => isActive = false;

  void fire() {
    isActive = false;
    _callback();
  }
}

void main() {
  late Directory dir;
  late LocalRunStore store;
  late _Server api;

  Future<LocalRunStore> open() async {
    final s = LocalRunStore()..currentUserIdProvider = () => _me;
    await s.init(overrideDirectory: dir);
    return s;
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('run_deletion_');
    store = await open();
    api = _Server();
    await store.saveManyFromRemote([_run('a'), _run('b')]);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const soon = Duration(milliseconds: 1);

  /// The run is parked by a sync and the runner taps Keep.
  Future<void> parkAndKeep(String id) async {
    await store.parkDeletedElsewhere(id);
    expect(await store.keepDeletedElsewhere(id), isNotNull);
  }

  Future<void> expectKept(String id) async {
    for (final s in [store, await open()]) {
      expect(s.hasRun(id), isTrue);
      expect(s.unsyncedRuns.map((r) => r.id), contains(id));
      expect(s.pendingRemoteDeleteIds, isNot(contains(id)));
    }
  }

  group('Delete, leave, parked, Keep, then the first request', () {
    for (final ids in const [
      ['a'],
      ['a', 'b'],
    ]) {
      final path = ids.length == 1 ? 'one run' : 'in bulk';

      test('succeeds: the run stays ($path)', () async {
        api.gates['a'] = Completer();
        final deleting = deleteRunsEverywhere(api, store, ids);
        await pumpEventQueue();
        await parkAndKeep('a');
        expect(store.unsyncedRuns, isEmpty,
            reason: 'pushed now, the request still out would delete it');
        expect((await BackupService.runsOnlyHere(store)).map((r) => r.id),
            contains('a'));
        api.gates['a']!.complete();
        final out = await deleting;
        expect(out.kept, {'a'});
        expect(out.deleted, {...ids}..remove('a'));
        await expectKept('a');
      });

      test('fails: nothing is queued ($path)', () async {
        api
          ..gates['a'] = Completer()
          ..deleteError = const SocketException('offline');
        final deleting = deleteRunsEverywhere(api, store, ids);
        await pumpEventQueue();
        await parkAndKeep('a');
        api.gates['a']!.complete();
        final out = await deleting;
        expect(out.queued, {...ids}..remove('a'));
        await expectKept('a');
      });

      test('times out: nothing is queued, and it is not pushed until the '
          'request ends ($path)', () async {
        api.gates['a'] = Completer();
        late _HeldTimer limit;
        final deleting = runZoned(
          () => deleteRunsEverywhere(api, store, ids,
              timeout: const Duration(minutes: 1)),
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              if (duration != const Duration(minutes: 1)) {
                return parent.createTimer(zone, duration, callback);
              }
              return limit = _HeldTimer(callback);
            },
          ),
        );
        await pumpEventQueue();
        await parkAndKeep('a');
        limit.fire();
        final out = await deleting;
        expect(out.deleted, isEmpty);
        expect(out.queued, {...ids}..remove('a'));
        expect(store.unsyncedRuns, isEmpty);
        var told = 0;
        store.addListener(() => told++);
        api.gates['a']!.complete();
        await pumpEventQueue();
        expect(told, greaterThan(0), reason: 'the sync looks again');
        await expectKept('a');
      });

      test('timed out before the Keep: the queued delete is withdrawn ($path)',
          () async {
        api.gates['a'] = Completer();
        final out =
            await deleteRunsEverywhere(api, store, ids, timeout: soon);
        expect(out.queued, {...ids});
        await parkAndKeep('a');
        expect(store.unsyncedRuns, isEmpty);
        api.gates['a']!.complete();
        await pumpEventQueue();
        await expectKept('a');
      });
    }
  });

  test('Keep counts from the tap, before its files are read', () async {
    api.gates['a'] = Completer();
    final deleting = deleteRunsEverywhere(api, store, ['a']);
    await pumpEventQueue();
    await store.parkDeletedElsewhere('a');
    await store.chooseKeep('a');
    api.gates['a']!.complete();
    expect((await deleting).kept, {'a'});
    expect(store.blockedReason('a'), RunPushBlockReason.deletedElsewhere);
    expect(await store.keepDeletedElsewhere('a'), isNotNull);
  });

  test('a Delete after a Keep still deletes', () async {
    await parkAndKeep('a');
    expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
    expect(store.hasRun('a'), isFalse);
  });

  test('parked while the request was out, with no Keep: it goes', () async {
    api
      ..gates['a'] = Completer()
      ..deleteError = const SocketException('offline');
    final deleting = deleteRunsEverywhere(api, store, ['a']);
    await pumpEventQueue();
    await store.parkDeletedElsewhere('a');
    api.gates['a']!.complete();
    expect((await deleting).deleted, {'a'});
    expect(store.pendingRemoteDeleteIds, isEmpty);
  });

  test('after one timeout the rest are queued without being asked', () async {
    api.gates['a'] = Completer();
    final out =
        await deleteRunsEverywhere(api, store, ['a', 'b'], timeout: soon);
    expect(out.queued, {'a', 'b'});
    expect(api.asked, ['a']);
    expect(store.debugPendingRemoteDeleteOwner('b'), _me);
    api.gates['a']!.complete();
  });

  group('Delete on a run deleted elsewhere', () {
    setUp(() => store.parkDeletedElsewhere('a'));

    test('still gone there: only the copy here goes', () async {
      expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
      expect(api.asked, isEmpty);
    });

    test('back in the account: deleted there too', () async {
      api.holds = {'a'};
      expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
      expect(api.asked, ['a']);
    });

    test('back in the account and that delete fails: queued', () async {
      api
        ..holds = {'a'}
        ..deleteError = const SocketException('offline');
      expect((await deleteRunsEverywhere(api, store, ['a'])).queued, {'a'});
      expect(store.hasRun('a'), isTrue);
    });

    test('offline: only the copy here goes, and nothing is queued', () async {
      api.ownersError = const SocketException('offline');
      expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
      expect(api.asked, isEmpty);
      expect(store.pendingRemoteDeleteIds, isEmpty);
    });
  });

  group('the background task, with its own store,', () {
    late LocalRunStore other;
    setUp(() async {
      await store.markPendingRemoteDelete('a', ownerUserId: _me);
      await store.parkDeletedElsewhere('a');
      other = await open();
      expect(other.pendingRemoteDeleteIds, {'a'}, reason: 'precondition');
    });

    test('does not send a delete Keep withdrew', () async {
      await store.keepDeletedElsewhere('a');
      await drainPendingDeletes(api, other);
      expect(api.asked, isEmpty);
      await expectKept('a');
    });

    test('does not remove a run kept while its request was out', () async {
      api.onDelete = (_) async => store.keepDeletedElsewhere('a');
      await drainPendingDeletes(api, other);
      await expectKept('a');
    });

    test('does not write the withdrawn delete back', () async {
      await store.keepDeletedElsewhere('a');
      await other.markPendingRemoteDelete('b', ownerUserId: _me);
      expect((await open()).pendingRemoteDeleteIds, {'b'});
    });

    test('a delete asked for again after it was withdrawn is kept', () async {
      await store.keepDeletedElsewhere('a');
      await other.remoteDeleteStands('a');
      await other.markPendingRemoteDelete('a', ownerUserId: _me);
      expect((await open()).pendingRemoteDeleteIds, {'a'});
    });
  });

  test('no screen settles a run delete by itself', () {
    for (final file in Directory('lib/screens')
        .listSync(recursive: true)
        .whereType<File>()) {
      expect(
        RegExp(r'runStore\s*\.(delete|markPendingRemoteDelete|'
                r'markManyPendingRemoteDelete)\(|api\s*\.deleteRun\(')
            .hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path}: use deleteRunsEverywhere, which checks for a '
            'Keep made since',
      );
    }
  });
}
