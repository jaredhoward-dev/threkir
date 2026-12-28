import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';

typedef _Detail = ({
  GymRoutineRow routine,
  List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
      exercises,
});

const _v1 = '2026-05-01T10:00:00.000Z';

StoredRoutineExercise _ex(
  String name, {
  String? id,
  List<StoredRoutineSet>? sets,
  int? group,
  int? order,
}) =>
    StoredRoutineExercise(
      id: id,
      exerciseName: name,
      exerciseKey: name.toLowerCase(),
      supersetGroup: group,
      supersetOrder: order,
      sets: sets ??
          [
            StoredRoutineSet(
              id: id == null ? null : '$id-s0',
              targetRepsMin: 5,
              targetWeightKg: 100,
            ),
          ],
    );

/// `save_gym_routine` as the migration has it: the version decides, and rows
/// sent with their ids keep the columns the payload does not carry.
class _Server extends ApiClient {
  _Server() : super();

  bool offline = false;
  bool loseAnswer = false;
  Completer<void>? hold;
  Completer<void>? holdRead;
  final calls = <String>[];
  final routines = <String, _Detail>{};
  List<Map<String, dynamic>>? sent;
  int _minute = 0;

  @override
  String? get userId => 'me';

  String get _nextVersion =>
      DateTime.utc(2026, 6, 1, 0, ++_minute).toIso8601String();

  void put(
    String id, {
    String title = 'Pull day',
    String version = _v1,
    required List<StoredRoutineExercise> exercises,
  }) {
    routines[id] = (
      routine: GymRoutineRow.fromJson({
        'id': id,
        'author_id': 'me',
        'title': title,
        'notes': null,
        'periodisation': 'none',
        'exercise_count': exercises.length,
        'last_modified_at': version,
        'created_at': _v1,
        'is_public_template': false,
      }),
      exercises: [
        for (final (i, e) in exercises.indexed)
          (
            exercise: GymRoutineExerciseRow.fromJson({
              ...e.toJson(),
              'id': e.id ?? 'new-$i',
              'routine_id': id,
              'position': i,
            }),
            sets: [
              for (final (n, s) in e.sets.indexed)
                GymRoutineSetRow.fromJson({
                  ...s.toJson(),
                  'id': s.id ?? 'new-$i-$n',
                  'routine_exercise_id': e.id ?? 'new-$i',
                  'set_index': n,
                }),
            ],
          ),
      ],
    );
  }

  String versionOf(String id) =>
      routines[id]!.routine.lastModifiedAt.toUtc().toIso8601String();

  @override
  Future<({GymRoutineSaveStatus status, String? lastModifiedAt})>
      saveGymRoutine({
    required String id,
    required String expectedLastModifiedAt,
    required String title,
    String? notes,
    required List<Map<String, dynamic>> exercises,
  }) async {
    calls.add('save');
    await hold?.future;
    if (offline) throw const SocketException('offline');
    sent = exercises;
    final held = routines[id];
    if (held == null) {
      return (status: GymRoutineSaveStatus.gone, lastModifiedAt: null);
    }
    if (DateTime.parse(expectedLastModifiedAt) !=
        held.routine.lastModifiedAt.toUtc()) {
      return (
        status: GymRoutineSaveStatus.changed,
        lastModifiedAt: versionOf(id),
      );
    }
    put(id, title: title, version: _nextVersion, exercises: [
      for (final e in exercises) StoredRoutineExercise.fromJson(e),
    ]);
    if (loseAnswer) throw const SocketException('answer lost');
    return (
      status: GymRoutineSaveStatus.saved,
      lastModifiedAt: versionOf(id),
    );
  }

  @override
  Future<_Detail?> fetchGymRoutineDetail(String id) async {
    await holdRead?.future;
    if (offline) throw const SocketException('offline');
    return routines[id];
  }

