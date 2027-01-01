import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:archive/archive.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException;

import '../lib/backup.dart';
import '../lib/local_gym_store.dart';
import '../lib/offline_sync_store.dart' show SyncState;
import 'gym_account_fake.dart';
import 'supabase_test_init.dart';

/// Restoring an "Everything" file again over workouts an earlier restore left
/// without their sets (decisions § 3464).
const _uid = '00000000-0000-4000-8000-00000000000a';
const _w1 = '44444444-4444-4444-8444-000000000001';
const _w2 = '44444444-4444-4444-8444-000000000002';
const _at = '2026-06-01T07:00:00.123456+00:00';
const _later = '2026-06-02T07:00:00.000Z';

typedef _Row = Map<String, dynamic>;

/// The account, with the rules `restore_gym_workout_row`, `createGymWorkout`
/// and `save_gym_workout_edit` keep.
class _Account extends ApiClient {
  bool signedIn = true;
  bool lostExercise = false;
  final gym = <String, _Row>{};
  final sets = <String, List<_Row>>{};
  final trash = <String>{};
  final trashedSets = <_Row>[];
  int fills = 0;

  /// What another device does between the read and the write.
  void Function()? meanwhile;

  void put(String id, {String at = _at, List<_Row> has = const []}) {
    gym[id] = {
      'id': id,
      'user_id': _uid,
      'title': 'Legs',
      'started_at': '2026-06-01T06:00:00.000Z',
      'is_public': false,
      'set_count': has.length,
      'volume_kg': 0,
      'metadata': <String, dynamic>{},
      'created_at': '2026-06-01T06:30:00.000Z',
      'last_modified_at': at,
    };
    sets[id] = has;
  }

  List<Object?> weights(String id) =>
      [for (final s in sets[id] ?? const <_Row>[]) s['weight_kg']];

  @override
  String? get userId => signedIn ? _uid : null;
  @override
  Future<bool> fetchHealthDataConsented() async => true;
  @override
  Future<OwnedRows> fetchOwnedRows() async => OwnedRows(
        gymWorkoutIds: gym.keys.toSet(),
        gymVersionsWithoutSets: {
          for (final MapEntry(:key, :value) in gym.entries)
            if (sets[key]!.isEmpty) key: value['last_modified_at'] as String,
        },
      );
  @override
  Future<void> upsertGymWorkoutRowRaw(_Row row) async => put(
      row['id'] as String,
      at: row['last_modified_at'] as String);
  @override
  Future<void> upsertGymSetRowsRaw(List<_Row> rows) async =>
      sets[rows.first['workout_id'] as String] = rows;

  @override
  Future<GymEditAnswer> saveGymWorkoutEdit(
    String id, {
    required GymWorkoutCopy? seen,
    Map<String, dynamic> patch = const {},
    List<Map<String, dynamic>>? sets,
    String? saveId,
    List<String> unanswered = const [],
  }) async {
    if (seen != null) {
      meanwhile?.call();
      if (sets != null) fills++;
      if (lostExercise && sets!.any((s) => s['exercise_id'] != null)) {
        throw const PostgrestException(message: 'exercise', code: '23503');
      }
    }
    final answer = answerGymEdit(gym[id], this.sets[id] ?? const [],
        seen: seen, patch: patch, newSets: sets);
    if (answer.status == GymWorkoutSaveStatus.saved) {
      gym[id] = answer.copy!.row;
      this.sets[id] = answer.copy!.sets;
    }
    return answer;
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
    if (trash.contains(id)) throw GymWorkoutInTrashException(id!);
    if (!gym.containsKey(id)) put(id!, at: lastModifiedAt!.toIso8601String());
    if (this.sets[id]!.isEmpty) {
      this.sets[id!] = LocalGymStore.gymSetMaps(sets);
    }
    return GymWorkoutRow.fromJson(gym[id]!);
  }

  @override
  Future<bool> addSetsToTrashedGymWorkout(String id, List<_Row> sets) async {
    trashedSets.addAll(sets);
    return true;
  }
}

