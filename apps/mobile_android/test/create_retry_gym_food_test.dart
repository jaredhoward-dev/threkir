import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/offline_sync_store.dart' show SyncState;
import 'gym_account_fake.dart';

/// A workout's or a food entry's create sent again after its answer was lost
/// (decisions § 3396).

/// The account's side, as `createGymWorkout` and `logFood` leave it: a create
/// never writes over a row already there, an edit always does, and a draft is
/// refused over a finished workout.
class _Server extends ApiClient {
  bool loseAnswer = false;
  bool readsDown = false;
  Completer<void>? hold;
  final sent = Completer<void>();
  final calls = <String>[];
  final workouts = <String, Map<String, dynamic>>{};
  final sets = <String, List<String>>{};
  final foods = <String, Map<String, dynamic>>{};

  /// Recently deleted: a create of one of these saves nothing.
  final trash = <String, Map<String, dynamic>>{};

  void trashed(String id) => trash[id] = workouts.remove(id)!;

  /// Deleted within the hour with nothing left in Recently deleted: a first
  /// save of one is refused, and only a restore passes (decisions § 3420).
  final heldBack = <String>{};
  final _rowOnly = <String>{};

  @override
  Future<void> upsertGymWorkoutRowRaw(Map<String, dynamic> row) async {
    calls.add('restore row');
    final id = row['id'] as String;
    workouts[id] = {
      ...row,
      'user_id': 'u',
      'set_count': 0,
      'volume_kg': 0,
      'metadata': row['metadata'] ?? <String, dynamic>{},
    };
    sets[id] = [];
    _rowOnly.add(id);
  }

  @override
  Future<bool> restoreTrashedGymWorkout(String id) async {
    calls.add('restore');
    if (readsDown) throw const SocketException('offline');
    final row = trash.remove(id);
    if (row == null) return false;
    workouts[id] = row;
    return true;
  }

  final trashedSets = <String, List<String>>{};

  @override
  Future<bool> addSetsToTrashedGymWorkout(
      String id, List<Map<String, dynamic>> sets) async {
    calls.add('keep');
    if (readsDown) throw const SocketException('offline');
    if (!trash.containsKey(id)) return false;
    trashedSets[id] = [for (final s in sets) s['exercise_name'] as String];
    return true;
  }

  Future<void> _answer() async {
    if (!sent.isCompleted) sent.complete();
    await hold?.future;
    if (loseAnswer) throw const SocketException('answer lost');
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
    calls.add('create');
    if (trash.containsKey(id)) throw GymWorkoutInTrashException(id!);
    if (heldBack.contains(id) && !workouts.containsKey(id)) {
      throw GymWorkoutNotSavedException();
    }
    if (_rowOnly.remove(id)) {
      this.sets[id!] = [for (final s in sets) s.exerciseName];
    }
    if (!workouts.containsKey(id)) {
      workouts[id!] = {
        'id': id,
        'user_id': 'u',
        'title': title,
        'started_at': startedAt.toIso8601String(),
        'is_public': isPublic,
        'set_count': sets.length,
        'volume_kg': 0,
        'metadata': metadata ?? <String, dynamic>{},
        'last_modified_at': lastModifiedAt!.toIso8601String(),
        'created_at': '2026-01-01T00:00:00.000Z',
      };
      this.sets[id] = [for (final s in sets) s.exerciseName];
    }
    await _answer();
    return GymWorkoutRow.fromJson(workouts[id]!);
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
    if (readsDown) throw const SocketException('offline');
    final answer = answerGymEdit(
      workouts[id],
      [for (final name in this.sets[id] ?? const <String>[]) _held(name)],
      seen: seen,
      patch: patch,
      newSets: sets,
    );
    if (answer.status != GymWorkoutSaveStatus.saved) return answer;
    calls.add('update');
    workouts[id] = answer.copy!.row;
    this.sets[id] = [
      for (final s in answer.copy!.sets) s['exercise_name'] as String,
    ];
    return answer;
  }

