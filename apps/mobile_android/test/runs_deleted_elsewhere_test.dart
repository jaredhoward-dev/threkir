// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/local_run_store.dart';
import '../lib/missing_run_pull.dart';
import '../lib/preferences.dart';
import '../lib/sync_service.dart' show drainPendingDeletes;

const _me = 'me';
final _at = DateTime.utc(2026, 12, 20, 9);

Run _run(String id, {Map<String, dynamic>? metadata, List<Waypoint>? track}) =>
    Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      source: RunSource.app,
      track: track ?? const [],
      metadata: {MetadataKeys.serverUpdatedAt: '2026-12-01T08:00:00Z', ...?metadata},
    );

/// The server's side: [deleted] is its record of deleted ids, [rows] the runs
/// it holds. [onOwners] runs while the phone waits to hear what is left.
class _Server extends ApiClient {
  _Server({this.deleted = const {}, this.rows = const []});

  Map<String, DateTime> deleted;
  List<Run> rows;
  String? session = _me;
  bool failDeletions = false;
  bool failOwners = false;
  Completer<void>? gate;
  Future<void> Function()? onOwners;
  final List<DateTime?> asked = [];
  int ownerReads = 0;
  Future<void> Function()? onDelete;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteRunById(String runId, {bool Function()? stillWanted}) async => onDelete?.call();

  @override
  String? get userId => session;

  @override
  Future<({List<Run> runs, DateTime? cursor})> getRunsModifiedSince(
          DateTime? since) async =>
      (runs: rows, cursor: _at);

  @override
  Future<({Set<String> ids, DateTime? cursor})> getRunDeletionsSince(
      DateTime? since) async {
    asked.add(since);
    await gate?.future;
    if (failDeletions) throw Exception('page 2 failed');
    var cursor = since;
    for (final at in deleted.values) {
      if (cursor == null || at.isAfter(cursor)) cursor = at;
    }
    return (ids: deleted.keys.toSet(), cursor: cursor);
  }

  @override
  Future<Map<String, String>> fetchRunOwners(Iterable<String> ids) async {
    ownerReads++;
    await onOwners?.call();
    if (failOwners) throw Exception('network down');
    return {
      for (final r in rows)
        if (ids.contains(r.id)) r.id: _me,
    };
  }
}

