import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_gym_store.dart';
import 'gym_account_fake.dart';

/// Fake [ApiClient] that records gym CRUD calls and lets a test inject
/// per-method failure modes. Tracks the order of operations so we can
/// assert the drain order (create → update → delete) and the sets that
/// travelled with each create/update.
/// Holds the first push open so a test can mutate the store mid-flight.
class _GatedGymApi extends _FakeGymApi {
  final pushStarted = Completer<void>();
  final _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  Future<void> _hold() async {
    if (!pushStarted.isCompleted) pushStarted.complete();
    await _gate.future;
  }

  @override
  Future<GymWorkoutRow> createGymWorkout({
    String? id,
    String? title,
    required DateTime startedAt,
    int? durationS,
    String? notes,
    bool isPublic = false,
    String? externalId,
    DateTime? lastModifiedAt,
    Map<String, dynamic>? metadata,
    List<GymSetInput> sets = const [],
    String? saveId,
  }) async {
    await _hold();
    return super.createGymWorkout(
      id: id,
      title: title,
      startedAt: startedAt,
      durationS: durationS,
      notes: notes,
      isPublic: isPublic,
      externalId: externalId,
      lastModifiedAt: lastModifiedAt,
      metadata: metadata,
      sets: sets,
    );
  }

  @override
  Future<GymEditAnswer> saveGymWorkoutEdit(
    String id, {
    required GymWorkoutCopy? seen,
    Map<String, dynamic> patch = const {},
    List<Map<String, dynamic>>? sets,
    String? saveId,
    List<String> unanswered = const [],
  }) async {
    await _hold();
    return super.saveGymWorkoutEdit(id,
        seen: seen,
        patch: patch,
        sets: sets,
        saveId: saveId,
        unanswered: unanswered);
  }
}

class _FakeGymApi extends ApiClient {
  final List<String> calls = [];
  final Map<String, List<Map<String, dynamic>>> sentSets = {};
  Set<String> failedCreates = const {};
  Set<String> failedUpdates = const {};
  Set<String> failedDeletes = const {};

  @override
  Future<GymWorkoutRow> createGymWorkout({
    String? id,
    String? title,
    required DateTime startedAt,
    int? durationS,
    String? notes,
    bool isPublic = false,
    String? externalId,
    DateTime? lastModifiedAt,
    Map<String, dynamic>? metadata,
    List<GymSetInput> sets = const [],
    String? saveId,
  }) async {
    calls.add('create:$id');
    sentSets['create:$id'] = LocalGymStore.gymSetMaps(sets);
    if (failedCreates.contains(id)) throw StateError('create failed');
    return GymWorkoutRow(
      id: id ?? 'server-generated',
      userId: 'test-user',
      title: title,
      startedAt: startedAt,
      durationS: durationS,
      notes: notes,
      isPublic: isPublic,
      externalId: externalId,
      setCount: sets.length,
      volumeKg: sets.fold(
        0.0,
        (sum, s) => sum + (s.reps ?? 0) * (s.weightKg ?? 0),
      ),
      lastModifiedAt: lastModifiedAt ?? DateTime.now().toUtc(),
      createdAt: DateTime.now().toUtc(),
      metadata: const <String, dynamic>{},
    );
  }

  @override
  Future<GymEditAnswer> saveGymWorkoutEdit(
    String id, {
    required GymWorkoutCopy? seen,
    Map<String, dynamic> patch = const {},
    List<Map<String, dynamic>>? sets,
    String? saveId,
    List<String> unanswered = const [],
  }) async {
    if (seen == null) {
      return (status: GymWorkoutSaveStatus.gone, copy: null, landed: null);
    }
    calls.add('update:$id');
    if (sets != null) sentSets['update:$id'] = sets;
    if (failedUpdates.contains(id)) throw StateError('update failed');
    return answerGymEdit(
      {'last_modified_at': seen.version, ...seen.row},
      seen.sets,
      seen: seen,
      patch: patch,
      newSets: sets,
    );
  }

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteGymWorkout(String id) async {
    calls.add('delete:$id');
    if (failedDeletes.contains(id)) throw StateError('delete failed');
  }
}

/// A server on which every workout in [finished] was finished on another
/// device: a create leaves it alone.
class _FinishedElsewhereApi extends _FakeGymApi {
  _FinishedElsewhereApi(this.finished);

  final Map<String, Map<String, dynamic>> finished;

  @override
  Future<GymWorkoutRow> createGymWorkout({
    String? id,
    String? title,
    required DateTime startedAt,
    int? durationS,
    String? notes,
    bool isPublic = false,
    String? externalId,
    DateTime? lastModifiedAt,
    Map<String, dynamic>? metadata,
    List<GymSetInput> sets = const [],
    String? saveId,
  }) async {
    calls.add('create:$id');
    return (await fetchGymWorkoutWithSets(id!))!.workout;
  }

  @override
  Future<GymEditAnswer> saveGymWorkoutEdit(
    String id, {
    required GymWorkoutCopy? seen,
    Map<String, dynamic> patch = const {},
    List<Map<String, dynamic>>? sets,
    String? saveId,
    List<String> unanswered = const [],
  }) async {
    final held = (await fetchGymWorkoutWithSets(id))!;
    final answer = answerGymEdit(
      held.workout.toJson(),
      const [],
      seen: seen,
      patch: patch,
      newSets: sets,
    );
    if (answer.status == GymWorkoutSaveStatus.saved) {
      calls.add('update:$id');
      if (sets != null) sentSets['update:$id'] = sets;
    }
    return answer;
  }

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    calls.add('fetch:$id');
    final metadata = finished[id];
    if (metadata == null) return null;
    return (
      workout: GymWorkoutRow(
        id: id,
        userId: 'test-user',
        title: 'Finished on the web',
        startedAt: DateTime.utc(2026, 6, 1),
        durationS: 1800,
        notes: null,
        isPublic: false,
        externalId: null,
        setCount: 0,
        volumeKg: 0,
        lastModifiedAt: DateTime.utc(2026, 6, 1, 1),
        createdAt: DateTime.utc(2026, 6, 1),
        metadata: metadata,
      ),
      sets: const <GymSetRow>[],
    );
  }
}

/// Records the bound the older sets were asked up to.
class _OlderSetsApi extends ApiClient {
  _OlderSetsApi([this.workouts = const []]);

  final List<String> workouts;
  DateTime? upTo;
  Completer<void>? hold;

  @override
  String? get userId => 'test-user';

  @override
  Future<List<Map<String, dynamic>>> fetchGymSetsUpTo(DateTime at) async {
    upTo = at;
    await hold?.future;
    return [
      for (final id in workouts)
        {
          'workout_id': id,
          'exercise_name': 'Bench',
          'reps': 5,
          'weight_kg': 200,
          'gym_workouts': {'started_at': '2024-03-01T08:00:00+00:00'},
        },
    ];
  }
}

/// [count] workouts a day apart, `w0` the newest, on [newest].
List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})> _page(
  int count, {
  DateTime? newest,
}) =>
    [
      for (var i = 0; i < count; i++)
        _serverWorkout(
          'w$i',
          startedAt: (newest ?? DateTime.utc(2026, 6, 1))
              .subtract(Duration(days: i)),
        ),
    ];

/// For a refresh with no workout to ask about.
Future<List<GymServerWorkout>> _noAsk(List<String> ids) =>
    throw StateError('asked about $ids');

GymSetInput _set(String name,
        {int? reps, double? kg, double? rpe, int? durationS}) =>
    (
      exerciseName: name,
      reps: reps,
      weightKg: kg,
      rpe: rpe,
      setType: null,
      durationS: durationS,
      exerciseId: null,
    );

({Map<String, dynamic> workout, List<Map<String, dynamic>> sets}) _serverWorkout(
  String id, {
  String? title,
  DateTime? startedAt,
  DateTime? lastModifiedAt,
  List<Map<String, dynamic>> sets = const [],
}) =>
    (
      workout: {
        'id': id,
        'title': title,
        'started_at':
            (startedAt ?? DateTime.utc(2026, 6, 1)).toIso8601String(),
        'duration_s': null,
        'notes': null,
        'is_public': false,
        'external_id': null,
        'set_count': sets.length,
        'volume_kg': sets.fold<double>(
          0,
          (sum, s) =>
              sum +
              ((s['reps'] as num?) ?? 0) * ((s['weight_kg'] as num?) ?? 0),
        ),
        'last_modified_at':
            (lastModifiedAt ?? DateTime.utc(2026, 6, 1)).toIso8601String(),
        'created_at': DateTime.utc(2026, 6, 1).toIso8601String(),
      },
      sets: sets,
    );