  static Map<String, dynamic> _held(String name) =>
      {'exercise_name': name, 'reps': 5, 'weight_kg': 80.0};

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    if (readsDown) throw const SocketException('offline');
    final row = workouts[id];
    if (row == null) return null;
    return (
      workout: GymWorkoutRow.fromJson(row),
      sets: [
        for (final (i, name) in sets[id]!.indexed)
          GymSetRow.fromJson({
            'id': '$id-$i',
            'workout_id': id,
            'set_index': i,
            'set_type': 'working',
            'exercise_name': name,
            'exercise_key': name.toLowerCase(),
          }),
      ],
    );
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
    calls.add('create');
    foods[id!] ??= {
      'id': id,
      'user_id': 'u',
      'started_at': startedAt.toIso8601String(),
      'item_name': itemName,
      'calories': calories,
      'protein_g': proteinG,
      'is_estimate': isEstimate,
      'is_public': isPublic,
      'logged_by_connector': false,
      'last_modified_at': lastModifiedAt!.toIso8601String(),
      'created_at': '2026-01-01T00:00:00.000Z',
    };
    await _answer();
    return FoodLogRow.fromJson(foods[id]!);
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
  }) async {
    calls.add('update');
    foods[id] = {
      ...foods[id]!,
      'item_name': ?itemName,
      'calories': ?calories,
      if (clearCalories) 'calories': null,
      'protein_g': ?proteinG,
      'last_modified_at': lastModifiedAt!.toIso8601String(),
    };
  }
}

GymSetInput _set(String name) => (
      exerciseName: name,
      reps: 5,
      weightKg: 80,
      rpe: null,
      setType: null,
      durationS: null,
      exerciseId: null,
    );

const _draft = {
  'routine_id': 'r',
  'gym_session_draft': {'results': <Object?>[]},
};
const _elsewhere = '2026-07-01T00:00:00.000001Z';

