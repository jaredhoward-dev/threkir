import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/gym_session_draft.dart' show saveGymDraftAsIs;
import '../lib/local_gym_store.dart';
import '../lib/offline_sync_store.dart' show SyncState;
import 'gym_account_fake.dart';

/// One workout edited on the phone and on another device (decisions § 3420).
class _Account extends ApiClient {
  final rows = <String, Map<String, dynamic>>{};
  final sets = <String, List<Map<String, dynamic>>>{};
  final trash = <String>{};
  final deleted = <String>[];
  final patches = <Map<String, dynamic>>[];
  bool offline = false;

  /// The save lands and its answer does not.
  bool loseAnswer = false;
  Completer<void>? hold;
  final sent = Completer<void>();

  /// What another device writes between the phone's read and its save.
  void Function()? meanwhile;
  int _clock = 0;

  String _tick() => DateTime.utc(2030)
      .add(Duration(minutes: ++_clock))
      .toIso8601String();

  void put(String id, List<Map<String, dynamic>> has,
      {Map<String, dynamic> row = const {}}) {
    rows[id] = {
      'id': id,
      'user_id': 'u',
      'title': 'Legs',
      'started_at': '2026-06-01T10:00:00.000Z',
      'duration_s': 1800,
      'notes': null,
      'is_public': false,
      'set_count': has.length,
      'volume_kg': 0,
      'metadata': <String, dynamic>{},
      'created_at': '2026-06-01T10:00:00.000Z',
      ...?rows[id],
      ...row,
      'last_modified_at': _tick(),
    };
    sets[id] = has;
  }

  void _reach() {
    if (offline) throw const SocketException('offline');
  }

  @override
  Future<GymEditAnswer> saveGymWorkoutEdit(
    String id, {
    required GymWorkoutCopy? seen,
    Map<String, dynamic> patch = const {},
    List<Map<String, dynamic>>? sets,
  }) async {
    _reach();
    final answer = answerGymEdit(rows[id], this.sets[id] ?? const [],
        seen: seen, patch: patch, newSets: sets);
    if (answer.status == GymWorkoutSaveStatus.changed) {
      final write = meanwhile;
      meanwhile = null;
      write?.call();
    }
    if (answer.status == GymWorkoutSaveStatus.saved) {
      patches.add(patch);
      rows[id] = answer.copy!.row;
      this.sets[id] = answer.copy!.sets;
      if (!sent.isCompleted) sent.complete();
      await hold?.future;
      if (loseAnswer) throw const SocketException('answer lost');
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
  }) async {
    _reach();
    put(id!, LocalGymStore.gymSetMaps(sets),
        row: {'title': title, 'metadata': metadata ?? <String, dynamic>{}});
    return GymWorkoutRow.fromJson(rows[id]!);
  }

  @override
  Future<bool> restoreTrashedGymWorkout(String id) async {
    _reach();
    if (!trash.remove(id)) return false;
    rows[id] = _binned.remove(id)!;
    return true;
  }

  final _binned = <String, Map<String, dynamic>>{};
  void bin(String id) {
    trash.add(id);
    _binned[id] = rows.remove(id)!;
  }

  void deleteForGood(String id) {
    rows.remove(id);
    sets.remove(id);
  }

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteGymWorkout(String id) async {
    _reach();
    deleted.add(id);
    deleteForGood(id);
  }
}

Map<String, dynamic> _s(String name, int reps, double kg) => {
      'exercise_name': name,
      'reps': reps,
      'weight_kg': kg,
      'rpe': null,
      'set_type': 'working',
      'duration_s': null,
    };

GymSetInput _in(String name, int reps, double kg) => (
      exerciseName: name,
      reps: reps,
      weightKg: kg,
      rpe: null,
      setType: 'working',
      durationS: null,
      exerciseId: null,
    );

List<String> _show(List<Map<String, dynamic>> sets) => [
      for (final s in sets) '${s['exercise_name']} ${s['reps']}x${s['weight_kg']}',
    ];

const _open = {
  'routine_id': 'r',
  'gym_session_draft': {'results': <Object?>[]},
};
const _done = {'routine_id': 'r', 'gym_adherence': 'completed'};