/// Tests for [LocalGymStore] — the disk-backed offline gym cache.
/// Mirrors the [LocalGearStore] coverage pattern: lifecycle (create /
/// update / delete) + drain semantics + reload after restart, plus the
/// gym-specific inline-sets handling.
void main() {
  late Directory dir;
  late LocalGymStore store;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('local_gym_store_test_');
    store = LocalGymStore();
    await store.init(overrideDirectory: dir);
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('a create under an id already stored returns it instead of logging twice',
      () async {
    final first = await store.createLocal(
      mark: store.accountMark(),
      id: 'w-1',
      title: 'Flow',
      startedAt: DateTime.utc(2026, 6, 1),
    );
    final again = await store.createLocal(
      mark: store.accountMark(),
      id: 'w-1',
      title: 'Flow again',
      startedAt: DateTime.utc(2026, 6, 2),
    );
    expect(first.id, 'w-1');
    expect(identical(first, again), isTrue);
    expect(store.workouts, hasLength(1));
    expect(store.workouts.single.row['title'], 'Flow');
  });

  test('stripping check-ins removes the score and keeps sync state and clock',
      () async {
    final w = await store.createLocal(
      mark: store.accountMark(),
      title: 'Flow',
      startedAt: DateTime.utc(2026, 6, 1),
      metadata: {
        'session_plan_id': 'p1',
        'session_checkin': {'label': 'Back?', 'score': 6},
      },
    );
    await store.createLocal(mark: store.accountMark(), title: 'Plain', startedAt: DateTime.utc(2026, 6, 2));
    await store.stripSessionCheckins();
    final after = store.byId(w.id)!;
    expect(after.row['metadata'], {'session_plan_id': 'p1'});
    expect(after.syncState, w.syncState);
    expect(after.lastModifiedAt, w.lastModifiedAt);
    expect(store.workouts, hasLength(2));
  });

  test('stripping check-ins reaches the copies kept of an unanswered save',
      () async {
    const row = {
      'id': 'w-1',
      'started_at': '2026-06-01T00:00:00.000Z',
      'metadata': {
        'session_plan_id': 'p1',
        'session_checkin': {'label': 'Back?', 'score': 6},
      },
    };
    const copy = GymWorkoutCopy(row: row, sets: [], version: 'v');
    await store.persist(StoredGymWorkout(
      row: row,
      sets: const [],
      syncState: GymSyncState.pendingUpdate,
      base: copy,
      sent: const [copy, copy],
      creates: const [copy],
    ));
    await store.stripSessionCheckins();
    final reopened = LocalGymStore();
    await reopened.init(overrideDirectory: dir);
    final after = reopened.byId('w-1')!;
    expect(after.sent, hasLength(2));
    expect(after.creates, hasLength(1));
    expect(jsonEncode(after.toJson()), isNot(contains('session_checkin')));
  });

  test('stripping check-ins stops at a wipe instead of writing the next row back',
      () async {
    final checkedIn = [
      for (final id in ['a', 'b'])
        (
          workout: {
            ..._serverWorkout(id).workout,
            'metadata': {
              'session_checkin': {'label': 'Back?', 'score': 6},
            },
          },
          sets: const <Map<String, dynamic>>[],
        ),
    ];
    await store.replaceFromServer(checkedIn);

    final strip = store.stripSessionCheckins();
    final wipe = store.clear();
    await Future.wait([strip, wipe]);
    await store.debugWritesSettled();

    expect(store.rowsById, isEmpty);
    expect(
      [
        for (final f in dir.listSync().whereType<File>())
          if (!f.path.endsWith('index.json')) f.path,
      ],
      isEmpty,
    );
  });

  group('workouts cache (revision-keyed)', () {
    test('repeated reads with no mutation return the identical cached list',
        () async {
      await store.createLocal(
        mark: store.accountMark(),
        title: 'A',
        startedAt: DateTime.utc(2026, 6, 1),
        sets: [_set('Bench', reps: 5, kg: 60)],
      );
      final first = store.workouts;
      final second = store.workouts;
      expect(identical(first, second), isTrue,
          reason: 'A read with no intervening mutation must hit the cache, '
              'not re-sort the whole history.');
    });

    test('a mutation invalidates the cache and the new workout sorts in',
        () async {
      await store.createLocal(
        mark: store.accountMark(),
        title: 'older',
        startedAt: DateTime.utc(2026, 6, 1),
        sets: [_set('Bench', reps: 5, kg: 60)],
      );
      final before = store.workouts;
      expect(before, hasLength(1));
      await store.createLocal(
        mark: store.accountMark(),
        title: 'newer',
        startedAt: DateTime.utc(2026, 6, 5),
        sets: [_set('Squat', reps: 5, kg: 100)],
      );
      final after = store.workouts;
      expect(identical(before, after), isFalse,
          reason: 'A mutation must bump storeRevision so the getter recomputes.');
      expect(after, hasLength(2));
      expect(after.first.row['title'], 'newer',
          reason: 'Newest-started stays first after the cache refresh.');
    });
  });

  group('createLocal', () {
    test('mints a v4 UUID and marks the workout pendingCreate', () async {
      final stored = await store.createLocal(
        mark: store.accountMark(),
        title: 'Push day',
        startedAt: DateTime.utc(2026, 6, 2, 8),
        sets: [_set('Bench', reps: 8, kg: 60, rpe: 8)],
      );
      expect(
          stored.id,
          matches(RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(stored.syncState, GymSyncState.pendingCreate);
      expect(stored.sets, hasLength(1));
      expect(stored.sets.first['exercise_name'], 'Bench');
      expect(store.workouts, hasLength(1));
      expect(store.hasPending, isTrue);
    });

    test('survives a store reload with its sets', () async {
      await store.createLocal(
        mark: store.accountMark(),
        title: 'Leg day',
        startedAt: DateTime.utc(2026, 6, 2),
        sets: [_set('Squat', reps: 5, kg: 100), _set('Squat', reps: 5, kg: 100)],
      );
      final fresh = LocalGymStore();
      await fresh.init(overrideDirectory: dir);
      expect(fresh.workouts, hasLength(1));
      expect(fresh.workouts.first.row['title'], 'Leg day');
      expect(fresh.workouts.first.sets, hasLength(2));
      expect(fresh.workouts.first.sets.last['weight_kg'], 100);
    });

    test('workouts are sorted newest-started first', () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Older', startedAt: DateTime.utc(2026, 6, 1));
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Newer', startedAt: DateTime.utc(2026, 6, 3));
      expect(store.workouts.first.row['title'], 'Newer');
      expect(store.workouts.last.row['title'], 'Older');
    });
  });

  group('schema version (_v)', () {
    test('a persisted record carries the current schema version', () async {
      final stored =
          await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2));
      final raw = jsonDecode(
              File('${dir.path}/${stored.id}.json').readAsStringSync())
          as Map<String, dynamic>;
      expect(raw[kLocalStoreVersionKey], kLocalStoreSchemaVersion);
    });

    test('a legacy (unstamped) record still loads via the migration hook',
        () async {
      final legacy = {
        'row': {
          'id': 'legacy',
          'title': 'Old',
          'started_at': DateTime.utc(2026, 6, 1).toIso8601String(),
          'duration_s': null,
          'notes': null,
          'is_public': false,
          'external_id': null,
          'last_modified_at': DateTime.utc(2026, 6, 1).toIso8601String(),
          'created_at': DateTime.utc(2026, 6, 1).toIso8601String(),
        },
        'sets': const [],
        'sync_state': 'synced',
        'last_modified_at': DateTime.utc(2026, 6, 1).toIso8601String(),
      };
      File('${dir.path}/legacy.json').writeAsStringSync(jsonEncode(legacy));

      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.byId('legacy'), isNotNull);
    });
  });

  group('updateLocal', () {
    test('pendingCreate stays pendingCreate and replaces sets', () async {
      final stored = await store.createLocal(
        mark: store.accountMark(),
        title: 'Draft',
        startedAt: DateTime.utc(2026, 6, 2),
        sets: [_set('Bench', reps: 8, kg: 60)],
      );
      await store.updateLocal(stored.id,
          title: 'Push day', sets: [_set('Bench', reps: 10, kg: 62.5)]);
      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.workouts.first.syncState, GymSyncState.pendingCreate);
      expect(reloaded.workouts.first.row['title'], 'Push day');
      expect(reloaded.workouts.first.sets.single['reps'], 10);
    });

    test('flips synced→pendingUpdate', () async {
      await store.replaceFromServer([_serverWorkout('abc-123', title: 'Old')]);
      expect(store.hasPending, isFalse);
      await store.updateLocal('abc-123', title: 'Edited');
      expect(store.hasPending, isTrue);
      expect(store.byId('abc-123')!.row['title'], 'Edited');
    });

    test('omitted set list is preserved on a field-only edit', () async {
      final stored = await store.createLocal(
        mark: store.accountMark(),
        startedAt: DateTime.utc(2026, 6, 2),
        sets: [_set('Bench', reps: 8, kg: 60)],
      );
      await store.updateLocal(stored.id, title: 'Renamed');
      expect(store.byId(stored.id)!.sets, hasLength(1));
    });
  });

  group('deleteLocal', () {
    test('pendingCreate workouts disappear without a tombstone', () async {
      final stored =
          await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2));
      await store.deleteLocal(stored.id);
      expect(store.workouts, isEmpty);
      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.workouts, isEmpty);
      expect(reloaded.hasPending, isFalse);
    });

    test('synced workouts become pendingDelete tombstones', () async {
      await store.replaceFromServer([_serverWorkout('abc-123')]);
      await store.deleteLocal('abc-123');
      expect(store.workouts, isEmpty,
          reason: 'tombstones don\'t appear in the live list');
      expect(store.byId('abc-123'), isNull);
      expect(store.hasPending, isTrue);
    });
  });

  group('replaceFromServer', () {
    test('overwrites synced rows but preserves pendingCreate', () async {
      final mine =
          await store.createLocal(mark: store.accountMark(), title: 'Mine', startedAt: DateTime.utc(2026, 6, 2));
      await store.replaceFromServer([_serverWorkout('server-1', title: 'Server')]);
      expect(store.workouts.any((w) => w.id == mine.id), isTrue,
          reason: 'pendingCreate workout must survive a server refresh');
      expect(store.workouts.any((w) => w.id == 'server-1'), isTrue);
    });

    test('preserves pendingUpdate edits across refresh', () async {
      await store.replaceFromServer([_serverWorkout('abc-123', title: 'Server')]);
      await store.updateLocal('abc-123', title: 'My edit');
      await store.replaceFromServer([_serverWorkout('abc-123', title: 'Server')]);
      expect(store.byId('abc-123')!.row['title'], 'My edit',
          reason: 'pendingUpdate edits override the server copy until drained');
    });

    test('hydrates server sets', () async {
      await store.replaceFromServer([
        _serverWorkout('abc-123', sets: [
          {'exercise_name': 'Deadlift', 'reps': 3, 'weight_kg': 140, 'rpe': 9},
        ]),
      ]);
      expect(store.byId('abc-123')!.sets.single['exercise_name'], 'Deadlift');
    });

    test('newer-wins: a stale server fetch does not clobber a locally-newer '
        'synced copy', () async {
      await store.replaceFromServer([
        _serverWorkout('w1',
            title: 'Recent', lastModifiedAt: DateTime.utc(2026, 6, 2)),
      ]);
      // A second fetch returns an OLDER copy (read-replica lag) — must keep
      // the more-recent local copy.
      await store.replaceFromServer([
        _serverWorkout('w1',
            title: 'Stale', lastModifiedAt: DateTime.utc(2026, 6, 1)),
      ]);
      expect(store.byId('w1')!.row['title'], 'Recent');
    });

    test('newer-wins: a newer server fetch overwrites the synced copy',
        () async {
      await store.replaceFromServer([
        _serverWorkout('w1',
            title: 'Old', lastModifiedAt: DateTime.utc(2026, 6, 1)),
      ]);
      await store.replaceFromServer([
        _serverWorkout('w1',
            title: 'New', lastModifiedAt: DateTime.utc(2026, 6, 2)),
      ]);
      expect(store.byId('w1')!.row['title'], 'New');
    });

    test(
        'a count-windowed fetch (fetchLimit) preserves synced rows older than '
        'the returned page — does not wipe history beyond the newest N',
        () async {
      // Seed two synced workouts: an old one (Jan) and a newer one (Jun).
      await store.replaceFromServer([
        _serverWorkout('old', title: 'January', startedAt: DateTime.utc(2026, 1, 1)),
        _serverWorkout('new', title: 'June', startedAt: DateTime.utc(2026, 6, 1)),
      ]);
      expect(store.byId('old'), isNotNull);

      // A later "newest N" hydrate returns a FULL page (limit 1) of only the
      // newest workout. The old one is outside the fetch window, so it must be
      // preserved rather than pruned as if deleted.
      await store.replaceFromServer(
        [_serverWorkout('new', title: 'June', startedAt: DateTime.utc(2026, 6, 1))],
        fetchLimit: 1,
      );
      expect(store.byId('old'), isNotNull,
          reason: 'a synced workout older than the page must survive');
      expect(store.byId('new'), isNotNull);

      // The on-disk state must agree — a fresh store still reads both back.
      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.byId('old'), isNotNull);
    });

    test(
        'a partial page (count below fetchLimit) is still a full replace — '
        'an absent synced row is a real deletion', () async {
      await store.replaceFromServer([
        _serverWorkout('old', startedAt: DateTime.utc(2026, 1, 1)),
        _serverWorkout('new', startedAt: DateTime.utc(2026, 6, 1)),
      ]);
      // The page (1 row) is BELOW the limit of 100, so it's the complete set:
      // the missing 'old' was genuinely deleted server-side and must be pruned.
      await store.replaceFromServer(
        [_serverWorkout('new', startedAt: DateTime.utc(2026, 6, 1))],
        fetchLimit: 100,
      );
      expect(store.byId('old'), isNull,
          reason: 'a sub-limit page is the full set; deletion propagates');
      expect(store.byId('new'), isNotNull);
    });
  });

  group('_rewriteAll crash-atomic ordering', () {
    List<String> jsonFiles() => dir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.endsWith('.json'))
        .where((n) => n != 'index.json')
        .toList();
    List<String> tmpFiles() => dir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.endsWith('.tmp'))
        .toList();

    test('removes files for ids dropped server-side, keeps pending, no temp '
        'files left', () async {
      await store.replaceFromServer([
        _serverWorkout('w1', title: 'One'),
        _serverWorkout('w2', title: 'Two'),
      ]);
      final mine = await store.createLocal(
          mark: store.accountMark(),
          title: 'Offline', startedAt: DateTime.utc(2026, 6, 4));
      expect(jsonFiles(), hasLength(3));

      // Server no longer returns w2 — replaceFromServer must clean up its
      // orphaned file without wiping the directory or losing the pending
      // create.
      await store.replaceFromServer([_serverWorkout('w1', title: 'One')]);

      expect(store.byId('w1'), isNotNull);
      expect(store.byId('w2'), isNull);
      expect(store.byId(mine.id), isNotNull,
          reason: 'pendingCreate survives the rewrite');
      expect(tmpFiles(), isEmpty, reason: 'atomic writes leave no .tmp behind');

      // The on-disk state must match the live rows exactly — a fresh store
      // reads back only w1 + the pending create.
      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.workouts.map((w) => w.id).toSet(), {'w1', mine.id});
    });

    test('cold load sweeps a stale atomic-write orphan but spares a fresh one',
        () async {
      // writeStringAtomic leaves `<name>.json.<n>.tmp` behind when the process
      // dies between flush and rename. Every listing here filters on `.json`,
      // so the orphan is invisible to the store and would sit on disk forever
      // holding a full row. The age gate keeps the sweep off the temp file of
      // a genuinely concurrent writer (background_sync holds its own instance
      // over this same directory).
      final stale = File('${dir.path}/w-crashed.json.0.tmp')
        ..writeAsStringSync('{"id":"w-crashed"}')
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      final fresh = File('${dir.path}/w-inflight.json.1.tmp')
        ..writeAsStringSync('{"id":"w-inflight"}');

      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);

      expect(stale.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue,
          reason: 'a write still in flight must not lose its temp file');
    });

    test('a no-change refresh performs zero atomic rewrites (diff-before-write)',
        () async {
      await store.replaceFromServer([
        _serverWorkout('w1', title: 'One'),
        _serverWorkout('w2', title: 'Two'),
      ]);
      final afterFirst = store.rewriteAtomicWrites;
      expect(afterFirst, greaterThan(0),
          reason: 'the initial ingest writes the rows');

      // Identical server payload — every row is byte-identical on disk, so the
      // refresh must skip every per-row fsync (the write-amplification fix).
      await store.replaceFromServer([
        _serverWorkout('w1', title: 'One'),
        _serverWorkout('w2', title: 'Two'),
      ]);
      expect(store.rewriteAtomicWrites, afterFirst,
          reason: 'an unchanged refresh must not re-write any row');

      // A single changed row rewrites only itself.
      await store.replaceFromServer([
        _serverWorkout('w1', title: 'One CHANGED'),
        _serverWorkout('w2', title: 'Two'),
      ]);
      expect(store.rewriteAtomicWrites, afterFirst + 1,
          reason: 'only the changed row is re-written');
      expect(store.byId('w1')!.row['title'], 'One CHANGED');

      // The skip kept the unchanged files intact — a fresh store reads both.
      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.workouts.map((w) => w.id).toSet(), {'w1', 'w2'});
    });

    test('per-write failure isolation: one bad row keeps its prior state, '
        'other rows still rewrite, orphans still cleaned', () async {
      // A directory sitting where a row file should be makes that row's
      // atomic rename fail, while the other rows write normally.
      Directory('${dir.path}/bad.json').createSync();
      // A stale file for an id no longer in the store — must be cleaned.
      File('${dir.path}/orphan.json').writeAsStringSync('{}');

      // replaceFromServer rebuilds _rows then calls _rewriteAll. The 'bad'
      // write throws; without per-write isolation the whole rewrite would
      // abort (ok-2 unwritten, orphan never deleted) and the exception
      // would surface here.
      await store.replaceFromServer([
        _serverWorkout('ok-1', title: 'One'),
        _serverWorkout('ok-2', title: 'Two'),
        _serverWorkout('bad', title: 'Bad'),
      ]);

      expect(jsonFiles(), containsAll(['ok-1.json', 'ok-2.json']),
          reason: 'the good rows write despite the bad one failing');
      expect(jsonFiles(), isNot(contains('orphan.json')),
          reason: 'orphan cleanup still runs after a write failure');
      expect(Directory('${dir.path}/bad.json').existsSync(), isTrue,
          reason: "the bad row's prior on-disk state is kept, not deleted");
      expect(tmpFiles(), isEmpty,
          reason: 'a failed atomic write cleans up its own .tmp sibling');
      expect(store.byId('ok-1'), isNotNull);
      expect(store.byId('ok-2'), isNotNull);
    });
  });

  group('syncWithServer drain', () {
    test('drains pendingCreate via createGymWorkout with the local id + sets',
        () async {
      final api = _FakeGymApi();
      final stored = await store.createLocal(
        mark: store.accountMark(),
        title: 'Push day',
        startedAt: DateTime.utc(2026, 6, 2),
        sets: [_set('Bench', reps: 8, kg: 60)],
      );

      final drained = await store.syncWithServer(api);

      expect(drained, 1);
      expect(api.calls.single, 'create:${stored.id}',
          reason:
              'pendingCreate must use the local-minted id so server + cache stay in lockstep.');
      expect(api.sentSets['create:${stored.id}']!.single['exercise_name'], 'Bench');
      expect(store.hasPending, isFalse);
    });

    test('drains pendingUpdate via saveGymWorkoutEdit', () async {
      await store.replaceFromServer([_serverWorkout('srv-1', title: 'Old')]);
      await store.updateLocal('srv-1',
          title: 'New', sets: [_set('Row', reps: 12, kg: 40)]);
      final api = _FakeGymApi();

      final drained = await store.syncWithServer(api);

      expect(drained, 1);
      expect(api.calls.single, 'update:srv-1');
      expect(api.sentSets['update:srv-1']!.single['exercise_name'], 'Row');
      expect(store.hasPending, isFalse);
    });

    test('a draft of a workout finished elsewhere gives it the sets logged here',
        () async {
      await store.replaceFromServer([_serverWorkout('srv-1', title: 'Leg day')]);
      await store.updateLocal('srv-1',
          durationS: 600,
          sets: [_set('Squat', reps: 5, kg: 80)],
          metadata: {
            'routine_id': 'r1',
            'gym_session_draft': {'saved_at': 'x', 'results': []},
          });
      final api = _FinishedElsewhereApi({
        'srv-1': {'routine_id': 'r1', 'gym_adherence': 'completed'},
      });

      await store.syncWithServer(api);

      expect(api.calls, ['fetch:srv-1', 'fetch:srv-1', 'update:srv-1']);
      expect(api.sentSets['update:srv-1']!.single['exercise_name'], 'Squat');
      final kept = store.byId('srv-1')!;
      expect(kept.syncState, GymSyncState.synced);
      expect(kept.row['title'], 'Finished on the web');
      expect((kept.row['metadata'] as Map).containsKey('gym_session_draft'),
          isFalse);
      expect((kept.row['metadata'] as Map)['gym_adherence'], 'completed');
      expect(store.hasPending, isFalse);

      await store.syncWithServer(api);
      expect(api.calls, hasLength(3), reason: 'and it is not sent again');
    });

    test('a draft whose create was never acknowledged is replaced by it too', () async {
      final stored = await store.createLocal(
        mark: store.accountMark(),
        startedAt: DateTime.utc(2026, 6, 1),
        sets: [_set('Squat', reps: 5, kg: 80)],
        metadata: {
          'routine_id': 'r1',
          'gym_session_draft': {'saved_at': 'x', 'results': []},
        },
      );
      final api = _FinishedElsewhereApi({
        stored.id: {'routine_id': 'r1'},
      });

      await store.syncWithServer(api);

      final kept = store.byId(stored.id)!;
      expect(kept.syncState, GymSyncState.synced);
      expect((kept.row['metadata'] as Map).containsKey('gym_session_draft'),
          isFalse);
      expect(store.hasPending, isFalse);
    });

    test('any other refused push stays pending for the next drain', () async {
      await store.replaceFromServer([_serverWorkout('srv-1', title: 'Old')]);
      await store.updateLocal('srv-1', title: 'New');
      final api = _FakeGymApi()..failedUpdates = {'srv-1'};

      await store.syncWithServer(api);

      expect(store.byId('srv-1')!.row['title'], 'New');
      expect(store.hasPending, isTrue);
    });

    test('drains pendingDelete via deleteGymWorkout + drops the local row',
        () async {
      await store.replaceFromServer([_serverWorkout('kill-me')]);
      await store.deleteLocal('kill-me');
      final api = _FakeGymApi();

      final drained = await store.syncWithServer(api);

      expect(drained, 1);
      expect(api.calls.single, 'delete:kill-me');
      expect(store.byId('kill-me'), isNull);
      expect(store.hasPending, isFalse);
    });

    test('mixed queue: every state hits the server', () async {
      await store.replaceFromServer([
        _serverWorkout('sync-edit', title: 'Old'),
        _serverWorkout('sync-kill'),
      ]);
      final created =
          await store.createLocal(mark: store.accountMark(), title: 'Fresh', startedAt: DateTime.utc(2026, 6, 2));
      await store.updateLocal('sync-edit', title: 'Edited');
      await store.deleteLocal('sync-kill');

      final api = _FakeGymApi();
      final drained = await store.syncWithServer(api);

      expect(drained, 3);
      expect(
          api.calls,
          containsAll(
              ['create:${created.id}', 'update:sync-edit', 'delete:sync-kill']));
      expect(store.workouts.map((w) => w.id).toSet(), {'sync-edit', created.id});
    });

    test('per-row failure isolation: failing create leaves the row pending',
        () async {
      final stored =
          await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2));
      final api = _FakeGymApi()..failedCreates = {stored.id};

      final drained = await store.syncWithServer(api);

      expect(drained, 0);
      expect(store.hasPending, isTrue);
    });

    test('an edit during a push stays pending instead of being marked synced',
        () async {
      // The drain snapshots the rows, awaits the network, then marks. Marking
      // by id alone flipped WHATEVER was resident at that later moment, so an
      // edit made during the push was recorded as synced and never sent —
      // replaceFromServer's newer-wins then keeps the local copy, so the
      // divergence is permanent and invisible on both sides.
      await store.replaceFromServer([_serverWorkout('srv-1', title: 'Old')]);
      await store.updateLocal('srv-1', title: 'Pushing');
      final api = _GatedGymApi();

      final drain = store.syncWithServer(api);
      await api.pushStarted.future;
      await store.updateLocal('srv-1', title: 'Edited mid-push');
      api.release();
      await drain;

      expect(store.byId('srv-1')!.syncState, GymSyncState.pendingUpdate,
          reason: 'the edit never reached the server, so it is still pending');
      expect(store.byId('srv-1')!.row['title'], 'Edited mid-push');
      expect(store.hasPending, isTrue);
    });

    test('a delete queued during a push is not flipped to synced', () async {
      // Worse variant: marking the fresh tombstone synced left the server row
      // alive with no local record that it should be gone.
      await store.replaceFromServer([_serverWorkout('srv-2', title: 'Old')]);
      await store.updateLocal('srv-2', title: 'Pushing');
      final api = _GatedGymApi();

      final drain = store.syncWithServer(api);
      await api.pushStarted.future;
      await store.deleteLocal('srv-2');
      api.release();
      await drain;

      expect(store.hasPending, isTrue,
          reason: 'the tombstone must survive to be pushed on the next drain');
      expect(api.calls, ['update:srv-2']);

      final next = _FakeGymApi();
      await store.syncWithServer(next);
      expect(next.calls, ['delete:srv-2']);
    });

    test('a second drain while one is in flight is a no-op', () async {
      // session_detail_screen fires syncWithServer unawaited and several
      // screens drain on both a refresh and a connectivity return, so two
      // concurrent drains over one store are reachable — they would push the
      // same row twice and race each other's state writes.
      final stored =
          await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2));
      final api = _GatedGymApi();

      final first = store.syncWithServer(api);
      await api.pushStarted.future;
      final second = await store.syncWithServer(api);
      api.release();

      expect(second, 0);
      expect(await first, 1);
      expect(api.calls, ['create:${stored.id}'],
          reason: 'the row must be pushed exactly once');
    });

    test('clean store: syncWithServer is a no-op (drained=0)', () async {
      final api = _FakeGymApi();
      final drained = await store.syncWithServer(api);
      expect(drained, 0);
      expect(api.calls, isEmpty);
    });
  });

  group('summary index (index.json)', () {
    Map<String, dynamic> readIndexFile() => jsonDecode(
            File('${dir.path}/index.json').readAsStringSync())
        as Map<String, dynamic>;
    List<Map<String, dynamic>> indexSummaries() =>
        (readIndexFile()['summaries'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();

    test('a create writes a summary carrying the windowed fields', () async {
      final stored = await store.createLocal(
        mark: store.accountMark(),
        title: 'Push day',
        startedAt: DateTime.utc(2026, 6, 2, 8),
        sets: [_set('Bench', reps: 8, kg: 60), _set('Bench', reps: 8, kg: 60)],
      );
      final summaries = indexSummaries();
      expect(summaries, hasLength(1));
      final s = summaries.single;
      expect(s['id'], stored.id);
      expect(s['sync_state'], 'pending_create');
      expect(s['title'], 'Push day');
      expect(s['set_count'], 2);
      expect(s['started_at'], isNotNull);
      expect(readIndexFile()[kLocalStoreVersionKey], kLocalStoreSchemaVersion);
    });

    test('an update refreshes the summary in place', () async {
      final stored = await store.createLocal(
        mark: store.accountMark(),
        title: 'Draft',
        startedAt: DateTime.utc(2026, 6, 2),
        sets: [_set('Bench', reps: 8, kg: 60)],
      );
      await store.updateLocal(stored.id,
          title: 'Renamed', sets: [_set('Bench', reps: 8, kg: 60), _set('Row')]);
      final s = indexSummaries().single;
      expect(s['title'], 'Renamed');
      expect(s['set_count'], 2);
    });

    test('a pendingCreate delete drops the summary', () async {
      final stored =
          await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2));
      await store.deleteLocal(stored.id);
      expect(indexSummaries(), isEmpty);
    });

    test('a synced delete (tombstone) removes the row from the index', () async {
      await store.replaceFromServer([_serverWorkout('kill-me')]);
      expect(indexSummaries().map((s) => s['id']), contains('kill-me'));
      await store.deleteLocal('kill-me');
      expect(indexSummaries().map((s) => s['id']), isNot(contains('kill-me')),
          reason: 'a tombstone is not a live row and must leave the index');
    });

    test('rewriteAll (via replaceFromServer) rebuilds the index to live rows',
        () async {
      await store.replaceFromServer([
        _serverWorkout('w1', title: 'One'),
        _serverWorkout('w2', title: 'Two'),
      ]);
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Offline', startedAt: DateTime.utc(2026, 6, 4));
      await store.replaceFromServer([_serverWorkout('w1', title: 'One')]);
      final ids = indexSummaries().map((s) => s['id']).toSet();
      expect(ids.contains('w1'), isTrue);
      expect(ids.contains('w2'), isFalse,
          reason: 'a server-dropped row leaves the index');
      expect(ids, hasLength(2), reason: 'w1 + the surviving pendingCreate');
    });

    test('restoreFromBackup writes the index once for the batch', () async {
      final imported = await store.restoreFromBackup([
        StoredGymWorkout(
          row: {
            'id': 'r1',
            'title': 'Restored A',
            'started_at': DateTime.utc(2026, 6, 1).toIso8601String(),
          },
          sets: const [],
          syncState: GymSyncState.synced,
        ).toJson(),
        StoredGymWorkout(
          row: {
            'id': 'r2',
            'title': 'Restored B',
            'started_at': DateTime.utc(2026, 6, 2).toIso8601String(),
          },
          sets: const [],
          syncState: GymSyncState.synced,
        ).toJson(),
      ], mark: store.accountMark());
      expect(imported, 2);
      expect(indexSummaries().map((s) => s['id']).toSet(), {'r1', 'r2'});
    });

    test('cold-load self-heals when index.json is deleted', () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Kept', startedAt: DateTime.utc(2026, 6, 2));
      File('${dir.path}/index.json').deleteSync();

      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.workouts, hasLength(1));
      expect(File('${dir.path}/index.json').existsSync(), isTrue,
          reason: 'a missing index is rebuilt + persisted on cold-load');
    });

    test('cold-load self-heals when an orphan row file is not in the index',
        () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Kept', startedAt: DateTime.utc(2026, 6, 2));
      // A row file the on-disk index doesn't know about (a crash between the
      // row write and the index flush) — drift must trigger a full-walk
      // rebuild so the orphan is picked up.
      final orphan = StoredGymWorkout(
        row: {
          'id': 'orphan',
          'title': 'Orphan',
          'started_at': DateTime.utc(2026, 6, 3).toIso8601String(),
        },
        sets: const [],
        syncState: GymSyncState.synced,
      );
      File('${dir.path}/orphan.json').writeAsStringSync(jsonEncode(orphan.toJson()));

      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.workouts.map((w) => w.id), contains('orphan'),
          reason: 'drift forced a rebuild that picked up the orphan');
      expect(reloaded.workouts, hasLength(2),
          reason: 'the kept create + the orphan');
      expect((jsonDecode(File('${dir.path}/index.json').readAsStringSync())
              as Map<String, dynamic>)['summaries'],
          hasLength(2));
    });

    test('debugReadIndex tolerates a structurally-invalid index', () async {
      await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2));
      // summaries is not a List → structurally invalid → null, never a throw.
      File('${dir.path}/index.json')
          .writeAsStringSync(jsonEncode({'_v': 1, 'summaries': 'nope'}));
      expect(await store.debugReadIndex(), isNull);
      // A malformed element (no String id) is also a miss.
      File('${dir.path}/index.json').writeAsStringSync(jsonEncode({
        '_v': 1,
        'summaries': [
          {'no_id': true}
        ],
      }));
      expect(await store.debugReadIndex(), isNull);
      // Outright garbage.
      File('${dir.path}/index.json').writeAsStringSync('{ not json');
      expect(await store.debugReadIndex(), isNull);
    });

    test('a structurally-invalid index forces a clean cold-load rebuild',
        () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Kept', startedAt: DateTime.utc(2026, 6, 2));
      File('${dir.path}/index.json')
          .writeAsStringSync(jsonEncode({'_v': 1, 'summaries': 'nope'}));

      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      expect(reloaded.workouts, hasLength(1));
      expect(await reloaded.debugReadIndex(), isNotNull,
          reason: 'cold-load rebuilt a valid index over the corrupt one');
    });
  });

  group('windowed queries', () {
    test('loadInWindow returns rows in the half-open [from, to) day window',
        () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Day 1', startedAt: DateTime.utc(2026, 6, 1, 9));
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Day 2 AM', startedAt: DateTime.utc(2026, 6, 2, 6));
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Day 2 PM', startedAt: DateTime.utc(2026, 6, 2, 20));
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Day 3', startedAt: DateTime.utc(2026, 6, 3, 0));

      final inDay2 = await store.loadInWindow(
          DateTime.utc(2026, 6, 2), DateTime.utc(2026, 6, 3));
      expect(inDay2.map((w) => w.row['title']).toSet(), {'Day 2 AM', 'Day 2 PM'},
          reason: 'the day-3 00:00 row is excluded by the half-open upper bound');
    });

    test('estimateRowsInWindow counts from the index without hydrating',
        () async {
      await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2, 6));
      await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 2, 20));
      await store.createLocal(mark: store.accountMark(), startedAt: DateTime.utc(2026, 6, 4));
      final n = await store.estimateRowsInWindow(
          DateTime.utc(2026, 6, 2), DateTime.utc(2026, 6, 3));
      expect(n, 2);
    });

    test('loadInWindow hydrates the full row (with its sets)', () async {
      await store.createLocal(
        mark: store.accountMark(),
        title: 'Leg day',
        startedAt: DateTime.utc(2026, 6, 2, 8),
        sets: [_set('Squat', reps: 5, kg: 100)],
      );
      final fresh = LocalGymStore();
      await fresh.init(overrideDirectory: dir);
      final inWindow = await fresh.loadInWindow(
          DateTime.utc(2026, 6, 2), DateTime.utc(2026, 6, 3));
      expect(inWindow.single.sets.single['exercise_name'], 'Squat');
    });
  });

  group('markSynced flow still works with the index', () {
    test('a drained pendingCreate flips to synced in the index', () async {
      final api = _FakeGymApi();
      final stored = await store.createLocal(
          mark: store.accountMark(),
          title: 'Push', startedAt: DateTime.utc(2026, 6, 2));
      await store.syncWithServer(api);
      expect(store.byId(stored.id)!.syncState, GymSyncState.synced);
      final summaries = (jsonDecode(
                  File('${dir.path}/index.json').readAsStringSync())
              as Map<String, dynamic>)['summaries'] as List;
      expect(summaries.single['sync_state'], 'synced',
          reason: 'markSynced persists via asSynced → persist → index flush');
    });
  });

  group('older-history mark', () {
    File mark() => File('${dir.path}/older_history.mark');

    Future<LocalGymStore> restarted() async {
      final reloaded = LocalGymStore();
      await reloaded.init(overrideDirectory: dir);
      return reloaded;
    }

    test('a fresh store, or one of workouts never sent, has nothing behind it',
        () async {
      expect(store.olderSetsMissing, isFalse);
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Offline', startedAt: DateTime.utc(2026, 6, 1));
      expect(mark().existsSync(), isFalse);
      expect((await restarted()).olderSetsMissing, isFalse);
    });

    group('after a restore made signed out (decisions § 3454)', () {
      Map<String, dynamic> archived(String id) => {
            'row': {'id': id, 'started_at': '2026-06-01T07:00:00Z'},
            'sets': const <Object>[],
          };

      test('signed out, the restored workouts are all there is, restarts '
          'included', () async {
        await store.restoreFromBackup([archived('a'), archived('b')], mark: store.accountMark());
        await store.ensureOlderSets(null);
        expect(store.olderSetsMissing, isFalse);
        expect(store.olderSetsFailed, isFalse);
        final reloaded = await restarted();
        await reloaded.ensureOlderSets(null);
        expect(reloaded.olderSetsMissing, isFalse);
      });

      test('signed in, the account may hold more before anything is sent',
          () async {
        await store.restoreFromBackup([archived('a')], mark: store.accountMark());
        final api = _OlderSetsApi(['newer'])..hold = Completer<void>();
        final read = store.ensureOlderSets(api);
        expect(store.olderSetsMissing, isTrue);
        api.hold!.complete();
        await read;
        expect(store.olderSetsMissing, isFalse);
        expect(store.olderSets.map((s) => s.workoutId), ['newer']);
      });

      test('once sent, it is not known to be everything until a refresh lands',
          () async {
        await store.restoreFromBackup([archived('a'), archived('b')], mark: store.accountMark());
        await store.syncWithServer(_FakeGymApi());
        expect(store.olderSetsMissing, isTrue);
        expect((await restarted()).olderSetsMissing, isTrue);

        await expectLater(
            store.refreshFromServer(() async => throw Exception('offline'),
                api: _FakeGymApi(), fetchLimit: kGymFetchLimit, ask: _noAsk),
            throwsException);
        expect(store.olderSetsMissing, isTrue);

        await store.refreshFromServer(() async => _page(3),
            api: _FakeGymApi(), fetchLimit: kGymFetchLimit, ask: _noAsk);
        expect(store.olderSetsMissing, isFalse);
        expect((await restarted()).olderSetsMissing, isFalse);
      });

      test('the read behind it reaches workouts newer than the backup',
          () async {
        await store.restoreFromBackup([archived('a')], mark: store.accountMark());
        await store.syncWithServer(_FakeGymApi());
        final api = _OlderSetsApi();
        final before = DateTime.now();
        await store.ensureOlderSets(api);
        expect(api.upTo!.isBefore(before), isFalse);
      });

      test('a sign-out forgets that anyone signed in', () async {
        await store.restoreFromBackup([archived('a')], mark: store.accountMark());
        store.noteSignIn(_OlderSetsApi());
        expect(store.olderSetsMissing, isTrue);
        await store.clear();
        expect(store.olderSetsMissing, isFalse);
        await store.restoreFromBackup([archived('b')], mark: store.accountMark());
        expect(store.olderSetsMissing, isFalse);

        // A screen still open can ask while the session is on its way out.
        store.noteSignIn(_OlderSetsApi());
        await store.ensureOlderSets(null);
        expect(store.olderSetsMissing, isFalse);
      });
    });

    test('a full page is remembered across a restart with fewer than a page '
        'left', () async {
      await store.replaceFromServer(_page(kGymFetchLimit),
          fetchLimit: kGymFetchLimit);
      await store.deleteLocal('w0');
      await store.syncWithServer(_FakeGymApi());
      expect(store.rowsById, hasLength(kGymFetchLimit - 1));

      final reloaded = await restarted();
      expect(reloaded.rowsById, hasLength(kGymFetchLimit - 1));
      expect(reloaded.olderSetsMissing, isTrue);

      final api = _OlderSetsApi();
      await reloaded.ensureOlderSets(api);
      expect(api.upTo,
          DateTime.utc(2026, 6, 1).subtract(const Duration(days: 99)));
      expect(reloaded.olderSetsMissing, isFalse);
    });

    test('a later full page moves the bound to its own oldest workout',
        () async {
      await store.replaceFromServer(_page(kGymFetchLimit),
          fetchLimit: kGymFetchLimit);
      await store.replaceFromServer(
          _page(kGymFetchLimit, newest: DateTime.utc(2027, 6, 1)),
          fetchLimit: kGymFetchLimit);

      final api = _OlderSetsApi();
      await (await restarted()).ensureOlderSets(api);
      expect(api.upTo,
          DateTime.utc(2027, 6, 1).subtract(const Duration(days: 99)));
    });

    test('a short page after a full one says the phone holds everything',
        () async {
      await store.replaceFromServer(_page(kGymFetchLimit),
          fetchLimit: kGymFetchLimit);
      expect(store.olderSetsMissing, isTrue);

      await store.replaceFromServer(_page(3), fetchLimit: kGymFetchLimit);
      expect(store.olderSetsMissing, isFalse);
      expect((await restarted()).olderSetsMissing, isFalse);
    });

    test('a windowed fetch proves nothing either way', () async {
      await store.replaceFromServer(_page(kGymFetchLimit),
          fetchLimit: kGymFetchLimit);
      await store.deleteLocal('w0');
      await store.syncWithServer(_FakeGymApi());
      await store.replaceFromServer(
        _page(3).skip(1).toList(),
        windowStart: DateTime.utc(2026, 5, 30),
        windowEnd: DateTime.utc(2026, 6, 2),
      );
      expect(store.rowsById, hasLength(kGymFetchLimit - 1));
      expect(store.olderSetsMissing, isTrue);
      expect((await restarted()).olderSetsMissing, isTrue);
    });

    for (final (name, count) in [('full', kGymFetchLimit), ('short', 3)]) {
      test('a $name page that arrives behind a queued wipe leaves nothing of '
          'the departed account', () async {
        final held = Completer<void>();
        final holding = serialiseStoreWrite(dir.path, () => held.future);
        final wipe = store.clear();
        final refresh = store.replaceFromServer(_page(count),
            fetchLimit: kGymFetchLimit);
        held.complete();
        await Future.wait([holding, wipe, refresh]);
        await store.debugWritesSettled();

        expect(
          [
            for (final f in dir.listSync().whereType<File>())
              if (!f.path.endsWith('index.json')) f.path,
          ],
          isEmpty,
        );
        expect(store.rowsById, isEmpty);
        expect(store.olderSetsMissing, isFalse);
        final reloaded = await restarted();
        expect(reloaded.rowsById, isEmpty);
        expect(reloaded.olderSetsMissing, isFalse);
      });
    }

    for (final (name, count) in [('full', kGymFetchLimit), ('short', 3)]) {
      test('a wipe queued behind a $name page takes the page and its mark '
          'with it', () async {
        final held = Completer<void>();
        final holding = serialiseStoreWrite(dir.path, () => held.future);
        final refresh = store.replaceFromServer(_page(count),
            fetchLimit: kGymFetchLimit);
        final wipe = store.clear();
        held.complete();
        await Future.wait([holding, refresh, wipe]);
        await store.debugWritesSettled();

        expect(dir.listSync().whereType<File>(), isEmpty);
        expect(store.rowsById, isEmpty);
        expect(store.olderSetsMissing, isFalse);
        final reloaded = await restarted();
        expect(reloaded.rowsById, isEmpty);
        expect(reloaded.olderSetsMissing, isFalse);
      });
    }

    test('a store that has only pushed its own workouts may hide older ones, '
        'before a restart as after it', () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Offline', startedAt: DateTime.utc(2026, 6, 1));
      final loaded = await restarted();
      await loaded.syncWithServer(_FakeGymApi());
      expect(loaded.pendingCount, 0);
      expect(mark().existsSync(), isFalse);

      expect(loaded.olderSetsMissing, isTrue);
      expect((await restarted()).olderSetsMissing, isTrue);

      await loaded.replaceFromServer(_page(1), fetchLimit: kGymFetchLimit);
      expect(loaded.olderSetsMissing, isFalse);
    });

    test('so may one the next account pushes its first workout from', () async {
      await store.replaceFromServer(_page(2), fetchLimit: kGymFetchLimit);
      await store.clear();
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Next account', startedAt: DateTime.utc(2026, 6, 1));
      await store.syncWithServer(_FakeGymApi());

      expect(store.olderSetsMissing, isTrue);
    });

    test('a wipe removes the mark, from another store over the same files too',
        () async {
      await store.replaceFromServer(_page(kGymFetchLimit),
          fetchLimit: kGymFetchLimit);
      expect(mark().existsSync(), isTrue);

      await (await restarted()).clear();
      expect(mark().existsSync(), isFalse);
      expect(store.olderSetsMissing, isFalse);

      await store.replaceFromServer(_page(3), fetchLimit: kGymFetchLimit);
      expect(store.olderSetsMissing, isFalse);
      expect((await restarted()).olderSetsMissing, isFalse);
    });

    // A page of three is full here, so the store stays far below the hundred
    // rows that would answer for the mark.
    Future<void> fullPage(LocalGymStore s) =>
        s.replaceFromServer(_page(3), fetchLimit: 3);
    Future<void> shortPage(LocalGymStore s) =>
        s.replaceFromServer(_page(2), fetchLimit: 3);

    for (final onDisk in ['no mark', 'the same bound']) {
      test('a short page overtaken by a full one leaves the full one\'s '
          'answer, over $onDisk on disk', () async {
        if (onDisk == 'the same bound') await fullPage(store);
        await Future.wait([shortPage(store), fullPage(store)]);

        expect(store.rowsById, hasLength(3));
        expect(store.olderSetsMissing, isTrue);
        expect((await restarted()).olderSetsMissing, isTrue);
      });
    }

    test('a full page overtaken by a short one leaves the short one\'s answer',
        () async {
      await Future.wait([fullPage(store), shortPage(store)]);

      expect(store.rowsById, hasLength(2));
      expect(store.olderSetsMissing, isFalse);
      expect((await restarted()).olderSetsMissing, isFalse);
    });

    test('a bound that cannot be written takes the old "everything" with it',
        () async {
      await shortPage(store);
      expect(mark().readAsStringSync(), contains('null'));
      // Every temp name the next atomic write would try is taken, so the
      // mark's write fails; the rows behind it use other names.
      final claimed = await debugClaimAtomicTemp(mark());
      final next = int.parse(claimed.path.split('.').reversed.elementAt(1)) + 1;
      for (var n = next; n < next + 64; n++) {
        File('${mark().path}.$n.tmp').createSync();
      }

      await fullPage(store);

      expect(mark().existsSync(), isFalse);
      expect(store.olderSetsMissing, isTrue);
      final reloaded = await restarted();
      expect(reloaded.rowsById, hasLength(3));
      expect(reloaded.olderSetsMissing, isTrue);
    });

    test('a short page with a workout that was not written is not marked '
        'complete', () async {
      await shortPage(store);
      Directory('${dir.path}/bad.json').createSync();

      await store.replaceFromServer(
        [_serverWorkout('w0'), _serverWorkout('bad')],
        fetchLimit: 3,
      );

      expect(mark().existsSync(), isFalse);
      final reloaded = await restarted();
      expect(reloaded.byId('bad'), isNull);
      expect(reloaded.olderSetsMissing, isTrue);
    });

    test('a store opened behind a queued full page reads that page\'s mark',
        () async {
      await shortPage(store);
      final held = Completer<void>();
      final holding = serialiseStoreWrite(dir.path, () => held.future);
      final refresh = fullPage(store);
      final other = LocalGymStore();
      final opened = other.init(overrideDirectory: dir);
      held.complete();
      await Future.wait([holding, refresh, opened]);

      expect(other.rowsById, hasLength(3));
      expect(other.olderSetsMissing, isTrue);
    });

    test('older sets go when the bound moves, and stay when it does not',
        () async {
      await fullPage(store);
      final api = _OlderSetsApi(['gone-elsewhere']);
      await store.ensureOlderSets(api);
      expect(store.olderSets, hasLength(1));

      await fullPage(store);
      expect(store.olderSets, hasLength(1));
      expect(store.olderSetsMissing, isFalse);

      await store.replaceFromServer(
          _page(3, newest: DateTime.utc(2026, 7, 1)),
          fetchLimit: 3);
      expect(store.olderSets, isEmpty);
      expect(store.olderSetsMissing, isTrue);
      await store.ensureOlderSets(_OlderSetsApi());
      expect(store.olderSetsMissing, isFalse);
      expect(store.olderSets, isEmpty);
    });

    test('older sets go when a short page proves the phone holds everything',
        () async {
      await fullPage(store);
      await store.ensureOlderSets(_OlderSetsApi(['gone-elsewhere']));
      expect(store.olderSets, hasLength(1));

      await shortPage(store);
      expect(store.olderSets, isEmpty);
      expect(store.olderSetsMissing, isFalse);
    });

    test('whoever waits for older sets gets those of the bound that replaced '
        'theirs', () async {
      await fullPage(store);
      final api = _OlderSetsApi(['old'])..hold = Completer<void>();
      final read = store.ensureOlderSets(api);
      await store.replaceFromServer(
          _page(3, newest: DateTime.utc(2026, 7, 1)),
          fetchLimit: 3);
      api.hold!.complete();
      await read;

      expect(store.olderSetsMissing, isFalse);
      expect(api.upTo, DateTime.utc(2026, 6, 29));
    });

    test('a refresh that arrives while another writes its rows', () async {
      final first = store.replaceFromServer(_page(40), fetchLimit: 100);
      final firstRow = File('${dir.path}/w0.json');
      while (!firstRow.existsSync()) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(File('${dir.path}/w39.json').existsSync(), isFalse);
      final second = store.replaceFromServer(_page(3), fetchLimit: 100);
      await Future.wait([first, second]);

      expect(store.rowsById, hasLength(3));
      expect(store.olderSetsMissing, isFalse);
      final reloaded = await restarted();
      expect(reloaded.rowsById, hasLength(3));
      expect(reloaded.olderSetsMissing, isFalse);
    });

    test('a load queued ahead of a refresh does not undo it', () async {
      await fullPage(store);
      final load = store.loadAll();
      final refresh = store.replaceFromServer([_serverWorkout('new')],
          fetchLimit: 3);
      await Future.wait([load, refresh]);

      expect(store.rowsById.keys, ['new']);
      expect(store.olderSetsMissing, isFalse);
      expect((await restarted()).rowsById.keys, ['new']);
    });

    test('a short page whose rewrite threw takes the old "everything" with it',
        () async {
      await shortPage(store);
      expect(mark().existsSync(), isTrue);
      // Written to but not listed, so the prune throws with every row stored.
      await Process.run('chmod', ['300', dir.path]);
      addTearDown(() => Process.run('chmod', ['700', dir.path]));

      await expectLater(shortPage(store), throwsA(isA<FileSystemException>()));

      expect(mark().existsSync(), isFalse);
      await Process.run('chmod', ['700', dir.path]);
      expect((await restarted()).olderSetsMissing, isTrue);
    });

    test('a page whose rows cannot be read changes nothing', () async {
      await fullPage(store);
      await expectLater(
        store.replaceFromServer(
          [
            (workout: const <String, dynamic>{'id': null}, sets: const []),
          ],
          fetchLimit: 3,
        ),
        throwsA(isA<TypeError>()),
      );

      expect(store.rowsById, hasLength(3));
      expect(store.olderSetsMissing, isTrue);
    });

    test('another open store over the same files takes the refresh too',
        () async {
      await fullPage(store);
      final other = await restarted();
      expect(other.olderSetsMissing, isTrue);

      await store.replaceFromServer([_serverWorkout('new')], fetchLimit: 3);
      expect(other.rowsById.keys, ['new']);
      expect(other.olderSetsMissing, isFalse);

      await fullPage(store);
      expect(other.rowsById, hasLength(3));
      expect(other.olderSetsMissing, isTrue);
    });

    test('one with unsent work keeps it, and reads as possibly partial',
        () async {
      await shortPage(store);
      final other = await restarted();
      final mine = await other.createLocal(
          mark: other.accountMark(),
          title: 'Unsent', startedAt: DateTime.utc(2026, 6, 3));
      expect(other.olderSetsMissing, isFalse);

      await store.replaceFromServer([_serverWorkout('new')], fetchLimit: 3);

      expect(other.byId(mine.id), isNotNull);
      expect(other.olderSetsMissing, isTrue);
    });

    for (final (name, damage) in <(String, void Function(File))>[
      ('missing', (f) => f.deleteSync()),
      ('corrupt', (f) => f.writeAsStringSync('{"_v":1,"older_bo')),
      ('without its bound', (f) => f.writeAsStringSync('{"_v":1}')),
      (
        'with a bound that is no time',
        (f) => f.writeAsStringSync('{"_v":1,"older_bound":"soon"}')
      ),
    ]) {
      test('a mark $name over workouts the server sent may hide older ones',
          () async {
        await store.replaceFromServer(_page(3), fetchLimit: kGymFetchLimit);
        expect((await restarted()).olderSetsMissing, isFalse);
        damage(mark());

        final reloaded = await restarted();
        expect(reloaded.olderSetsMissing, isTrue);

        // With no bound to go by, everything up to now (decisions § 3454).
        final api = _OlderSetsApi();
        final asked = DateTime.now();
        await (await restarted()).ensureOlderSets(api);
        expect(api.upTo!.isBefore(asked), isFalse);

        await reloaded.replaceFromServer(_page(3),
            fetchLimit: kGymFetchLimit);
        expect(reloaded.olderSetsMissing, isFalse);
        expect((await restarted()).olderSetsMissing, isFalse);
      });
    }
  });

  group('a fetch that was out when sign-out wiped the store', () {
    for (final (name, count) in [('full', 3), ('short', 2)]) {
      test('writes nothing of the departed account: a $name page', () async {
        final answer = Completer<void>();
        final refresh = store.refreshFromServer(
          () async {
            await answer.future;
            return _page(count);
          },
          api: _FakeGymApi(),
          fetchLimit: 3,
          ask: _noAsk,
        );
        // Through another instance: it empties every open store.
        final wiper = LocalGymStore();
        await wiper.init(overrideDirectory: dir);
        await wiper.clear();
        answer.complete();

        expect(await refresh, isNull);
        expect(store.rowsById, isEmpty);
        expect(dir.listSync(), isEmpty);
      });
    }

    test('and one with no sign-out is taken and answered', () async {
      final page =
          await store.refreshFromServer(() async => _page(2),
              api: _FakeGymApi(), fetchLimit: 3, ask: _noAsk);
      expect(page, hasLength(2));
      expect(store.rowsById, hasLength(2));
    });

    test('nor does a restored workout behind a queued wipe', () async {
      final wipe = store.clear();
      final install = store.installRestored(StoredGymWorkout(
        row: _serverWorkout('w0').workout,
        sets: const [],
        syncState: GymSyncState.synced,
      ), mark: store.accountMark());
      await Future.wait([wipe, install]);
      expect(store.rowsById, isEmpty);
      expect(dir.listSync(), isEmpty);
    });
  });

  group('clear (sign-out wipe)', () {
    test('wipes in-memory rows + every on-disk file + the index', () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Synced', startedAt: DateTime.utc(2026, 6, 1));
      await store.syncWithServer(_FakeGymApi());
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Pending', startedAt: DateTime.utc(2026, 6, 2));
      expect(store.workouts, hasLength(2));
      expect(dir.listSync().whereType<File>(), isNotEmpty);

      await store.clear();

      expect(store.workouts, isEmpty);
      expect(store.rowsById, isEmpty);
      expect(dir.listSync().whereType<File>(), isEmpty,
          reason: 'no .json files (rows or index) left for the next user');
    });

    test(
        'a wiped pendingCreate is not pushed under the next user on the next '
        'drain', () async {
      final priorUser = await store.createLocal(
          mark: store.accountMark(),
          title: 'Prior user workout', startedAt: DateTime.utc(2026, 6, 1));
      expect(store.byId(priorUser.id)!.syncState, GymSyncState.pendingCreate);

      await store.clear();

      final api = _FakeGymApi();
      final drained = await store.syncWithServer(api);
      expect(drained, 0);
      expect(api.calls, isEmpty,
          reason: 'the prior user\'s pendingCreate must not reach the API');
    });

    test('a fresh store over the cleared dir loads empty', () async {
      await store.createLocal(
          mark: store.accountMark(),
          title: 'Gone', startedAt: DateTime.utc(2026, 6, 1));
      await store.clear();

      final fresh = LocalGymStore();
      await fresh.init(overrideDirectory: dir);
      expect(fresh.workouts, isEmpty);
    });
  });
}