void main() {
  late Directory dir;
  late _Server server;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('create_retry_');
    server = _Server();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('a workout', () {
    late LocalGymStore store;
    late String id;

    Future<LocalGymStore> open() async {
      final s = LocalGymStore();
      await s.init(overrideDirectory: dir);
      return s;
    }

    setUp(() async => store = await open());

    Future<void> lost({Map<String, dynamic>? metadata}) async {
      id = (await store.createLocal(
        mark: store.accountMark(),
        title: 'Leg day',
        startedAt: DateTime.utc(2026, 6, 1),
        metadata: metadata,
        sets: [_set('Squat')],
      ))
          .id;
      server.loseAnswer = true;
      await store.syncWithServer(server);
      server.loseAnswer = false;
      expect(store.byId(id)!.syncState, SyncState.pendingCreate);
      expect(server.sets[id], ['Squat']);
      server.calls.clear();
    }

    void editElsewhere({Map<String, dynamic>? metadata}) {
      server.workouts[id] = {
        ...server.workouts[id]!,
        'title': 'From an app',
        'metadata': ?metadata,
        'last_modified_at': _elsewhere,
      };
      server.sets[id] = ['Squat', 'Lunge'];
    }

    test('keeps an edit made elsewhere, and this phone takes it', () async {
      await lost();
      editElsewhere();
      await store.syncWithServer(server);

      expect(server.calls, ['create']);
      expect(server.workouts[id]!['title'], 'From an app');
      expect(server.sets[id], ['Squat', 'Lunge']);
      for (final s in [store, await open()]) {
        final held = s.byId(id)!;
        expect(held.syncState, SyncState.synced);
        expect(held.row['title'], 'From an app');
        expect([for (final x in held.sets) x['exercise_name']],
            ['Squat', 'Lunge']);
        expect(held.lastModifiedAt, DateTime.parse(_elsewhere));
      }
    });

    test('waits when the account\'s version cannot be read', () async {
      await lost();
      editElsewhere();
      server.readsDown = true;
      await store.syncWithServer(server);
      expect(store.byId(id)!.syncState, SyncState.pendingCreate);
      server.readsDown = false;
      await store.syncWithServer(server);
      expect(store.byId(id)!.row['title'], 'From an app');
    });

    test('deleted elsewhere meanwhile, it goes from here too', () async {
      await lost();
      server.trashed(id);
      await store.syncWithServer(server);
      expect(server.calls, ['create', 'keep']);
      expect(server.workouts, isEmpty);
      expect(server.trash.keys, [id]);
      expect(server.trashedSets[id], ['Squat'],
          reason: 'its first save may have been cut short before them');
      for (final s in [store, await open()]) {
        expect(s.byId(id), isNull);
        expect(s.hasPending, isFalse);
      }
    });

    test('deleted elsewhere, it stays here until its sets are handed over',
        () async {
      await lost();
      server.trashed(id);
      server.readsDown = true;
      await store.syncWithServer(server);
      expect((await open()).byId(id)!.sets, hasLength(1));

      server.readsDown = false;
      final gone = server.trash.remove(id)!;
      server.workouts[id] = gone;
      await store.syncWithServer(server);
      expect(store.byId(id)!.syncState, SyncState.synced,
          reason: 'restored elsewhere meanwhile');
    });

    test('deleted elsewhere but edited here since: restored with the edit',
        () async {
      await lost();
      server.trashed(id);
      await store.updateLocal(id, title: 'Mine', sets: [_set('Row')]);
      server.readsDown = true;
      await store.syncWithServer(server);
      expect(store.byId(id)!.row['title'], 'Mine');
      expect(store.byId(id)!.syncState, SyncState.pendingCreate);

      server.readsDown = false;
      final reopened = await open();
      await reopened.syncWithServer(server);
      expect(server.trash, isEmpty);
      expect(server.workouts[id]!['title'], 'Mine');
      expect(server.sets[id], ['Row']);
      expect(reopened.byId(id)!.syncState, SyncState.synced);
    });

    test('settles without a read when nothing was edited', () async {
      await lost();
      server.readsDown = true;
      await store.syncWithServer(server);
      expect(store.byId(id)!.syncState, SyncState.synced);
      expect(server.calls, ['create']);
    });

    for (final both in [false, true]) {
      test('sends an edit made here since, after the app was closed '
          '(edited elsewhere too: $both)', () async {
        await lost();
        if (both) editElsewhere();
        await store.updateLocal(id, title: 'Mine', sets: [_set('Row')]);
        final reopened = await open();
        await reopened.syncWithServer(server);
        expect(server.workouts[id]!['title'], 'Mine');
        expect(server.sets[id], both ? ['Lunge', 'Row'] : ['Row']);
        expect(reopened.byId(id)!.syncState, SyncState.synced);
        expect(store.hasPending, isFalse);
      });
    }

    test('sends an edit made while the create was out', () async {
      id = (await store.createLocal(
              mark: store.accountMark(),
              title: 'Leg day', startedAt: DateTime.utc(2026, 6, 1)))
          .id;
      server.hold = Completer<void>();
      final drain = store.syncWithServer(server);
      await server.sent.future;
      await store.updateLocal(id, title: 'Mine');
      server.hold!.complete();
      await drain;
      expect(store.byId(id)!.syncState, SyncState.pendingCreate);
      await store.syncWithServer(server);
      expect(server.workouts[id]!['title'], 'Mine');
      expect(store.byId(id)!.syncState, SyncState.synced);
    });

    test('an edit queued as the create leaves still knows it was sent',
        () async {
      id = (await store.createLocal(
              mark: store.accountMark(),
              title: 'Leg day', startedAt: DateTime.utc(2026, 6, 1)))
          .id;
      server.loseAnswer = true;
      final drain = store.syncWithServer(server);
      final edit = store.updateLocal(id, title: 'Mine');
      await Future.wait([drain, edit]);
      server.loseAnswer = false;
      expect(server.workouts[id]!['title'], 'Leg day');
      await store.syncWithServer(server);
      expect(server.workouts[id]!['title'], 'Mine');
    });

    test('sends an edit an older app version kept without marking it',
        () async {
      await lost();
      final held = store.byId(id)!;
      final now = DateTime.now().toUtc();
      await store.persist(StoredGymWorkout(
        row: {...held.row, 'title': 'Mine'},
        sets: held.sets,
        syncState: SyncState.pendingCreate,
        lastModifiedAt: now.add(const Duration(seconds: 1)),
      ));
      await store.syncWithServer(server);
      expect(server.workouts[id]!['title'], 'Mine');
    });

    test('finishing a session here goes up over its own draft', () async {
      await lost(metadata: _draft);
      await store.updateLocal(id,
          metadata: {'routine_id': 'r'}, sets: [_set('Squat'), _set('Row')]);
      await store.syncWithServer(server);
      expect(server.workouts[id]!['metadata'], {'routine_id': 'r'});
      expect(server.sets[id], ['Squat', 'Row']);
    });

    for (final edited in [false, true]) {
      test('a session finished elsewhere stays finished '
          '(carried on here: $edited)', () async {
        await lost(metadata: _draft);
        editElsewhere(metadata: {'routine_id': 'r'});
        if (edited) {
          await store.updateLocal(id, sets: [_set('Squat'), _set('Row')]);
        }
        await store.syncWithServer(server);
        expect(server.sets[id], [
          'Squat', 'Lunge', //
          if (edited) 'Row',
        ]);
        final held = store.byId(id)!;
        expect(held.syncState, SyncState.synced);
        expect(held.row['metadata'], {'routine_id': 'r'});
        expect(held.sets, hasLength(edited ? 3 : 2));
      });
    }

    test('an edit is remembered when a check-in is stripped', () async {
      await lost(metadata: {'session_checkin': 3});
      await store.updateLocal(id, title: 'Mine');
      await store.stripSessionCheckins();
      expect(store.byId(id)!.editedSinceSent, isTrue);
    });

    test('a restored backup sends its unsent edit and nothing older', () async {
      await lost();
      await store.syncWithServer(server);
      final asSent = store.byId(id)!.toJson();
      await store.updateLocal(id, title: 'Mine');
      final unsent = store.byId(id)!.toJson();

      editElsewhere();
      await store.clear();
      await store.restoreFromBackup([asSent], mark: store.accountMark());
      await store.syncWithServer(server);
      expect(server.workouts[id]!['title'], 'From an app');
      expect(store.byId(id)!.row['title'], 'From an app');

      await store.clear();
      await store.restoreFromBackup([unsent], mark: store.accountMark());
      await store.syncWithServer(server);
      expect(server.workouts[id]!['title'], 'Mine');
    });

    // Decisions § 3545.
    group('held back by a delete with nothing left to restore:', () {
      Future<void> made() async => id = (await store.createLocal(
            mark: store.accountMark(),
            title: 'Leg day',
            startedAt: DateTime.utc(2026, 6, 1),
            sets: [_set('Squat')],
          ))
              .id;

      Future<void> restoredSignedOut({required bool edited}) async {
        await made();
        final record = store.byId(id)!.toJson();
        await store.clear();
        await store.restoreFromBackup([record], mark: store.accountMark());
        if (edited) await store.updateLocal(id, title: 'Mine');
      }

      for (final edited in [false, true]) {
        final what = edited ? 'a restored one edited since' : 'a restored one';

        test('$what goes up as a restore, with its sets', () async {
          await restoredSignedOut(edited: edited);
          server.heldBack.add(id);
          await store.syncWithServer(server);
          expect(server.calls, ['create', 'restore row', 'create']);
          expect(server.workouts[id]!['title'], edited ? 'Mine' : 'Leg day');
          expect(server.sets[id], ['Squat']);
          expect(store.byId(id)!.syncState, SyncState.synced);
          expect(store.byId(id)!.sets, hasLength(1));
        });

        test('$what deleted after it was sent does not come back', () async {
          await restoredSignedOut(edited: edited);
          server.loseAnswer = true;
          await store.syncWithServer(server);
          expect(server.workouts, contains(id));
          server
            ..loseAnswer = false
            ..workouts.remove(id)
            ..heldBack.add(id);
          await (store = await open()).syncWithServer(server);
          expect(server.workouts, isEmpty);
          expect(server.calls, isNot(contains('restore row')));
          expect(store.byId(id)!.syncState, SyncState.pendingCreate);
        });
      }

      test('one never restored waits', () async {
        await made();
        server.heldBack.add(id);
        for (var i = 0; i < 2; i++) {
          await store.syncWithServer(server);
          expect(server.workouts, isEmpty);
          expect(server.calls, everyElement('create'));
          expect(store.byId(id)!.syncState, SyncState.pendingCreate);
        }
      });
    });

    test('nothing of it is sent for the next account on the phone', () async {
      await lost();
      await store.updateLocal(id, title: 'Mine');
      await store.clear();
      final next = _Server();
      await store.syncWithServer(next);
      expect(next.calls, isEmpty);
    });
  });

  group('a food entry', () {
    late LocalFoodStore store;
    late String id;

    Future<LocalFoodStore> open() async {
      final s = LocalFoodStore();
      await s.init(overrideDirectory: dir);
      return s;
    }

    Map<String, dynamic> row(LocalFoodStore s) =>
        s.rows.singleWhere((r) => r['id'] == id);

    setUp(() async {
      store = await open();
      id = (await store.createLocal(
        mark: store.accountMark(),
        startedAt: DateTime.utc(2026, 6, 1),
        itemName: 'Oats',
        calories: 300,
        proteinG: 10,
      ))
          .id;
      server.loseAnswer = true;
      await store.syncWithServer(server);
      server.loseAnswer = false;
      server.calls.clear();
      expect(store.hasPending, isTrue);
    });

    void editElsewhere() => server.foods[id] = {
          ...server.foods[id]!,
          'protein_g': 25,
          'last_modified_at': _elsewhere,
        };

    test('keeps an edit made elsewhere, and this phone takes it', () async {
      editElsewhere();
      await store.syncWithServer(server);
      expect(server.calls, ['create']);
      expect(server.foods[id]!['protein_g'], 25);
      for (final s in [store, await open()]) {
        expect(s.hasPending, isFalse);
        expect(row(s)['protein_g'], 25);
      }
    });

    test('settles when nothing was edited', () async {
      await store.syncWithServer(server);
      expect(server.calls, ['create']);
      expect(store.hasPending, isFalse);
    });

    test('an edit made here since sends only what it changed', () async {
      editElsewhere();
      await store.updateLocal(id, clearCalories: true);
      await store.updateLocal(id, itemName: 'Porridge');
      final reopened = await open();
      await reopened.syncWithServer(server);
      expect(server.foods[id]!['item_name'], 'Porridge');
      expect(server.foods[id]!['calories'], isNull);
      expect(server.foods[id]!['protein_g'], 25);
      expect(reopened.hasPending, isFalse);
    });

    test('sends an edit an older app version kept without marking it',
        () async {
      final held = store.rowsById[id]!;
      await store.persist(StoredFood(
        row: {...held.row, 'calories': 250.0},
        syncState: SyncState.pendingCreate,
        lastModifiedAt: held.lastModifiedAt.add(const Duration(seconds: 1)),
      ));
      await store.syncWithServer(server);
      expect(server.foods[id]!['calories'], 250);
    });

    test('an edit after the app update carries the one made before it',
        () async {
      final held = store.rowsById[id]!;
      await store.persist(StoredFood(
        row: {...held.row, 'calories': 250.0},
        syncState: SyncState.pendingCreate,
        lastModifiedAt: held.lastModifiedAt.add(const Duration(seconds: 1)),
      ));
      await store.updateLocal(id, itemName: 'Porridge');
      await store.syncWithServer(server);
      expect(server.foods[id]!['item_name'], 'Porridge');
      expect(server.foods[id]!['calories'], 250);
    });

    test('an edit from before the first send is not sent over a newer one',
        () async {
      id = (await store.createLocal(
        mark: store.accountMark(),
        startedAt: DateTime.utc(2026, 6, 2),
        itemName: 'Rice',
        proteinG: 5,
      ))
          .id;
      await store.updateLocal(id, calories: 200);
      server.loseAnswer = true;
      await store.syncWithServer(server);
      server.loseAnswer = false;
      editElsewhere();
      await store.updateLocal(id, itemName: 'Brown rice');
      await store.syncWithServer(server);
      expect(server.foods[id]!['item_name'], 'Brown rice');
      expect(server.foods[id]!['calories'], 200);
      expect(server.foods[id]!['protein_g'], 25);
    });

    test('a restored backup sends its unsent edit and nothing older', () async {
      await store.syncWithServer(server);
      final asSent = store.rowsById[id]!.toJson();
      await store.updateLocal(id, calories: 250);
      final unsent = store.rowsById[id]!.toJson();

      editElsewhere();
      await store.clear();
      await store.restoreFromBackup([asSent], mark: store.accountMark());
      await store.syncWithServer(server);
      expect(server.foods[id]!['protein_g'], 25);
      expect(row(store)['protein_g'], 25);

      await store.clear();
      await store.restoreFromBackup([unsent], mark: store.accountMark());
      await store.syncWithServer(server);
      expect(server.foods[id]!['calories'], 250);
      expect(server.foods[id]!['protein_g'], 25);
    });
  });
}
