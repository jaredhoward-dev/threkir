// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/backup.dart';
import '../lib/deleted_items.dart';
import '../lib/local_run_store.dart';
import '../lib/run_delete_log.dart';
import '../lib/run_deletion.dart';
import '../lib/run_notice_log.dart';
import '../lib/runs_csv_export.dart';
import '../lib/sync_service.dart' show SyncService, drainPendingDeletes;

const _me = 'me';

Run _run(String id) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      source: RunSource.app,
    );

/// The account: [holds] is what it has. A delete is two steps, as the real one
/// is several; [gates] holds the second back until the test opens it.
class _Server extends ApiClient {
  Set<String> holds = {};
  final Map<String, Completer<void>> gates = {};
  final List<String> asked = [];
  final List<String> uploaded = [];
  String? session = _me;
  Object? ownersError;
  Object? deleteError;
  Future<void> Function(String id)? onDelete;

  /// The last request reaches the server although the runner has moved on.
  bool lateDelivery = false;

  @override
  String? get userId => session;

  /// Recently deleted for runs: its switch, and what is in it.
  bool trashOn = false;
  final Set<String> trash = {};
  final List<String> forGood = [];
  Object? moveError;

  /// Moves that find the run changed since its stamp was read.
  int changes = 0;
  void Function(String id)? onMove;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    expect(kind, 'run');
    onMove?.call(id);
    if (moveError case final e?) throw e;
    if (!trashOn) return TrashMove.off;
    await gates[id]?.future;
    if (changes > 0) {
      changes--;
      return TrashMove.changed;
    }
    if (session != _me || !holds.remove(id)) return TrashMove.notFound;
    trash.add(id);
    return TrashMove.moved;
  }

  @override
  Future<void> deleteFromTrash(String kind, String id) async {
    forGood.add(id);
    trash.remove(id);
  }

  @override
  Future<Map<String, String>> fetchRunOwners(Iterable<String> ids) async {
    if (ownersError case final e?) throw e;
    return {
      for (final id in ids)
        if (holds.contains(id)) id: _me,
    };
  }

  final List<String> filesTaken = [];

  @override
  Future<void> removeFilesWithoutRun(Iterable<String> runIds) async =>
      filesTaken.addAll(runIds);

  @override
  Future<void> deleteRunById(String runId,
      {bool Function()? stillWanted}) async {
    final user = session;
    void step() {
      if (session != user) throw RunDeleteRefusedException(runId);
      if (stillWanted?.call() == false) throw const RunDeleteWithdrawnException();
    }

    step();
    asked.add(runId);
    await onDelete?.call(runId);
    await gates[runId]?.future;
    if (deleteError case final e?) throw e;
    if (!lateDelivery) step();
    // Row security: another account's delete removes nothing.
    if (session == _me) holds.remove(runId);
  }

  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async {
    for (final r in runs) {
      uploaded.add(r.id);
      holds.add(r.id);
    }
    return const RunPushOutcome();
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRunRowsRaw() async => const [];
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

class _CountedDirectory implements Directory {
  _CountedDirectory(this._dir);

  final Directory _dir;
  int listings = 0;

  @override
  String get path => _dir.path;

  @override
  bool existsSync() => _dir.existsSync();

  @override
  void createSync({bool recursive = false}) =>
      _dir.createSync(recursive: recursive);

  @override
  List<FileSystemEntity> listSync(
      {bool recursive = false, bool followLinks = true}) {
    listings++;
    return _dir.listSync();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late LocalRunStore store;
  late _Server api;
  late DateTime now;

  Future<LocalRunStore> open() async {
    final s = LocalRunStore()
      ..currentUserIdProvider = (() => api.session)
      ..clock = () => now;
    await s.init(overrideDirectory: dir);
    return s;
  }

  setUp(() async {
    now = DateTime.utc(2026, 12, 22, 9);
    dir = Directory.systemTemp.createTempSync('run_deletion_');
    api = _Server()..holds = {'a', 'b'};
    store = await open();
    await store.saveManyFromRemote([_run('a'), _run('b')]);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> sync(LocalRunStore s) =>
      SyncService(apiClient: api, runStore: s).debugTrySync('manual');

  /// The run is parked by a sync and the runner taps Keep.
  Future<void> parkAndKeep(String id) async {
    await store.parkDeletedElsewhere(id);
    expect(await store.keepDeletedElsewhere(id), isNotNull);
  }

  /// [id] is on this phone and owed to the account, for this store and for one
  /// opened now.
  Future<void> expectKept(String id) async {
    for (final s in [store, await open()]) {
      expect(s.hasRun(id), isTrue);
      expect(s.unsyncedRuns.map((r) => r.id), contains(id));
      expect(s.pendingRemoteDeleteIds, isNot(contains(id)));
    }
  }

  /// [id] is nowhere: not here, not after a restart, not in the account, and
  /// no sync puts it back.
  Future<void> expectGone(String id) async {
    final restarted = await open();
    for (final s in [store, restarted]) {
      await sync(s);
      expect(s.hasRun(id), isFalse);
      expect(s.pendingRemoteDeleteIds, isEmpty);
    }
    expect(File('${dir.path}/$id.json').existsSync(), isFalse);
    expect(api.uploaded, isNot(contains(id)));
    expect(api.holds, isNot(contains(id)));
  }

  /// Runs [body] with every one-minute time limit in the test's hands.
  Future<T> heldLimit<T>(Future<T> Function(Duration limit) body,
          void Function(_HeldTimer) made) =>
      runZoned(
        () => body(const Duration(minutes: 1)),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            if (duration != const Duration(minutes: 1)) {
              return parent.createTimer(zone, duration, callback);
            }
            final timer = _HeldTimer(callback);
            made(timer);
            return timer;
          },
        ),
      );

  group('Delete', () {
    for (final ids in const [
      ['a'],
      ['a', 'b'],
    ]) {
      final path = ids.length == 1 ? 'one run' : 'in bulk';

      test('online: gone from both, and the plan readers told ($path)',
          () async {
        var landed = 0;
        store.landed.addListener(() => landed++);
        final out = await deleteRunsEverywhere(api, store, ids);
        expect(out.deleted, {...ids});
        expect(landed, 1);
        for (final id in ids) {
          await expectGone(id);
        }
      });

      test('offline: queued, then sent once back online ($path)', () async {
        api.deleteError = const SocketException('offline');
        final out = await deleteRunsEverywhere(api, store, ids);
        expect(out.queued, {...ids});
        expect(store.hasRun('a'), isTrue);
        api.deleteError = null;
        await sync(await open());
        for (final id in ids) {
          await expectGone(id);
        }
      });

      test('refused: queued ($path)', () async {
        api.deleteError = const PostgrestException(message: 'no', code: '42501');
        final out = await deleteRunsEverywhere(api, store, ids);
        expect(out.queued, {...ids});
        expect((await open()).pendingRemoteDeletesForUser(_me), {...ids});
      });

      test('a run never uploaded ($path)', () async {
        for (final id in ids) {
          api.holds.remove(id);
          await store.save(_run(id));
        }
        expect(store.unsyncedCount, ids.length);
        await deleteRunsEverywhere(api, store, ids);
        for (final id in ids) {
          await expectGone(id);
        }
      });

      test('signed out: only here ($path)', () async {
        api.session = null;
        final out = await deleteRunsEverywhere(api, store, ids);
        expect(out.deleted, {...ids});
        expect(api.asked, isEmpty);
        expect((await open()).hasRun('a'), isFalse);
      });
    }

    test('no answer in time: the rest go to the sync, which is told, and the '
        'slow one settles itself', () async {
      api.gates['a'] = Completer();
      var told = 0;
      store.deletesWaiting.addListener(() => told++);
      late _HeldTimer limit;
      final deleting = heldLimit(
          (d) => deleteRunsEverywhere(api, store, ['a', 'b'], timeout: d),
          (t) => limit = t);
      await pumpEventQueue();
      limit.fire();
      final out = await deleting;
      expect(out.queued, {'a', 'b'});
      expect(api.asked, ['a']);
      expect(told, 1);

      await drainPendingDeletes(api, store);
      expect(api.asked, ['a', 'b'], reason: 'the one out is not sent twice');
      api.gates['a']!.complete();
      await pumpEventQueue();
      await store.debugWritesSettled();
      expect(store.hasRun('a'), isFalse,
          reason: 'nobody is left waiting to do it');
      await expectGone('a');
      await expectGone('b');
    });

    test('nothing in a bulk delete is uploaded before it ends', () async {
      api.gates['b'] = Completer();
      for (final id in ['a', 'b']) {
        await store.save(_run(id));
      }
      final deleting = deleteRunsEverywhere(api, store, ['a', 'b']);
      await pumpEventQueue();
      expect(store.unsyncedRuns, isEmpty);
      await sync(store);
      api.gates['b']!.complete();
      await deleting;
      await expectGone('a');
      await expectGone('b');
    });

    test('a sign-out part way leaves them queued for that account',
        () async {
      for (final id in ['a', 'b']) {
        final run = (await store.runById(id))!;
        await store.save(run);
        await store.markSynced(id);
      }
      api.onDelete = (_) async => api.session = null;
      final out = await deleteRunsEverywhere(api, store, ['a', 'b']);
      expect(out.queued, {'a', 'b'});
      expect(api.asked, ['a']);
      expect(api.holds, {'a', 'b'});
      expect(File('${dir.path}/a.json').existsSync(), isTrue);
      expect((await open()).pendingRemoteDeletesForUser('other'), isEmpty);

      api
        ..onDelete = null
        ..session = 'other';
      await drainPendingDeletes(api, store);
      expect(api.asked, ['a'], reason: 'not the next account\'s to send');
      api.session = _me;
      await expectGone('a');
      await expectGone('b');
    });

    test('an account switch part way through the drain stops it there',
        () async {
      await store.markManyPendingRemoteDelete(['a', 'b'], ownerUserId: _me);
      api.onDelete = (_) async => api.session = 'other';
      await drainPendingDeletes(api, store);
      expect(api.asked, hasLength(1));
      expect(api.holds, {'a', 'b'});
      expect(store.pendingRemoteDeleteIds, {'a', 'b'});
    });

    for (final next in [null, 'other']) {
      test('deleted again as ${next ?? 'nobody'}: still owed to the account '
          'that asked', () async {
        api.deleteError = const SocketException('offline');
        await deleteRunsEverywhere(api, store, ['a']);
        api
          ..deleteError = null
          ..session = next;
        final out = await deleteRunsEverywhere(api, store, ['a', 'b']);
        expect(out.queued, contains('a'));
        expect(out.deleted, {'b'});
        expect(api.holds, contains('a'));

        api.session = _me;
        await sync(store);
        await expectGone('a');
      });
    }

    test('cannot be written down: it says so, and nothing is deleted',
        () async {
      File('${dir.path}/deletes').writeAsStringSync('in the way');
      await expectLater(deleteRunsEverywhere(api, store, ['a', 'b']),
          throwsA(isA<FileSystemException>()));
      expect(api.asked, isEmpty);
      expect(store.hasRun('a'), isTrue);
    });

    test('a gateway giving up is no answer: a kept run waits', () async {
      api
        ..gates['a'] = Completer()
        ..deleteError = const PostgrestException(message: '', code: '504');
      final deleting = deleteRunsEverywhere(api, store, ['a']);
      await pumpEventQueue();
      await parkAndKeep('a');
      api.gates['a']!.complete();
      await deleting;
      expect(store.unsyncedRuns, isEmpty);
    });

    test('its upload landed with the delete still out: asked for again',
        () async {
      await store.save(_run('a'));
      final pushing = store.unsyncedRuns.toList();
      api
        ..lateDelivery = true
        ..gates['a'] = Completer();
      final deleting = deleteRunsEverywhere(api, store, ['a']);
      await pumpEventQueue();
      await store.markManySynced(pushing);
      api.gates['a']!.complete();
      expect((await deleting).queued, {'a'});
      // The upload was the later of the two to reach the server.
      api
        ..gates.clear()
        ..holds.add('a');
      await expectGone('a');
      expect(api.asked, ['a', 'a']);
    });

    test('its upload was still out: asked for again', () async {
      await store.save(_run('a'));
      final pushing = store.unsyncedRuns.toList();
      await deleteRunsEverywhere(api, store, ['a']);
      api.holds.add('a');
      await store.markManySynced(pushing);
      expect(store.pendingRemoteDeletesForUser(_me), {'a'});
      await expectGone('a');
    });

    test('a copy whose file will not go is gone all the same', () async {
      store.removeRunFile = (_) => throw const FileSystemException('busy');
      expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
      expect(store.hasRun('a'), isFalse);
      await expectGone('a');
    });
  });

  group('Delete, parked, Keep, then the first request', () {
    late Future<RunDeletionOutcome> deleting;
    setUp(() async {
      api.gates['a'] = Completer();
      deleting = deleteRunsEverywhere(api, store, ['a', 'b']);
      await pumpEventQueue();
      await parkAndKeep('a');
      expect(store.unsyncedRuns, isEmpty,
          reason: 'uploaded now, the request still out would delete it');
      expect((await BackupService.runsOnlyHere(store)).map((r) => r.id),
          contains('a'));
      expect(
          (await runRowsForCsv(api: api, store: store)).map((r) => r['id']),
          contains('a'));
    });

    test('stops at its next step', () async {
      api.gates['a']!.complete();
      final out = await deleting;
      expect(out.kept, {'a'});
      expect(out.deleted, {'b'});
      expect(api.holds, {'a'});
      await expectKept('a');
    });

    test('lands late: the run stays, and goes up after it', () async {
      api
        ..lateDelivery = true
        ..gates['a']!.complete();
      expect((await deleting).kept, {'a'});
      expect(api.holds, isEmpty);
      await expectKept('a');
      await sync(store);
      expect(api.holds, {'a'});
    });

    test('is refused: the run goes up at once', () async {
      api
        ..deleteError = const PostgrestException(message: 'no', code: '42501')
        ..gates['a']!.complete();
      await deleting;
      await expectKept('a');
    });

    test('fails with no answer: it may still land, so the run waits', () async {
      api
        ..deleteError = const SocketException('reset')
        ..gates['a']!.complete();
      await deleting;
      expect(store.hasRun('a'), isTrue);
      expect(store.unsyncedRuns, isEmpty);
      now = now.add(RunDeleteLog.lease + const Duration(seconds: 1));
      await store.syncDeletes();
      await expectKept('a');
    });

    test('dies with the app: the run waits out the request', () async {
      final restarted = await open();
      expect(restarted.hasRun('a'), isTrue);
      expect(restarted.unsyncedRuns, isEmpty);
      now = now.add(RunDeleteLog.lease + const Duration(seconds: 1));
      store = await open();
      await expectKept('a');
      api.gates['a']!.complete();
      await deleting;
      await expectKept('a');
    });
  });

  group('with Recently deleted on for runs', () {
    setUp(() {
      api.trashOn = true;
      recentlyDeletedRunsSwitch.debugSet(_me, true);
    });
    tearDown(() => recentlyDeletedRunsSwitch.debugSet(null, null));

    test('a delete goes there, and its files are left alone', () async {
      final out =
          await deleteRunsEverywhere(api, store, ['a', 'b'], promise: DeletePromise.restorable);
      expect(out.deleted, {'a', 'b'});
      expect(out.trashed, {'a', 'b'});
      expect(api.trash, {'a', 'b'});
      expect(api.asked, isEmpty, reason: 'the permanent delete takes the files');
      expect(api.filesTaken, isEmpty);
      await expectGone('a');
      await expectGone('b');
    });

    test('a run that moved on while its move was out is asked for again',
        () async {
      api.changes = 2;
      final out = await deleteRunsEverywhere(api, store, ['a'],
          promise: DeletePromise.restorable);
      expect(out.trashed, {'a'});
      expect(api.trash, {'a'});
      await expectGone('a');
    });

    test('one that keeps changing waits, and is never deleted for good',
        () async {
      api.changes = 3;
      final out = await deleteRunsEverywhere(api, store, ['a'],
          promise: DeletePromise.restorable);
      expect(out.deleted, isEmpty);
      expect(api.changes, 0);
      expect(api.trash, isEmpty);
      expect(api.asked, isEmpty);
      expect(api.holds, contains('a'));
      await sync(store);
      expect(api.trash, {'a'});
    });

    test('kept while its move was out: it stays', () async {
      api
        ..changes = 1
        ..gates['a'] = Completer();
      final deleting = deleteRunsEverywhere(api, store, ['a']);
      await pumpEventQueue();
      await parkAndKeep('a');
      api.gates['a']!.complete();
      expect((await deleting).kept, {'a'});
      expect(api.trash, isEmpty);
      expect(api.holds, contains('a'));
      await expectKept('a');
    });

    test('Delete for good skips it, now or after a restart offline', () async {
      final out = await deleteRunsEverywhere(api, store, ['a'], promise: DeletePromise.forGood);
      expect(out.trashed, isEmpty);
      expect(api.forGood, ['a']);
      await expectGone('a');

      api.deleteError = const SocketException('offline');
      await deleteRunsEverywhere(api, store, ['b'], promise: DeletePromise.forGood);
      api.deleteError = null;
      await sync(await open());
      expect(api.trash, isEmpty);
      await expectGone('b');
    });

    test('Delete for good on a run already waiting to be deleted wins',
        () async {
      api.moveError = const SocketException('offline');
      expect((await deleteRunsEverywhere(api, store, ['a'])).queued, {'a'});
      api.moveError = null;
      await deleteRunsEverywhere(api, store, ['a'], promise: DeletePromise.forGood);
      expect(api.trash, isEmpty);
      expect(api.forGood, ['a']);
      await expectGone('a');
    });

    test('offline: queued, and it goes there when sent', () async {
      api.moveError = const SocketException('offline');
      final out = await deleteRunsEverywhere(api, store, ['a'], promise: DeletePromise.restorable);
      expect(out.queued, {'a'});
      expect(out.trashed, isEmpty);
      api.moveError = null;
      await sync(await open());
      expect(api.trash, {'a'});
      await expectGone('a');
    });

    test('a run that never left the phone is simply removed', () async {
      api.holds.remove('a');
      await store.save(_run('a'));
      final out = await deleteRunsEverywhere(api, store, ['a']);
      expect(out.deleted, {'a'});
      expect(out.trashed, isEmpty);
      expect(api.trash, isEmpty);
      expect(api.filesTaken, ['a'],
          reason: 'its map may have gone up without its row');
      await expectGone('a');
    });

    test('a run whose upload lands after its delete does not come back',
        () async {
      api.holds.remove('a');
      final run = await store.save(_run('a'));
      await deleteRunsEverywhere(api, store, ['a']);
      api.holds.add('a');
      await store.markManySynced([run]);
      await sync(store);
      expect(api.holds, isNot(contains('a')));
      await expectGone('a');
    });

    test('switched off since the runner was asked: nothing more goes, and they '
        'are asked again about the rest', () async {
      api.onMove = (id) {
        if (id == 'b') api.trashOn = false;
      };
      final out =
          await deleteRunsEverywhere(api, store, ['a', 'b'], promise: DeletePromise.restorable);
      expect(out.trashed, {'a'});
      expect(out.off, {'b'});
      expect(api.holds, {'b'});
      expect(api.asked, isEmpty);
      expect(recentlyDeletedRunsSwitch.onFor(_me), isFalse);
      expect(store.hasRun('b'), isTrue);
      expect(store.pendingRemoteDeleteIds, isEmpty);

      expect((await deleteRunsEverywhere(api, store, ['b'])).deleted, {'b'});
      await expectGone('b');
    });

    test('a run the account will not delete is kept, not queued for ever',
        () async {
      api.moveError =
          const PostgrestException(message: 'in use', code: '55006');
      final out = await deleteRunsEverywhere(api, store, ['a'], promise: DeletePromise.restorable);
      expect(out.inUse, {'a'});
      expect(out.kept, {'a'});
      expect(store.hasRun('a'), isTrue);
      expect((await open()).pendingRemoteDeleteIds, isEmpty);
    });

    test('promised a restore offline, and there is none when it is sent: the '
        'run comes back and the runner is told', () async {
      api.moveError = const SocketException('offline');
      await deleteRunsEverywhere(api, store, ['a'],
          promise: DeletePromise.restorable);
      api.moveError = null;
      api.trashOn = false;
      final later = await open();
      expect(await drainPendingDeletes(api, later), isTrue);
      expect(api.asked, isEmpty);
      expect(api.holds, contains('a'));
      expect(later.hasRun('a'), isTrue);
      expect(later.pendingRemoteDeleteIds, isEmpty);
      expect((await open()).noticesOf(RunNotice.back, _me), {'a'});
      expect(later.noticesOf(RunNotice.back, 'other'), isEmpty);
      expect(await later.eraseOwner(_me), isTrue);
      expect(later.noticesOf(RunNotice.back, _me), isEmpty);
    });

    test('a queued delete the account refuses brings the run back too',
        () async {
      api.moveError = const SocketException('offline');
      await deleteRunsEverywhere(api, store, ['a']);
      api.moveError =
          const PostgrestException(message: 'in use', code: '55006');
      expect(await drainPendingDeletes(api, store), isTrue);
      expect(store.hasRun('a'), isTrue);
      expect(store.pendingRemoteDeleteIds, isEmpty);
      expect(store.noticesOf(RunNotice.inUse, _me), {'a'});
    });

    test('told nothing, a queued delete follows the switch as it is when sent',
        () async {
      api.moveError = const SocketException('offline');
      await deleteRunsEverywhere(api, store, ['a']);
      api.moveError = null;
      api.trashOn = false;
      await sync(store);
      await expectGone('a');
      expect(api.asked, ['a']);
    });

    test('a session that ends on the way does not count as a delete', () async {
      api.onMove = (_) => api.session = 'other';
      final out = await deleteRunsEverywhere(api, store, ['a']);
      expect(out.deleted, isEmpty);
      expect(api.holds, contains('a'));
      expect(store.hasRun('a') || (await open()).hasRun('a'), isTrue);
    });
  });

  test('a delete written down by an older build still reads', () {
    final log = RunDeleteLog(Directory('${dir.path}/older'), () => now);
    log.dir.createSync();
    File('${log.dir.path}/a~asked~me~~').createSync();
    expect(log.read()['a']!.promise, DeletePromise.none);
    log.ask(['a'], _me, promise: DeletePromise.forGood);
    expect(log.read()['a']!.promise, DeletePromise.forGood);
    expect(log.dir.listSync(), hasLength(1));
  });

  test('a Delete after a Keep still deletes', () async {
    await parkAndKeep('a');
    expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
    await expectGone('a');
  });

  group('Delete on a run deleted elsewhere', () {
    setUp(() async {
      api.holds = {'b'};
      await store.parkDeletedElsewhere('a');
    });

    test('still gone there: only the copy here goes', () async {
      expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
      expect(api.asked, isEmpty);
      await expectGone('a');
    });

    test('back in the account: deleted there too', () async {
      api.holds = {'a'};
      expect((await deleteRunsEverywhere(api, store, ['a'])).deleted, {'a'});
      expect(api.asked, ['a']);
      await expectGone('a');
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

  group('the app and its background task, a store each:', () {
    late LocalRunStore background;

    test('one finishes a delete, the other never puts the run back', () async {
      // Never uploaded, deleted offline, and the app goes to sleep.
      api.holds = {};
      await store.save(_run('a'));
      api.deleteError = const SocketException('offline');
      await deleteRunsEverywhere(api, store, ['a']);
      api.deleteError = null;

      background = await open();
      await drainPendingDeletes(api, background);
      expect(background.hasRun('a'), isFalse);
      expect(store.hasRun('a'), isTrue, reason: 'precondition: still asleep');

      await sync(store);
      expect(store.hasRun('a'), isFalse);
      await expectGone('a');
    });

    test('the same for a run that was uploaded', () async {
      await store.markPendingRemoteDelete('a', ownerUserId: _me);
      await drainPendingDeletes(api, await open());
      await expectGone('a');
    });

    group('Keep in the app', () {
      setUp(() async {
        await store.markPendingRemoteDelete('a', ownerUserId: _me);
        background = await open();
        await store.parkDeletedElsewhere('a');
        expect(background.pendingRemoteDeleteIds, {'a'},
            reason: 'precondition');
      });

      test('before the task sends: it does not send', () async {
        await store.keepDeletedElsewhere('a');
        await drainPendingDeletes(api, background);
        expect(api.asked, isEmpty);
        await expectKept('a');
      });

      test('while its request is out: not uploaded until that has landed',
          () async {
        api
          ..lateDelivery = true
          ..gates['a'] = Completer();
        final draining = drainPendingDeletes(api, background);
        await pumpEventQueue();
        expect(await store.keepDeletedElsewhere('a'), isNotNull);
        await sync(store);
        expect(api.uploaded, isEmpty);
        api.gates['a']!.complete();
        await draining;
        expect(api.holds, isNot(contains('a')));
        await sync(store);
        expect(api.uploaded, ['a']);
        expect(api.holds, contains('a'));
        expect((await open()).hasRun('a'), isTrue);
      });

      test('while its request is out, and the task is killed', () async {
        api.gates['a'] = Completer();
        unawaited(drainPendingDeletes(api, background));
        await pumpEventQueue();
        await store.keepDeletedElsewhere('a');
        store = await open();
        await sync(store);
        expect(api.uploaded, isEmpty);
        now = now.add(RunDeleteLog.lease + const Duration(seconds: 1));
        await sync(store);
        expect(api.uploaded, ['a']);
      });

      test('after it is deleted: there is nothing to keep', () async {
        await drainPendingDeletes(api, background);
        expect(await store.keepDeletedElsewhere('a'), isNull);
        await expectGone('a');
      });
    });

    test('Keep in one, a request out from the app itself', () async {
      api
        ..lateDelivery = true
        ..gates['a'] = Completer();
      final deleting = deleteRunsEverywhere(api, store, ['a']);
      await pumpEventQueue();
      final other = await open();
      await other.parkDeletedElsewhere('a');
      expect(await other.keepDeletedElsewhere('a'), isNotNull);
      api.gates['a']!.complete();
      expect((await deleting).kept, {'a'});
      expect((await open()).unsyncedRuns.map((r) => r.id), ['a']);
    });

    test('they do not both send one delete', () async {
      api.gates['a'] = Completer();
      await store.markPendingRemoteDelete('a', ownerUserId: _me);
      background = await open();
      final both = Future.wait([
        drainPendingDeletes(api, store),
        drainPendingDeletes(api, background),
      ]);
      await pumpEventQueue();
      api.gates['a']!.complete();
      await both;
      expect(api.asked, ['a']);
      await expectGone('a');
    });
  });

  group('killed', () {
    test('after asking: the next start sends it', () async {
      await store.markPendingRemoteDelete('a', ownerUserId: _me);
      store = await open();
      expect(store.unsyncedRuns, isEmpty);
      await sync(store);
      await expectGone('a');
    });

    test('with the request out: sent again once it is taken for dead',
        () async {
      api.gates['a'] = Completer();
      unawaited(deleteRunsEverywhere(api, store, ['a']));
      await pumpEventQueue();
      store = await open();
      await sync(store);
      expect(api.asked, ['a']);
      now = now.add(RunDeleteLog.lease + const Duration(seconds: 1));
      api.gates.clear();
      await sync(store);
      expect(api.asked, ['a', 'a']);
      await expectGone('a');
    });

    test('after the server deleted it, before the copy went', () async {
      await store.markPendingRemoteDelete('a', ownerUserId: _me);
      expect(
          await store.sendDelete('a', (_) async => api.holds.remove('a'),
              user: _me, answered: (_) => true, dropNow: () => false),
          isTrue);
      expect(File('${dir.path}/a.json').existsSync(), isTrue,
          reason: 'precondition');
      store = await open();
      expect(store.hasRun('a'), isFalse);
      await expectGone('a');
    });
  });

  group('the log', () {
    late RunDeleteLog log;
    setUp(() => log = RunDeleteLog(Directory('${dir.path}/log'), () => now));

    test('reads back any id and owner', () {
      log.ask(['a~b/c%7E.x', 'é'], 'o~1');
      expect(log.read().keys, {'a~b/c%7E.x', 'é'});
      expect(log.read()['é']!.owner, 'o~1');
    });

    test('a request is taken for dead at its time, or when the clock went back',
        () {
      log.ask(['a'], null);
      expect(log.send('a', null), isNotNull);
      expect(log.send('a', null), isNull);
      now = now.subtract(const Duration(days: 1));
      expect(log.send('a', null), isNotNull);
      now = now.add(RunDeleteLog.lease);
      expect(log.send('a', null), isNotNull);
    });

    test('each step gives a request more time', () {
      log.ask(['a'], null);
      final token = log.send('a', null)!;
      now = now.add(const Duration(seconds: 90));
      expect(log.renew('a', token), isTrue);
      now = now.add(const Duration(seconds: 90));
      expect(log.send('a', null), isNull);
    });

    test('one that was taken over settles nothing', () {
      log.ask(['a'], null);
      final first = log.send('a', null)!;
      now = now.add(RunDeleteLog.lease);
      final second = log.send('a', null)!;
      expect(log.finish('a', first), isFalse);
      expect(log.finish('a', second), isTrue);
    });

    test('a finished delete is forgotten after 30 days, not while its file is '
        'here', () {
      log.bury('a');
      now = now.add(RunDeleteLog.remembered + const Duration(days: 1));
      log.sweep((_) => true);
      expect(log.read().keys, {'a'});
      log.sweep((_) => false);
      expect(log.read(), isEmpty);
    });

    group('with two records for one run', () {
      // What a delete asked for in the instant of a rename used to leave.
      late String token;
      setUp(() {
        log.ask(['a'], _me);
        token = log.send('a', _me)!;
        File('${log.dir.path}/a~asked~~~').createSync();
      });

      test('a Keep clears both, and the end of the request leaves none', () {
        expect(log.keep('a'), isTrue);
        expect(log.dir.listSync(), hasLength(1));
        log.fail('a', token, answered: true);
        expect(log.read(), isEmpty);
      });

      test('released with one left over: it does not come back', () {
        log.keep('a');
        File('${log.dir.path}/a~asked~~~').createSync();
        expect(log.finish('a', token), isFalse);
        expect(log.dir.listSync(), isEmpty);
      });

      test('its time up with one left over: neither is left', () {
        log.keep('a');
        File('${log.dir.path}/a~asked~~~').createSync();
        now = now.add(RunDeleteLog.lease);
        log.sweep((_) => true);
        expect(log.dir.listSync(), isEmpty);
      });

      test('finished: only that is left', () {
        expect(log.finish('a', token), isTrue);
        expect(log.dir.listSync(), hasLength(1));
        expect(log.read()['a']!.state, RunDeleteState.done);
      });

      test('forgotten: neither is left', () {
        log.forget('a');
        expect(log.dir.listSync(), isEmpty);
      });
    });

    test('a thousand at once read the log a few times, not a thousand', () {
      final counted = _CountedDirectory(Directory('${dir.path}/many'));
      final many = RunDeleteLog(counted, () => now);
      final ids = [for (var i = 0; i < 1000; i++) 'r$i'];
      many
        ..ask(ids, null)
        ..settle(ids, null);
      expect(many.read().values.map((r) => r.state).toSet(),
          {RunDeleteState.done});
      expect(counted.listings, lessThan(10));
    });

    test('a file it cannot read is left out', () {
      log.ask(['a'], null);
      File('${log.dir.path}/.DS_Store').createSync();
      File('${log.dir.path}/a~later~~~').createSync();
      expect(log.read().keys, {'a'});
    });
  });

  test('whoever uploads the queue catches up with the delete log first', () {
    var found = 0;
    for (final file in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final source = file.readAsStringSync();
      final reads = RegExp(r'[sS]tore\s*\.(unsyncedRuns|pushableRuns|'
              r'loadQueuedImports)')
          .firstMatch(source);
      if (reads == null ||
          !RegExp(r'\.(saveRunsBatch|saveImportedRuns)\(').hasMatch(source)) {
        continue;
      }
      found++;
      expect(source.contains('.syncDeletes()'), isTrue,
          reason: '${file.path}: a run the background task deleted would go '
              'back up from the copy in memory');
    }
    expect(found, greaterThanOrEqualTo(4));
  });

  test('no screen settles a run delete by itself', () {
    for (final file in Directory('lib/screens')
        .listSync(recursive: true)
        .whereType<File>()) {
      expect(
        RegExp(r'runStore\s*\.(delete|markPendingRemoteDelete|'
                r'markManyPendingRemoteDelete|sendDelete)\(|'
                r'api\s*\.deleteRunById\(')
            .hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path}: use deleteRunsEverywhere',
      );
    }
  });
}