void main() {
  late Directory dir;
  late LocalRunStore store;
  late Preferences prefs;

  Future<LocalRunStore> open() async {
    final s = LocalRunStore()..currentUserIdProvider = () => _me;
    await s.init(overrideDirectory: dir);
    return s;
  }

  Set<String> heldBy(LocalRunStore s) => s.knownIds;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = Preferences();
    await prefs.init();
    dir = Directory.systemTemp.createTempSync('deleted_elsewhere_');
    store = await open();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> rename(String id) async => store.update(
        Run(
          id: id,
          startedAt: DateTime.utc(2026, 12, 1, 7),
          duration: const Duration(minutes: 30),
          distanceMetres: 5000,
          source: RunSource.app,
          metadata: {
            ...?(await store.runById(id))!.metadata,
            'title': 'Phone title',
          },
        ),
      );

  group('a run deleted elsewhere', () {
    test('goes from the phone for good, and the plan readers are told',
        () async {
      await store.saveManyFromRemote([_run('gone'), _run('kept')]);
      var landed = 0;
      var changed = 0;
      store.landed.addListener(() => landed++);
      store.addListener(() => changed++);
      final api = _Server(deleted: {'gone': _at}, rows: [_run('kept')]);

      final out = await dropRunsDeletedElsewhere(api, store, prefs);

      expect(out.dropped, {'gone'});
      expect(heldBy(store), {'kept'});
      expect(landed, 1);
      expect(changed, greaterThan(0));
      expect(prefs.runDeletionsCursor, _at);
      expect(store.pendingRemoteDeleteIds, isEmpty,
          reason: 'it is already gone there; nothing is queued');
      expect(heldBy(await open()), {'kept'});
    });

    test('is dropped by the same pull a resume and History make', () async {
      await store.saveManyFromRemote([_run('gone')]);
      final api = _Server(deleted: {'gone': _at});
      await pullChangedRuns(api, store, prefs);
      expect(heldBy(store), isEmpty);
    });

    test('a second pass asks from the cursor and does nothing more', () async {
      await store.saveManyFromRemote([_run('gone'), _run('kept')]);
      final api = _Server(deleted: {'gone': _at}, rows: [_run('kept')]);
      await dropRunsDeletedElsewhere(api, store, prefs);
      final again = await dropRunsDeletedElsewhere(api, store, prefs);
      expect(api.asked, [null, _at]);
      expect(again.dropped, isEmpty);
      expect(api.ownerReads, 1, reason: 'nothing it holds is named any more');
      expect(heldBy(store), {'kept'});
    });
  });

  group('is never dropped:', () {
    test('a run merely absent from the server', () async {
      await store.saveManyFromRemote([_run('absent')]);
      await dropRunsDeletedElsewhere(_Server(), store, prefs);
      expect(heldBy(store), {'absent'});
      expect(prefs.runDeletionsCursor, isNull);
    });

    test('a run not uploaded yet, a queued import, a parked run', () async {
      await store.save(_run('unsent'));
      await store.save(_run('parked'));
      await store.markBlocked({'parked': RunPushBlockReason.trackTooLarge});
      await store.saveImportedRuns([_run('import')]);
      final api =
          _Server(deleted: {'unsent': _at, 'parked': _at, 'import': _at});

      final out = await dropRunsDeletedElsewhere(api, store, prefs);

      expect(out.dropped, isEmpty);
      expect(heldBy(store), {'unsent', 'parked', 'import'});
      expect(store.unsyncedRuns.single.id, 'unsent');
      expect(store.blockedReason('parked'), RunPushBlockReason.trackTooLarge);
    });

    test('a run being recorded', () async {
      await store.saveManyFromRemote([_run('live')]);
      await store.saveInProgress(_run('live'));
      await dropRunsDeletedElsewhere(
          _Server(deleted: {'live': _at}), store, prefs);
      expect(heldBy(store), {'live'});
    });

    test('anything, when a recording starts during either read', () async {
      await store.saveManyFromRemote([_run('gone')]);
      final api = _Server(deleted: {'gone': _at});
      await dropRunsDeletedElsewhere(api, store, prefs, mayApply: () => false);
      var recording = false;
      api.onOwners = () async => recording = true;
      await dropRunsDeletedElsewhere(api, store, prefs,
          mayApply: () => !recording);
      expect(heldBy(store), {'gone'});
      expect(prefs.runDeletionsCursor, isNull);
    });

    test('a run the server holds again', () async {
      await store.saveManyFromRemote([_run('back')]);
      final api = _Server(deleted: {'back': _at}, rows: [_run('back')]);
      await dropRunsDeletedElsewhere(api, store, prefs);
      expect(heldBy(store), {'back'});
    });

    test('another account\'s run, or anything after a sign-out', () async {
      await store.saveManyFromRemote([
        _run('theirs', metadata: {MetadataKeys.createdByUserId: 'someone'}),
        _run('mine'),
      ]);
      final api = _Server(deleted: {'theirs': _at, 'mine': _at})
        ..gate = Completer<void>();
      final pass = dropRunsDeletedElsewhere(api, store, prefs);
      api.session = null;
      api.gate!.complete();
      await pass;
      expect(heldBy(store), {'theirs', 'mine'});
      expect(prefs.runDeletionsCursor, isNull);

      api.session = _me;
      await dropRunsDeletedElsewhere(api, store, prefs);
      expect(heldBy(store), {'theirs'});
    });
  });

  test('a failed read changes nothing and leaves the cursor', () async {
    await store.saveManyFromRemote([_run('gone')]);
    final api = _Server(deleted: {'gone': _at})..failDeletions = true;
    await expectLater(
        dropRunsDeletedElsewhere(api, store, prefs), throwsException);
    api
      ..failDeletions = false
      ..failOwners = true;
    await expectLater(
        dropRunsDeletedElsewhere(api, store, prefs), throwsException);
    expect(heldBy(store), {'gone'});
    expect(prefs.runDeletionsCursor, isNull);

    // Inside the shared pull the failure stays its own.
    await pullChangedRuns(api, store, prefs);
    expect(prefs.runsSyncCursor, _at);
    expect(prefs.runDeletionsCursor, isNull);
  });

  test('a copy whose file cannot be removed is gone, and stays gone', () async {
    await store.saveManyFromRemote([_run('stuck'), _run('gone')]);
    store.removeRunFile = (f) => throw const FileSystemException('busy');
    await dropRunsDeletedElsewhere(
        _Server(deleted: {'stuck': _at, 'gone': _at}), store, prefs);
    expect(heldBy(store), isEmpty);
    expect(prefs.runDeletionsCursor, _at);
    expect(File('${dir.path}/stuck.json').existsSync(), isTrue,
        reason: 'precondition');

    final restarted = await open();
    expect(heldBy(restarted), isEmpty);
    expect(restarted.unsyncedRuns, isEmpty,
        reason: 'read back as never sent, it would be uploaded again');
    expect(File('${dir.path}/stuck.json').existsSync(), isFalse);

    await restarted.saveManyFromRemote([_run('stuck')]);
    expect(heldBy(await open()), {'stuck'},
        reason: 'restored to the account since');
  });

  test('a sign-out forgets the cursor with the runs cursor', () async {
    await prefs.setRunDeletionsCursor(_at);
    await prefs.resetAccountScopedPrefs();
    expect(prefs.runDeletionsCursor, isNull);
  });

  group('with an edit not sent yet', () {
    setUp(() async {
      await store.saveManyFromRemote([_run('edited')]);
      await rename('edited');
    });

    test('is kept with the edit, parked, and never pushed on its own',
        () async {
      final out = await dropRunsDeletedElsewhere(
          _Server(deleted: {'edited': _at}), store, prefs);

      expect(out.parked, {'edited'});
      expect(out.dropped, isEmpty);
      for (final s in [store, await open()]) {
        expect((await s.runById('edited'))!.metadata?['title'], 'Phone title');
        expect(s.blockedReason('edited'), RunPushBlockReason.deletedElsewhere);
        expect(s.deletedElsewhereCount, 1);
        expect(s.unsyncedRuns, isEmpty);
        expect(s.pendingEditIds, isEmpty);
      }
      // The next pass leaves it for the runner.
      await dropRunsDeletedElsewhere(
          _Server(deleted: {'edited': _at}), store, prefs);
      expect(heldBy(store), {'edited'});
    });

    test('an edit made while the server was being asked counts', () async {
      await store.saveManyFromRemote([_run('late')]);
      final api = _Server(deleted: {'late': _at})
        ..onOwners = () => rename('late');
      final out = await dropRunsDeletedElsewhere(api, store, prefs);
      expect(out.parked, {'late'});
      expect(heldBy(store), contains('late'));
    });

    test('an edit whose sidecar write was lost counts', () async {
      File('${dir.path}/pending_edits.json').deleteSync();
      final out = await dropRunsDeletedElsewhere(
          _Server(deleted: {'edited': _at}), store, prefs);
      expect(out.parked, {'edited'});
    });

    test('an edit queued by the other isolate counts', () async {
      await store.saveManyFromRemote([_run('bg')]);
      final other = await open();
      await other.update(Run(
        id: 'bg',
        startedAt: DateTime.utc(2026, 12, 1, 7),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        source: RunSource.app,
        metadata: {'title': 'Other isolate'},
      ));
      expect(store.pendingEdit('bg'), isNull, reason: 'precondition');
      final out = await dropRunsDeletedElsewhere(
          _Server(deleted: {'bg': _at}), store, prefs);
      expect(out.parked, {'bg'});
    });

    test('goes without asking when this phone was told to delete it too',
        () async {
      await store.markPendingRemoteDelete('edited', ownerUserId: _me);
      final out = await dropRunsDeletedElsewhere(
          _Server(deleted: {'edited': _at}), store, prefs);
      expect(out.dropped, {'edited'});
      expect(heldBy(store), isEmpty);
      expect(store.pendingRemoteDeleteIds, isEmpty);
    });

    test('Keep withdraws a delete queued on this phone', () async {
      await store.parkDeletedElsewhere('edited');
      await store.markPendingRemoteDelete('edited', ownerUserId: _me);
      await store.keepDeletedElsewhere('edited');

      final again = await open();
      await drainPendingDeletes(_Server(), again);
      expect(again.pendingRemoteDeleteIds, isEmpty);
      expect(again.unsyncedRuns.single.id, 'edited');
    });

    test('Keep holds while that delete is already on its way', () async {
      await store.parkDeletedElsewhere('edited');
      await store.markPendingRemoteDelete('edited', ownerUserId: _me);
      final api = _Server()
        ..onDelete = () async => store.keepDeletedElsewhere('edited');
      await drainPendingDeletes(api, store);
      expect(store.unsyncedRuns.single.id, 'edited');
    });

    test('editing it again does not answer for the runner', () async {
      await store.parkDeletedElsewhere('edited');
      await rename('edited');
      expect(
          store.blockedReason('edited'), RunPushBlockReason.deletedElsewhere);
      expect(store.unsyncedRuns, isEmpty);
    });

    test('Keep queues it whole, naming no trace the server deleted', () async {
      await store.saveManyFromRemote(
          [_run('cloud', metadata: {MetadataKeys.trackUrl: 'me/cloud.json.gz'})]);
      await store.parkDeletedElsewhere('cloud');
      await store.keepDeletedElsewhere('cloud', filesGone: {MetadataKeys.trackUrl});

      final again = await open();
      expect(again.unsyncedRuns.single.id, 'cloud');
      final meta = again.unsyncedRuns.single.metadata!;
      expect(meta.containsKey(MetadataKeys.trackUrl), isFalse);
      expect(meta.containsKey(MetadataKeys.serverUpdatedAt), isFalse);
    });

    test('Keep takes the trace read from the server, and only answers a parked '
        'run', () async {
      final trace = [Waypoint(lat: 1, lng: 2), Waypoint(lat: 1.1, lng: 2)];
      expect(await store.keepDeletedElsewhere('edited'), isNull);
      await store.parkDeletedElsewhere('edited');
      await store.keepDeletedElsewhere('edited', withTrack: trace);
      expect(store.unsyncedRuns.single.track, hasLength(2));
    });
  });
}