void main() {
  late Directory dir;
  late LocalGymStore store;
  late _Account api;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gym_repair_');
    store = LocalGymStore();
    await store.init(
        overrideDirectory: Directory('${dir.path}/gym')..createSync());
    api = _Account();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  _Row archived(String id, {int? count}) => {
        'id': id,
        'user_id': _uid,
        'title': 'Legs',
        'started_at': '2026-06-01T06:00:00+00:00',
        'is_public': false,
        'metadata': <String, dynamic>{},
        'created_at': '2026-06-01T06:30:00+00:00',
        'last_modified_at': _at,
        'set_count': count ?? 2,
        'volume_kg': 1025,
        'sets': [
          for (final (i, kg) in [100, 105].indexed)
            {
              'id': 's$i',
              'workout_id': id,
              'set_index': i,
              'exercise_name': 'Squat',
              'reps': 5,
              'weight_kg': kg,
              'exercise_id': 'e1',
            },
        ],
      };

  Future<RestoreResult> restore([List<_Row>? workouts]) {
    final archive = Archive();
    void add(String name, Object body) {
      final bytes = utf8.encode(jsonEncode(body));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('manifest.json', {
      'format': 'run-app-backup',
      'version': 1,
      'exported_by_user_id': _uid,
    });
    add('gym_workouts.json', workouts ?? [archived(_w1), archived(_w2)]);
    final zip = File('${dir.path}/everything.zip')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
    return BackupService(api: api).restore(zipFile: zip, gymStore: store);
  }

  /// What the restore before § 3454 left: the row, its sets still inside it,
  /// and none where the store keeps them.
  Future<void> restoredBefore() => store.restoreFromBackup([
        for (final id in [_w1, _w2])
          {
            'row': archived(id),
            'sets': const <Object>[],
            'last_modified_at': _at,
          },
      ], mark: store.accountMark());

  List<Object?> here(String id) =>
      [for (final s in store.byId(id)!.sets) s['weight_kg']];

  group('signed in', () {
    test('a workout with none gets its sets, and a second restore adds none',
        () async {
      api
        ..put(_w1)
        ..put(_w2, has: [
          {'exercise_name': 'Squat', 'weight_kg': 60},
        ]);
      final first = await restore();
      expect(first.warnings, isEmpty);
      expect(first.gymWorkoutsImported, 1);
      expect(api.weights(_w1), [100, 105]);
      expect(api.weights(_w2), [60], reason: 'one with any set is not touched');
      expect(api.fills, 1);

      final again = await restore();
      expect(again.gymWorkoutsImported, 0);
      expect(api.weights(_w1), [100, 105]);
      expect(api.fills, 1);
    });

    test('sets taken away since the backup stay away', () async {
      api.put(_w1, at: _later);
      final res = await restore([archived(_w1)]);
      expect(res.gymWorkoutsImported, 0);
      expect(api.weights(_w1), isEmpty);
      expect(api.fills, 0);
    });

    test('one changed elsewhere while the restore ran is left alone', () async {
      api.put(_w1);
      api.meanwhile = () => api.gym[_w1]!['last_modified_at'] = _later;
      final res = await restore([archived(_w1)]);
      expect(res.gymWorkoutsImported, 0);
      expect(api.weights(_w1), isEmpty);
    });

    test('a file with fewer sets than it counts fills nothing', () async {
      api.put(_w1);
      await restore([archived(_w1, count: 3)]);
      expect(api.weights(_w1), isEmpty);
    });

    test('an exercise the catalogue lost costs only its link', () async {
      api
        ..put(_w1)
        ..lostExercise = true;
      final res = await restore([archived(_w1)]);
      expect(res.warnings, isEmpty);
      expect(api.weights(_w1), [100, 105]);
    });

    test('this phone shows them too, unless it has an unsent change', () async {
      for (final id in [_w1, _w2]) {
        api.put(id);
        await store.installRestored(StoredGymWorkout(
          row: api.gym[id]!,
          sets: const [],
          syncState: SyncState.synced,
          lastModifiedAt: DateTime.parse(_at),
        ), mark: store.accountMark());
      }
      await store.updateLocal(_w2, title: 'Mine');
      await restore();
      expect(here(_w1), [100, 105]);
      expect(store.byId(_w1)!.syncState, SyncState.synced);
      expect(api.weights(_w2), isEmpty);
      expect(here(_w2), isEmpty);
      expect(store.byId(_w2)!.row['title'], 'Mine');
    });
  });

  group('signed out, then signed in', () {
    setUp(() => api.signedIn = false);

    test('the workouts are filled here once and go up with their sets',
        () async {
      await restoredBefore();
      final first = await restore();
      expect(first.gymWorkoutsImported, 2);
      expect(here(_w1), [100, 105]);
      expect(store.byId(_w1)!.row.containsKey('sets'), isFalse);
      expect((await restore()).gymWorkoutsImported, 0);
      expect(here(_w1), [100, 105]);

      // The account was given the first one by the same faulty restore.
      api
        ..signedIn = true
        ..put(_w1);
      await store.syncWithServer(api);
      expect(api.weights(_w1), [100, 105]);
      expect(api.weights(_w2), [100, 105]);
      expect(store.hasPending, isFalse);
      expect(here(_w1), [100, 105]);
    });

    test('sets taken away on the account do not come back with the sign-in',
        () async {
      await restoredBefore();
      await restore();
      api
        ..signedIn = true
        ..put(_w1, at: _later);
      await store.syncWithServer(api);
      expect(api.weights(_w1), isEmpty);
      expect(here(_w1), isEmpty);
      expect(store.byId(_w1)!.syncState, SyncState.synced);
    });

    test('nor from a first restore of an older file', () async {
      await restore([archived(_w1)]);
      api
        ..signedIn = true
        ..put(_w1, at: _later);
      await store.syncWithServer(api);
      expect(api.weights(_w1), isEmpty);
    });

    test('an edit made after the fill goes up over the filled workout',
        () async {
      await restoredBefore();
      await restore();
      await store.updateLocal(_w1, title: 'Mine');
      api
        ..signedIn = true
        ..put(_w1);
      await store.syncWithServer(api);
      expect(api.gym[_w1]!['title'], 'Mine');
      expect(api.weights(_w1), [100, 105]);
    });

    test('an edited, emptied or deleted workout is not touched', () async {
      await restoredBefore();
      await store.updateLocal(_w1, title: 'Mine', sets: const []);
      await store.deleteLocal(_w2);
      final res = await restore();
      expect(res.gymWorkoutsImported, 0);
      expect(here(_w1), isEmpty);
      expect(store.byId(_w2), isNull);
    });

    test('one in Recently deleted stays as it was deleted', () async {
      await restoredBefore();
      await restore([archived(_w1)]);
      api
        ..signedIn = true
        ..trash.add(_w1);
      await store.syncWithServer(api);
      expect(api.trashedSets, isEmpty);
      expect(api.gym.containsKey(_w1), isFalse);
      expect(store.byId(_w1), isNull);
    });
  });
}