  @override
  Future<GymRoutineRow> createGymRoutine({
    String? id,
    required String title,
    String? notes,
    DateTime? lastModifiedAt,
    List<GymRoutineExerciseInput> exercises = const [],
  }) async {
    calls.add('create');
    if (offline) throw const SocketException('offline');
    // One already there is left as it is.
    if (!routines.containsKey(id)) {
      put(id!,
          title: title,
          version: lastModifiedAt!.toIso8601String(),
          exercises: [
            for (final e in exercises)
              StoredRoutineExercise(
                exerciseName: e.exerciseName,
                exerciseKey: e.exerciseKey,
                sets: [
                  for (final s in e.sets)
                    StoredRoutineSet(
                      targetRepsMin: s.targetRepsMin,
                      targetWeightKg: s.targetWeightKg,
                    ),
                ],
              ),
          ]);
    }
    if (loseAnswer) throw const SocketException('answer lost');
    return routines[id]!.routine;
  }

  @override
  Future<void> deleteGymRoutine(String id) async {
    calls.add('delete');
    routines.remove(id);
  }
}

void main() {
  late Directory dir;
  late LocalRoutineStore store;
  late _Server server;
  late List<StoredRoutine> told;

  Future<LocalRoutineStore> open() async {
    final s = LocalRoutineStore();
    await s.init(overrideDirectory: dir);
    addTearDown(s.dispose);
    return s;
  }

  /// A routine both the server and this phone hold.
  Future<StoredRoutine> shared({List<StoredRoutineExercise>? cached}) async {
    final exercises = [_ex('Row', id: 'e1'), _ex('Curl', id: 'e2')];
    server.put('r1', exercises: exercises);
    await store.upsertFromServer(
      server.routines['r1']!.routine.toJson(),
      cached ?? exercises,
    );
    return store.byId('r1')!;
  }

  Future<StoredRoutine?> edit(
    StoredRoutine opened, {
    String title = 'Edited',
    List<StoredRoutineExercise>? exercises,
  }) =>
      store.updateLocal(
        opened,
        mark: store.accountMark(),
        title: title,
        exercises: exercises ?? opened.exercises,
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('routine_edit');
    addTearDown(() => dir.deleteSync(recursive: true));
    server = _Server();
    store = await open();
    told = [];
    LocalRoutineStore.onEditConflict = told.add;
    addTearDown(() => LocalRoutineStore.onEditConflict = null);
  });

  test('an edit made offline survives a relaunch and is then sent over the '
      'version it was made on', () async {
    final opened = await shared();
    server.offline = true;
    await edit(opened);
    await store.syncWithServer(server);
    expect(store.byId('r1')!.syncState, SyncState.pendingUpdate);

    store = await open();
    final waiting = store.byId('r1')!;
    expect(waiting.title, 'Edited');
    expect(waiting.syncState, SyncState.pendingUpdate);
    expect(waiting.baseModifiedAt, opened.serverVersion);

    server
      ..offline = false
      ..calls.clear();
    await store.syncWithServer(server);
    expect(server.calls, ['save'], reason: 'never a delete and a create');
    expect(server.routines['r1']!.routine.title, 'Edited');
    expect(server.sent!.map((e) => e['id']), ['e1', 'e2']);
    final synced = store.byId('r1')!;
    expect(synced.syncState, SyncState.synced);
    expect(synced.baseModifiedAt, isNull);
    expect(DateTime.parse(synced.serverVersion!),
        DateTime.parse(server.versionOf('r1')));
    expect(told, isEmpty);
  });

  test('a second edit goes over the version the first one made', () async {
    await edit(await shared());
    await store.syncWithServer(server);
    await edit(store.byId('r1')!, title: 'Again');
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'Again');
    expect(store.byId('r1')!.syncState, SyncState.synced);
  });

  test('an edit of a routine never sent stays one create', () async {
    final made = await store.createLocal(mark: store.accountMark(), title: 'New', exercises: [_ex('Row')]);
    await edit(made, exercises: [_ex('Row'), _ex('Curl')]);
    expect(store.byId(made.id)!.syncState, SyncState.pendingCreate);
    await store.syncWithServer(server);
    expect(server.calls, ['create']);
    expect(server.routines[made.id]!.routine.title, 'Edited');
    expect(server.routines[made.id]!.exercises, hasLength(2));
    expect(store.byId(made.id)!.syncState, SyncState.synced);
  });

  test('an edit after a create whose answer was lost does not write over what '
      'was done to it since', () async {
    final made = await store.createLocal(mark: store.accountMark(), title: 'New', exercises: [_ex('Row')]);
    server.loseAnswer = true;
    await store.syncWithServer(server);
    server.loseAnswer = false;
    server.put(made.id,
        title: 'From the web',
        version: '2026-07-01T00:00:00.000Z',
        exercises: [_ex('Row')]);
    await edit(store.byId(made.id)!);
    await store.syncWithServer(server);
    expect(server.routines[made.id]!.routine.title, 'From the web');
    expect(store.byId(made.id)!.title, 'Edited');
    expect(store.byId(made.id)!.conflict!.isGone, isFalse);
    expect(server.calls, ['create', 'save']);
  });

  test('a routine changed elsewhere keeps both versions until the runner '
      'chooses, and says so once', () async {
    final opened = await shared();
    await edit(opened);
    server.put('r1',
        title: 'From the web',
        version: '2026-07-01T00:00:00.000Z',
        exercises: [_ex('Row', id: 'e1')]);
    await store.syncWithServer(server);
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'From the web');
    expect(server.calls, ['save'], reason: 'a refused edit is not sent again');
    expect(told.map((r) => r.title), ['Edited']);

    store = await open();
    final parked = store.byId('r1')!;
    expect(parked.title, 'Edited');
    expect(parked.conflict!.isGone, isFalse);

    await store.keepMine('r1');
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'Edited');
    expect(store.byId('r1')!.conflict, isNull);
    expect(store.byId('r1')!.syncState, SyncState.synced);
  });

  test('saving mine over a version that changed again asks again', () async {
    await edit(await shared());
    server.put('r1', version: '2026-07-01T00:00:00.000Z', exercises: []);
    await store.syncWithServer(server);
    await store.keepMine('r1');
    server.put('r1',
        title: 'Third', version: '2026-07-02T00:00:00.000Z', exercises: []);
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'Third');
    expect(store.byId('r1')!.conflict!.lastModifiedAt, startsWith('2026-07-02'));
  });

  test('loading the newer version replaces the edit, and keeps it when the '
      'server cannot be read', () async {
    await edit(await shared());
    server.put('r1',
        title: 'From the web',
        version: '2026-07-01T00:00:00.000Z',
        exercises: [_ex('Row', id: 'e1')]);
    await store.syncWithServer(server);
    server.offline = true;
    await expectLater(
        store.loadNewer(server, 'r1'), throwsA(isA<SocketException>()));
    expect(store.byId('r1')!.title, 'Edited');
    server.offline = false;
    expect(await store.loadNewer(server, 'r1'), isTrue);
    expect(store.byId('r1')!.title, 'From the web');
    expect(store.byId('r1')!.syncState, SyncState.synced);
    expect(store.byId('r1')!.conflict, isNull);
  });

  test('a routine deleted elsewhere keeps the edit, which can be saved as a '
      'new routine', () async {
    await edit(await shared());
    server.routines.clear();
    await store.syncWithServer(server);
    expect(told.single.conflict!.isGone, isTrue);
    expect(store.byId('r1')!.title, 'Edited');
    expect(server.calls, ['save'], reason: 'it is not brought back unasked');

    final fresh = (await store.saveAsNew('r1'))!;
    expect(store.byId('r1'), isNull);
    expect(fresh.id, isNot('r1'));
    await store.syncWithServer(server);
    expect(server.routines.keys, [fresh.id]);
    expect(server.routines[fresh.id]!.exercises, hasLength(2));
  });

  test('a save whose answer was lost is recognised, not reported', () async {
    await edit(await shared());
    server.loseAnswer = true;
    await store.syncWithServer(server);
    server.loseAnswer = false;
    expect(store.byId('r1')!.syncState, SyncState.pendingUpdate);
    await store.syncWithServer(server);
    expect(store.byId('r1')!.syncState, SyncState.synced);
    expect(told, isEmpty);
  });

  test('a form opened before a refresh brought a newer version does not write '
      'over it', () async {
    final opened = await shared();
    server.put('r1',
        title: 'From the web',
        version: '2026-07-01T00:00:00.000Z',
        exercises: [_ex('Row', id: 'e1')]);
    await store.upsertFromServer(
        server.routines['r1']!.routine.toJson(), [_ex('Row', id: 'e1')]);
    await edit(opened);
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'From the web');
    expect(store.byId('r1')!.conflict!.isGone, isFalse);
  });

  test('a refresh leaves a waiting edit alone', () async {
    await edit(await shared());
    await store.replaceFromServer([
      (
        routine: server.routines['r1']!.routine.toJson(),
        exercises: [_ex('Row', id: 'e1')],
      ),
    ]);
    expect(store.byId('r1')!.title, 'Edited');
    await store.replaceFromServer(const []);
    expect(store.byId('r1')!.title, 'Edited');
  });

  test('an edit made during the push of the last one is sent after it',
      () async {
    await edit(await shared());
    server.hold = Completer<void>();
    final push = store.syncWithServer(server);
    while (!server.calls.contains('save')) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await edit(store.byId('r1')!, title: 'Later');
    server.hold!.complete();
    await push;
    expect(store.byId('r1')!.title, 'Later');
    expect(store.byId('r1')!.syncState, SyncState.pendingUpdate);
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'Later');
    expect(told, isEmpty);
  });

  test('a routine kept here without ids sends the server\'s, so what the form '
      'cannot show is not dropped', () async {
    final opened = await shared(cached: [_ex('Row'), _ex('Curl')]);
    await edit(opened, exercises: [_ex('Curl'), _ex('Press'), _ex('Row')]);
    await store.syncWithServer(server);
    expect(server.sent!.map((e) => e['id']), ['e2', null, 'e1']);
    expect((server.sent!.first['sets'] as List).single['id'], 'e2-s0');
  });

  test('another open store sees the edit and does not turn it into a create',
      () async {
    final opened = await shared();
    final other = await open();
    await edit(opened);
    expect(other.byId('r1')!.title, 'Edited');
    expect(other.byId('r1')!.syncState, SyncState.pendingUpdate);
  });

  test('a routine being deleted here is not edited back', () async {
    final opened = await shared();
    await store.deleteLocal('r1');
    expect(await edit(opened), isNull);
    expect(store.byId('r1'), isNull);
  });

  test('a form left open across a sign out saves nothing', () async {
    final opened = await shared();
    final mark = store.accountMark();
    // Sign-out clears through an instance of its own.
    await (await open()).clear();
    expect(store.routines, isEmpty);
    await expectLater(
      store.updateLocal(opened,
          mark: mark, title: 'Edited', exercises: opened.exercises),
      throwsStateError,
    );
    expect(store.routines, isEmpty);
  });

  // decisions § 3512
  group('a form left open while its account signs out and back in', () {
    String? signedIn;

    setUp(() {
      signedIn = 'me';
      OfflineSyncStore.currentUserIdProvider = () => signedIn;
    });
    tearDown(() => OfflineSyncStore.currentUserIdProvider = null);

    Future<void> saveAfter(StoredRoutine opened) async {
      final mark = store.accountMark();
      signedIn = null;
      await (await open()).clear();
      signedIn = 'me';
      await store.updateLocal(opened,
          mark: mark, title: 'Edited', exercises: opened.exercises);
      expect(store.byId(opened.id)!.conflict, isNull,
          reason: 'the sign-out emptied the phone, not the account');
      await store.syncWithServer(server);
    }

    test('saves over the version it was opened on', () async {
      await saveAfter(await shared());
      expect(server.routines['r1']!.routine.title, 'Edited');
      expect(store.byId('r1')!.syncState, SyncState.synced);
      expect(told, isEmpty);
    });

    test('saves a routine that was never sent', () async {
      final made = await store.createLocal(
          mark: store.accountMark(), title: 'New', exercises: [_ex('Row')]);
      await saveAfter(made);
      expect(server.routines[made.id]!.routine.title, 'Edited');
      expect(store.byId(made.id)!.syncState, SyncState.synced);
      expect(told, isEmpty);
    });

    test('does not write over a change made elsewhere meanwhile', () async {
      final opened = await shared();
      server.put('r1',
          title: 'From the web',
          version: '2026-07-01T00:00:00.000Z',
          exercises: [_ex('Row', id: 'e1')]);
      await saveAfter(opened);
      expect(server.routines['r1']!.routine.title, 'From the web');
      expect(store.byId('r1')!.title, 'Edited');
      expect(told.single.conflict!.isGone, isFalse);
    });
  });

  group('a create retried after its answer was lost', () {
    late StoredRoutine made;

    setUp(() async {
      made = await store.createLocal(mark: store.accountMark(), title: 'New', exercises: [_ex('Row')]);
      server.loseAnswer = true;
      await store.syncWithServer(server);
      server.loseAnswer = false;
      expect(store.byId(made.id)!.syncState, SyncState.pendingCreate);
    });

    void editElsewhere() => server.put(made.id,
        title: 'From an app',
        version: '2026-07-01T00:00:00.000Z',
        exercises: [_ex('Row', id: 'e1'), _ex('Curl', id: 'e2')]);

    test('keeps an edit made elsewhere, and this phone takes it', () async {
      editElsewhere();
      await store.syncWithServer(server);
      expect(server.routines[made.id]!.routine.title, 'From an app');
      expect(server.routines[made.id]!.exercises, hasLength(2));
      for (final s in [store, await open()]) {
        final held = s.byId(made.id)!;
        expect(held.syncState, SyncState.synced);
        expect(held.title, 'From an app');
        expect(held.exercises.map((e) => e.id), ['e1', 'e2']);
      }
      expect(told, isEmpty);

      await edit(store.byId(made.id)!, title: 'Next');
      await store.syncWithServer(server);
      expect(server.routines[made.id]!.routine.title, 'Next',
          reason: 'the version taken is the one a later edit is made on');
    });

    test('sends an edit made here since', () async {
      await edit(store.byId(made.id)!, exercises: [_ex('Curl')]);
      await store.syncWithServer(server);
      expect(server.routines[made.id]!.routine.title, 'Edited');
      expect(store.byId(made.id)!.syncState, SyncState.synced);
      expect(told, isEmpty);
    });

    test('with an edit on both sides, keeps both and asks', () async {
      editElsewhere();
      await edit(store.byId(made.id)!);
      await store.syncWithServer(server);
      expect(server.routines[made.id]!.routine.title, 'From an app');
      expect(store.byId(made.id)!.title, 'Edited');
      expect(told.map((r) => r.title), ['Edited']);
    });

    test('an edit made here while the retry is out is kept and asked about',
        () async {
      editElsewhere();
      final reads = Completer<void>();
      server.holdRead = reads;
      final drain = store.syncWithServer(server);
      await pumpEventQueue();
      await edit(store.byId(made.id)!);
      reads.complete();
      await drain;
      server.holdRead = null;
      expect(store.byId(made.id)!.title, 'Edited');
      await store.syncWithServer(server);
      expect(server.routines[made.id]!.routine.title, 'From an app');
      expect(store.byId(made.id)!.conflict!.isGone, isFalse);
    });
  });

  test('a restored backup sends its unsent edit over the routine the account '
      'still has', () async {
    await edit(await shared());
    final backup = store.byId('r1')!.toJson();
    await store.clear();
    await store.restoreFromBackup([backup], mark: store.accountMark());
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'Edited');
    expect(store.byId('r1')!.syncState, SyncState.synced);
  });

  test('a restored backup does not write its older copy over a newer routine',
      () async {
    final backup = (await shared()).toJson();
    server.put('r1',
        title: 'Newer',
        version: '2026-07-01T00:00:00.000Z',
        exercises: [_ex('Row', id: 'e1')]);
    await store.clear();
    await store.restoreFromBackup([backup], mark: store.accountMark());
    await store.syncWithServer(server);
    expect(server.routines['r1']!.routine.title, 'Newer');
    expect(store.byId('r1')!.title, 'Newer');
  });
}