void main() {
  late Directory dir;
  late _Account account;
  late LocalGymStore phone;

  Future<LocalGymStore> open() async {
    final s = LocalGymStore();
    await s.init(overrideDirectory: dir);
    return s;
  }

  Future<void> refresh() => phone.replaceFromServer([
        for (final e in account.rows.entries)
          (workout: {...e.value}, sets: account.sets[e.key]!),
      ]);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gym_two_device_');
    account = _Account();
    phone = await open();
    account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]);
    await refresh();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void settledOn(List<String> want, {GymWorkoutNotice? notice}) {
    expect(_show(account.sets['w']!), want);
    final held = phone.byId('w')!;
    expect(_show(held.sets), want);
    expect(held.syncState, SyncState.synced);
    expect(held.notice, notice);
    expect(phone.hasPending, isFalse);
  }

  test('an edit alone sends only the columns it changed', () async {
    await phone.updateLocal('w', title: 'Leg day');
    await phone.syncWithServer(account);
    expect(account.patches, [
      {'title': 'Leg day'},
    ]);
    settledOn(['Squat 5x100.0', 'Row 8x50.0']);
    expect(phone.byId('w')!.row['last_modified_at'],
        account.rows['w']!['last_modified_at']);
  });

  test('offline for a week, then a set changed on each device', () async {
    account.offline = true;
    await phone.updateLocal('w', sets: [_in('Squat', 5, 105), _in('Row', 8, 50)]);
    await phone.syncWithServer(account);
    account.put('w', [_s('Squat', 5, 100), _s('Row', 9, 50), _s('Curl', 10, 10)],
        row: {'title': 'From web'});
    phone = await open();
    account.offline = false;
    await phone.syncWithServer(account);
    settledOn(['Squat 5x105.0', 'Row 9x50.0', 'Curl 10x10.0']);
    expect(phone.byId('w')!.row['title'], 'From web');
  });

  test('the same set changed on each device is kept twice and said', () async {
    await phone.updateLocal('w', sets: [_in('Squat', 5, 105), _in('Row', 8, 50)]);
    account.put('w', [_s('Squat', 6, 100), _s('Row', 8, 50)]);
    await phone.syncWithServer(account);
    settledOn(['Squat 6x100.0', 'Squat 5x105.0', 'Row 8x50.0'],
        notice: GymWorkoutNotice.keptBoth);

    await refresh();
    phone = await open();
    expect(phone.byId('w')!.notice, GymWorkoutNotice.keptBoth);
    await phone.dismissNotice('w');
    expect(phone.byId('w')!.syncState, SyncState.synced);
    expect((await open()).byId('w')!.notice, isNull);
  });

  test('a write that lands between the read and the save is merged too',
      () async {
    await phone.updateLocal('w',
        sets: [_in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0)]);
    account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50), _s('Curl', 1, 1)]);
    account.meanwhile = () => account.put('w', [
          _s('Squat', 5, 100), _s('Row', 8, 50), _s('Curl', 1, 1), //
          _s('Curl', 2, 2),
        ]);
    await phone.syncWithServer(account);
    settledOn([
      'Squat 5x100.0', 'Row 8x50.0', 'Curl 1x1.0', 'Curl 2x2.0', //
      'Dip 6x0.0',
    ]);
  });

  for (final killed in [false, true]) {
    test('a save whose answer was lost is not logged twice '
        '(app killed: $killed)', () async {
      await phone.updateLocal('w', sets: [
        _in('Squat', 5, 105), _in('Row', 8, 50), _in('Dip', 6, 0), //
      ]);
      account.loseAnswer = true;
      await phone.syncWithServer(account);
      expect(phone.hasPending, isTrue);
      account.loseAnswer = false;
      if (killed) phone = await open();
      await phone.syncWithServer(account);
      settledOn(['Squat 5x105.0', 'Row 8x50.0', 'Dip 6x0.0']);
      expect(account.patches, hasLength(1));
    });
  }

  test('an edit made while the save is out goes next, on what was stored',
      () async {
    await phone.updateLocal('w', sets: [_in('Squat', 5, 105), _in('Row', 8, 50)]);
    account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50), _s('Curl', 1, 1)]);
    account.hold = Completer();
    final drain = phone.syncWithServer(account);
    await account.sent.future;
    await phone.updateLocal('w',
        sets: [_in('Squat', 5, 105), _in('Row', 8, 50), _in('Dip', 6, 0)]);
    account.hold!.complete();
    await drain;
    expect(phone.byId('w')!.syncState, SyncState.pendingUpdate);
    phone = await open();
    await phone.syncWithServer(account);
    settledOn(['Squat 5x105.0', 'Row 8x50.0', 'Curl 1x1.0', 'Dip 6x0.0']);
  });

  for (final forGood in [false, true]) {
    test('deleted elsewhere, an edited workout comes back and says so '
        '(for good: $forGood)', () async {
      await phone.updateLocal('w',
          sets: [_in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0)]);
      forGood ? account.deleteForGood('w') : account.bin('w');
      await phone.syncWithServer(account);
      settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0'],
          notice: GymWorkoutNotice.broughtBack);
    });
  }

  test('deleted elsewhere, one only made public here stays deleted', () async {
    await phone.updateLocal('w', isPublic: true);
    account.bin('w');
    await phone.syncWithServer(account);
    expect(account.rows, isEmpty);
    expect(phone.byId('w'), isNull);
    expect(phone.hasPending, isFalse);
  });

  test('a form open over another device\'s change keeps it', () async {
    final opened = phone.editStart(phone.byId('w')!.copy);
    account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50), _s('Curl', 1, 1)],
        row: {'title': 'From web'});
    await refresh();
    await phone.updateLocal('w',
        from: opened,
        title: 'Legs',
        isPublic: false,
        sets: [_in('Squat', 5, 105), _in('Row', 8, 50)]);
    await phone.syncWithServer(account);
    settledOn(['Squat 5x105.0', 'Row 8x50.0', 'Curl 1x1.0']);
    expect(account.rows['w']!['title'], 'From web');
  });

  test('a form open while the workout is deleted elsewhere is not lost',
      () async {
    final opened = phone.editStart(phone.byId('w')!.copy);
    account.bin('w');
    await phone.dropGone('w');
    await phone.updateLocal('w',
        from: opened, sets: [_in('Squat', 5, 105), _in('Row', 8, 50)]);
    await phone.syncWithServer(account);
    settledOn(['Squat 5x105.0', 'Row 8x50.0'],
        notice: GymWorkoutNotice.broughtBack);
  });

  test('a form left open over a sign-out writes nothing for the next account',
      () async {
    final opened = phone.editStart(phone.byId('w')!.copy);
    await phone.clear();
    await phone.updateLocal('w', from: opened, sets: [_in('Squat', 5, 105)]);
    expect(phone.byId('w'), isNull);
    expect(phone.hasPending, isFalse);
  });

  test('an edit an older app version kept is sent, with what came after it',
      () async {
    Future<void> legacy(DateTime at) => phone.persist(StoredGymWorkout(
          row: {...account.rows['w']!, 'title': 'Mine'},
          sets: [_s('Squat', 5, 105)],
          syncState: SyncState.pendingUpdate,
          lastModifiedAt: at,
        ));
    await legacy(DateTime.utc(2031));
    await phone.syncWithServer(account);
    settledOn(['Squat 5x105.0']);

    account.put('w', [_s('Squat', 5, 100), _s('Curl', 1, 1)]);
    await legacy(DateTime.utc(2029));
    await phone.syncWithServer(account);
    settledOn(['Squat 5x100.0', 'Squat 5x105.0', 'Curl 1x1.0'],
        notice: GymWorkoutNotice.keptBoth);
  });

  group('a session open on two devices', () {
    setUp(() async {
      account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
      await refresh();
    });

    test('finished elsewhere, it gains the sets this phone had not sent',
        () async {
      await phone.updateLocal('w',
          metadata: _open, sets: [_in('Squat', 5, 100), _in('Dip', 6, 0)]);
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
          row: {'metadata': _done, 'duration_s': 2400});
      await phone.syncWithServer(account);
      settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0']);
      expect(account.rows['w']!['metadata'], _done);
      expect(account.rows['w']!['duration_s'], 2400);
    });

    test('carried on after that, each later save adds and removes nothing',
        () async {
      var last = phone.editStart(phone.byId('w')!.copy);
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
          row: {'metadata': _done});
      await refresh();
      await phone.updateLocal('w',
          from: last, metadata: _open, sets: [_in('Squat', 5, 100)]);
      expect(phone.hasPending, isFalse, reason: 'nothing new to send');

      for (final meta in [_open, {'gym_adherence': 'partial'}]) {
        final sets = [
          _in('Squat', 5, 100), _in('Dip', 6, 0), //
          if (meta != _open) _in('Dip', 7, 0),
        ];
        await phone.updateLocal('w', from: last, metadata: meta, sets: sets);
        last = phone.editStart(GymWorkoutCopy(
          row: {...last.copy.row, 'metadata': meta},
          sets: LocalGymStore.gymSetMaps(sets),
        ));
        await phone.syncWithServer(account);
      }
      settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0', 'Dip 7x0.0']);
      expect(account.rows['w']!['metadata'], _done);
    });

    test('discarded here after it was finished elsewhere, it stays', () async {
      await phone.deleteLocal('w');
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
          row: {'metadata': _done});
      await phone.syncWithServer(account);
      expect(account.deleted, isEmpty);
      settledOn(['Squat 5x100.0', 'Row 8x50.0']);
    });

    test('discarded elsewhere, it comes back only for a set logged since',
        () async {
      final last = phone.editStart(phone.byId('w')!.copy);
      Future<void> save(List<GymSetInput> sets) async {
        await phone.updateLocal('w',
            from: last,
            metadata: {
              ..._open,
              'gym_session_draft': {'saved_at': 'later'},
            },
            sets: sets);
        await phone.syncWithServer(account);
      }

      account.bin('w');
      await save([_in('Squat', 5, 100)]);
      expect(account.rows, isEmpty);
      expect(phone.byId('w'), isNull);
      await save([_in('Squat', 5, 100), _in('Dip', 6, 0)]);
      settledOn(['Squat 5x100.0', 'Dip 6x0.0'],
          notice: GymWorkoutNotice.broughtBack);
    });

    test('discarded while still open everywhere, it goes', () async {
      await phone.deleteLocal('w');
      await phone.syncWithServer(account);
      expect(account.deleted, ['w']);
      expect(phone.byId('w'), isNull);
    });

    test('saved as it is from an old card keeps the finished workout', () async {
      final card = phone.byId('w')!;
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
          row: {'metadata': _done});
      await refresh();
      await saveGymDraftAsIs(phone, card);
      settledOn(['Squat 5x100.0', 'Row 8x50.0']);
      expect(phone.byId('w')!.row['metadata'], _done);
    });
  });
}
