import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException;

import '../lib/deleted_items.dart' show DeletedItemKind, DeletePromise;
import '../lib/gym_discards_owed.dart';
import '../lib/gym_session_draft.dart' show saveGymDraftAsIs;
import '../lib/local_gym_store.dart';
import '../lib/offline_sync_store.dart' show OfflineSyncStore, SyncState;
import 'gym_account_fake.dart';

class _StuckWrites extends InMemorySharedPreferencesStore {
  _StuckWrites() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      Completer<bool>().future;
}

/// One workout edited on the phone and on another device (decisions § 3420).
class _Account extends ApiClient {
  @override
  String? userId = 'a';

  final rows = <String, Map<String, dynamic>>{};
  final sets = <String, List<Map<String, dynamic>>>{};
  final trash = <String>{};
  final deleted = <String>[];
  final patches = <Map<String, dynamic>>[];
  bool offline = false;

  /// A database from before save ids (decisions § 3533).
  bool older = false;
  final stored = <String>{};

  /// The id each first save it read carried.
  final creates = <String?>[];

  /// The save lands and its answer does not.
  bool loseAnswer = false;

  /// The save never arrives.
  bool drop = false;

  /// One of those turns up as the next is on its way.
  bool delayed = false;
  void Function()? _late;
  void Function()? takeLate() {
    final late = _late;
    _late = null;
    return late;
  }
  Completer<void>? hold;
  final sent = Completer<void>();

  /// The workouts read on their own.
  final asked = <String>[];

  /// Those reads time out.
  bool noAnswer = false;

  /// Holds the answer to such a read.
  Completer<void>? holdRead;
  final readOut = Completer<void>();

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
    String? saveId,
    List<String> unanswered = const [],
  }) async {
    _reach();
    if (older && saveId != null) {
      throw const PostgrestException(
          message: 'no such function', code: 'PGRST202');
    }
    if (seen != null) {
      _late?.call();
      _late = null;
    } else {
      asked.add(id);
      if (noAnswer) throw TimeoutException('no answer');
    }
    final plain = answerGymEdit(rows[id], this.sets[id] ?? const [],
        seen: seen, patch: patch, newSets: sets);
    final answer = (
      status: plain.status,
      copy: plain.copy,
      landed: older ? null : {...unanswered, ?saveId}.intersection(stored),
    );
    if (answer.status == GymWorkoutSaveStatus.changed) {
      final write = meanwhile;
      meanwhile = null;
      write?.call();
    }
    if (seen == null) {
      if (!readOut.isCompleted) readOut.complete();
      await holdRead?.future;
    }
    if (answer.status == GymWorkoutSaveStatus.saved) {
      if (drop) {
        final over = rows[id];
        if (delayed) {
          _late = () {
            if (!identical(rows[id], over)) return;
            rows[id] = answer.copy!.row;
            this.sets[id] = answer.copy!.sets;
            if (saveId != null) stored.add(saveId);
          };
        }
        throw const SocketException('never arrived');
      }
      patches.add(patch);
      if (saveId != null) stored.add(saveId);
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
    String? saveId,
  }) async {
    _reach();
    if (older && saveId != null) {
      throw const PostgrestException(
          message: 'no such function', code: 'PGRST202');
    }
    creates.add(saveId);
    void land() {
      if (rows.containsKey(id)) {
        // The old insert finishes one that has no sets.
        if (saveId == null && this.sets[id]!.isEmpty) {
          this.sets[id!] = LocalGymStore.gymSetMaps(sets);
        }
        return;
      }
      if (idsHeld.contains(id)) return;
      if (saveId != null) stored.add(saveId);
      put(id!, LocalGymStore.gymSetMaps(sets),
          row: {
            'title': title,
            'notes': notes,
            'is_public': isPublic,
            'metadata': metadata ?? <String, dynamic>{},
          });
      if (lastModifiedAt != null) {
        rows[id]!['last_modified_at'] = lastModifiedAt.toIso8601String();
      }
    }

    if (drop) {
      if (delayed) _late = land;
      throw const SocketException('never arrived');
    }
    land();
    if (loseAnswer) throw const SocketException('answer lost');
    if (!rows.containsKey(id)) throw GymWorkoutNotSavedException();
    return GymWorkoutRow.fromJson(rows[id]!);
  }

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    _reach();
    final row = rows[id];
    if (row == null) return null;
    return (
      workout: GymWorkoutRow.fromJson(row),
      sets: [
        for (final (i, s) in sets[id]!.indexed)
          GymSetRow.fromJson({
            'id': '$id-$i',
            'workout_id': id,
            'set_index': i,
            'exercise_key': 'k',
            'created_at': '2026-06-01T10:00:00.000Z',
            ...s,
          }),
      ],
    );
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
    stored.clear();
  }

  /// The Recently deleted switch.
  bool trashOn = false;

  /// Holds the answer to a delete once it is carried out.
  Completer<void>? holdDelete;

  /// Holds the answer that there is no trash.
  Completer<void>? holdOff;
  final deleteOut = Completer<void>();

  Future<void> _answerDelete() async {
    if (!deleteOut.isCompleted) deleteOut.complete();
    await holdDelete?.future;
  }

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    _reach();
    if (!trashOn) {
      if (holdOff case final off?) {
        if (!deleteOut.isCompleted) deleteOut.complete();
        await off.future;
      }
      return TrashMove.off;
    }
    final there = rows.containsKey(id);
    if (there) bin(id);
    await _answerDelete();
    return there ? TrashMove.moved : TrashMove.notFound;
  }

  @override
  Future<void> deleteFromTrash(String kind, String id) async {
    _reach();
    _binned.remove(id);
    trash.remove(id);
  }

  @override
  Future<void> deleteGymWorkout(String id) async {
    _reach();
    deleted.add(id);
    deleteForGood(id);
    await _answerDelete();
  }

  /// Deleted with the id held against a first save still on its way.
  final discarded = <String>[];

  /// Ids a discard made in the last hour holds: an insert is skipped, and only
  /// a restore passes.
  final idsHeld = <String>{};
  void discardElsewhere(String id) {
    deleteForGood(id);
    idsHeld.add(id);
  }

  /// The signal drops on the row alone, before or after it is stored.
  ({bool landed})? rowCut;

  @override
  Future<void> upsertGymWorkoutRowRaw(Map<String, dynamic> row) async {
    _reach();
    final cut = rowCut;
    if (cut != null && !cut.landed) throw const SocketException('never arrived');
    final id = row['id'] as String;
    if (trash.contains(id)) throw StateError('gym workout not saved');
    if (rows.containsKey(id)) return;
    put(id, [], row: row);
    rows[id]!['last_modified_at'] = row['last_modified_at'];
    if (cut != null) throw const SocketException('answer lost');
  }

  @override
  Future<void> discardGymSession(String id) async {
    await deleteGymWorkout(id);
    discarded.add(id);
    idsHeld.add(id);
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

  /// What a form opened on [id] now starts from.
  GymEditStart startOf(String id) {
    final held = phone.byId(id)!;
    return (copy: held.copy, era: phone.era, mark: phone.accountMark());
  }

  void settledOn(List<String> want, {GymWorkoutNotice? notice}) {
    expect(_show(account.sets['w']!), want);
    final held = phone.byId('w')!;
    expect(_show(held.sets), want);
    expect(held.syncState, SyncState.synced);
    expect(held.notice, notice);
    expect(phone.hasPending, isFalse);
  }

  // decisions § 3512
  group('a workout open while its account signs out and back in', () {
    String? signedIn;
    late GymEditStart from;

    setUp(() {
      signedIn = 'a';
      SharedPreferences.setMockInitialValues({});
      OfflineSyncStore.currentUserIdProvider = () => signedIn;
    });
    tearDown(() => OfflineSyncStore.currentUserIdProvider = null);

    /// What a screen holds of [id] as it stands on the phone.
    void openIt([String id = 'w']) => from = startOf(id);

    Future<void> outAndBack() async {
      signedIn = null;
      await phone.clear();
      signedIn = 'a';
    }

    for (final refreshed in [false, true]) {
      test(
          'keeps a set the sign-out took unsent '
          '(refreshed since: $refreshed)', () async {
        await phone.updateLocal('w', sets: [
          _in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0), //
        ]);
        openIt();
        await outAndBack();
        if (refreshed) await refresh();
        await phone.updateLocal('w', from: from, sets: [
          _in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0), //
          _in('Curl', 10, 10),
        ]);
        await phone.syncWithServer(account);
        settledOn([
          'Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0', 'Curl 10x10.0', //
        ]);
      });

      test(
          'drops a set taken away in the form '
          '(refreshed since: $refreshed)', () async {
        openIt();
        await outAndBack();
        if (refreshed) await refresh();
        await phone.updateLocal('w', from: from, sets: [_in('Squat', 5, 100)]);
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0']);
      });

      test(
          'keeps what another device logged meanwhile '
          '(refreshed since: $refreshed)', () async {
        openIt();
        await outAndBack();
        account.put('w',
            [_s('Squat', 5, 100), _s('Row', 8, 50), _s('Curl', 10, 10)]);
        if (refreshed) await refresh();
        await phone.updateLocal('w', from: from, sets: [
          _in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0), //
        ]);
        await phone.syncWithServer(account);
        expect(
            _show(account.sets['w']!),
            unorderedEquals([
              'Squat 5x100.0', 'Row 8x50.0', 'Curl 10x10.0', 'Dip 6x0.0', //
            ]));
        expect(phone.hasPending, isFalse);
      });

      test(
          'stays private when that was not sent '
          '(refreshed since: $refreshed)', () async {
        account.put('w', [_s('Squat', 5, 100)], row: {'is_public': true});
        await refresh();
        await phone.updateLocal('w', isPublic: false);
        openIt();
        await outAndBack();
        if (refreshed) await refresh();
        await phone.updateLocal('w',
            from: from,
            title: 'Mine',
            isPublic: false,
            sets: [_in('Squat', 5, 100)]);
        await phone.syncWithServer(account);
        expect(account.rows['w']!['is_public'], isFalse);
        expect(account.rows['w']!['title'], 'Mine');
      });
    }

    for (final refreshed in [false, true]) {
      for (final landed in [false, true]) {
        final how = '(landed: $landed, refreshed since: $refreshed)';

        Future<void> change(List<GymSetInput> sets) async {
          await phone.updateLocal('w', sets: sets);
          if (landed) {
            account.loseAnswer = true;
            await phone.syncWithServer(account);
            account.loseAnswer = false;
          }
          openIt();
          await outAndBack();
          if (refreshed) await refresh();
          await phone.updateLocal('w', from: from, title: 'Mine', sets: sets);
          await phone.syncWithServer(account);
        }

        test('a set changed before it stays one set $how', () async {
          await change([_in('Squat', 5, 110), _in('Row', 8, 50)]);
          settledOn(['Squat 5x110.0', 'Row 8x50.0']);
          expect(account.rows['w']!['title'], 'Mine');
        });

        test('a set deleted before it stays deleted $how', () async {
          await change([_in('Squat', 5, 100)]);
          settledOn(['Squat 5x100.0']);
          expect(account.rows['w']!['title'], 'Mine');
        });
      }

      for (final unsent in [false, true]) {
        final how = '(unsent: $unsent, refreshed since: $refreshed)';

        Future<void> save({
          required bool opened,
          required bool onAccount,
          required bool form,
        }) async {
          account.put('w', [_s('Squat', 5, 100)], row: {'is_public': opened});
          await refresh();
          if (unsent) await phone.updateLocal('w', notes: 'Unsent');
          openIt();
          await outAndBack();
          if (onAccount != opened) {
            account.put('w', [_s('Squat', 5, 100)],
                row: {'is_public': onAccount});
          }
          if (refreshed) await refresh();
          await phone.updateLocal('w',
              from: from,
              title: 'Mine',
              isPublic: form,
              sets: [_in('Squat', 5, 100)]);
          await phone.syncWithServer(account);
          settledOn(['Squat 5x100.0']);
          expect(account.rows['w']!['title'], 'Mine');
          expect(account.rows['w']!['notes'], unsent ? 'Unsent' : null);
        }

        test('made private on web, it is not made public again $how', () async {
          await save(opened: true, onAccount: false, form: true);
          expect(account.rows['w']!['is_public'], isFalse);
        });

        test('public on both, it stays public $how', () async {
          await save(opened: true, onAccount: true, form: true);
          expect(account.rows['w']!['is_public'], isTrue);
        });

        test('made public in the form, it is $how', () async {
          await save(opened: false, onAccount: false, form: true);
          expect(account.rows['w']!['is_public'], isTrue);
        });

        test('made private in the form, it is $how', () async {
          await save(opened: true, onAccount: true, form: false);
          expect(account.rows['w']!['is_public'], isFalse);
        });

        if (unsent) {
          test('made public on web, a form that left it alone keeps it so $how',
              () async {
            await save(opened: false, onAccount: true, form: false);
            expect(account.rows['w']!['is_public'], isTrue);
          });
        }
      }

      test(
          'a switch to public that was not sent is still sent '
          '(refreshed since: $refreshed)', () async {
        await phone.updateLocal('w', isPublic: true);
        openIt();
        await outAndBack();
        if (refreshed) await refresh();
        await phone.updateLocal('w', from: from, title: 'Mine', isPublic: true);
        await phone.syncWithServer(account);
        expect(account.rows['w']!['is_public'], isTrue);
      });

      for (final gone in [false, true]) {
        test(
            'a set sent while the form was open, then '
            '${gone ? 'deleted' : 'changed'} on web, stays so '
            '(refreshed since: $refreshed)', () async {
          final sets = [
            _in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0), //
          ];
          await phone.updateLocal('w', sets: sets);
          openIt();
          await phone.syncWithServer(account);
          account.put('w', [
            _s('Squat', 5, 100), _s('Row', 8, 50), //
            if (!gone) _s('Dip', 9, 0),
          ]);
          await outAndBack();
          if (refreshed) await refresh();
          await phone.updateLocal('w', from: from, title: 'Mine', sets: sets);
          await phone.syncWithServer(account);
          settledOn([
            'Squat 5x100.0', 'Row 8x50.0', if (!gone) 'Dip 9x0.0', //
          ]);
          expect(account.rows['w']!['title'], 'Mine');
        });
      }

      test(
          'a first save sent while the form was open, then changed on web, '
          'stays so (refreshed since: $refreshed)', () async {
        await phone.createLocal(
            mark: phone.accountMark(),
            id: 'n',
            startedAt: DateTime.utc(2026, 6, 2),
            sets: [_in('Dip', 6, 0)]);
        openIt('n');
        await phone.syncWithServer(account);
        account.put('n', [_s('Dip', 9, 0)]);
        await outAndBack();
        if (refreshed) await refresh();
        await phone.updateLocal('n',
            from: from, sets: [_in('Dip', 6, 0), _in('Curl', 10, 10)]);
        await phone.syncWithServer(account);
        expect(_show(account.sets['n']!), ['Dip 9x0.0', 'Curl 10x10.0']);
        expect(phone.byId('n')!.notice, isNull);
      });

      for (final private in [false, true]) {
        test(
            'an edit an older app kept drops nothing of a later version '
            '(private there: $private, refreshed since: $refreshed)', () async {
          await phone.persist(StoredGymWorkout(
            row: {...account.rows['w']!, 'is_public': true},
            sets: [_s('Squat', 5, 105)],
            syncState: SyncState.pendingUpdate,
            lastModifiedAt: DateTime.utc(2025),
          ));
          account.put('w', [_s('Squat', 5, 100), _s('Curl', 1, 1)],
              row: {'is_public': !private});
          // Later than that edit, and before the form is saved.
          account.rows['w']!['last_modified_at'] = '2025-06-01T10:00:00.000Z';
          openIt();
          await outAndBack();
          if (refreshed) await refresh();
          await phone.updateLocal('w',
              from: from,
              title: 'Mine',
              isPublic: true,
              sets: [_in('Squat', 5, 105)]);
          await phone.syncWithServer(account);
          settledOn(['Squat 5x100.0', 'Squat 5x105.0', 'Curl 1x1.0'],
              notice: GymWorkoutNotice.keptBoth);
          expect(account.rows['w']!['title'], 'Mine');
          expect(account.rows['w']!['is_public'], !private);
        });
      }

      test(
          'one a backup brought is still known as that '
          '(refreshed since: $refreshed)', () async {
        final record = phone.byId('w')!.toJson();
        await phone.clear();
        await phone.restoreFromBackup([record], mark: phone.accountMark());
        expect(phone.byId('w')!.restored, isTrue);
        openIt();
        account.put('w', [_s('Squat', 5, 100)]);
        await outAndBack();
        if (refreshed) await refresh();
        await phone.updateLocal('w', from: from, title: 'Mine');
        expect(phone.byId('w')!.restored, isTrue);
        await phone.syncWithServer(account);
        expect(_show(account.sets['w']!), ['Squat 5x100.0']);
        expect(account.rows['w']!['title'], 'Mine');
      });

      test(
          'a session discarded after it is deleted on the account '
          '(refreshed since: $refreshed)', () async {
        account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
        await refresh();
        openIt();
        await outAndBack();
        if (refreshed) await refresh();
        await phone.discardSession('w', from: from);
        await phone.syncWithServer(account);
        expect(account.deleted, ['w']);
        expect(phone.rowsById, isEmpty);
      });

      test(
          'a session discarded after it was finished on web stays '
          '(refreshed since: $refreshed)', () async {
        account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
        await refresh();
        openIt();
        await outAndBack();
        account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _done});
        if (refreshed) await refresh();
        await phone.discardSession('w', from: from);
        await phone.syncWithServer(account);
        expect(account.deleted, isEmpty);
        settledOn(['Squat 5x100.0']);
      });

      test(
          'a first save with no answer, made private on web since, stays '
          'private (refreshed since: $refreshed)', () async {
        await phone.createLocal(
            mark: phone.accountMark(),
            id: 'n',
            startedAt: DateTime.utc(2026, 6, 2),
            isPublic: true,
            sets: [_in('Dip', 6, 0)]);
        account.loseAnswer = true;
        await phone.syncWithServer(account);
        account.loseAnswer = false;
        expect(account.rows['n']!['is_public'], isTrue);
        openIt('n');
        await outAndBack();
        account.put('n', [_s('Dip', 6, 0)], row: {'is_public': false});
        if (refreshed) await refresh();
        await phone.updateLocal('n',
            from: from,
            isPublic: true,
            sets: [_in('Dip', 6, 0), _in('Curl', 10, 10)]);
        await phone.syncWithServer(account);
        expect(account.rows['n']!['is_public'], isFalse);
        expect(_show(account.sets['n']!), ['Dip 6x0.0', 'Curl 10x10.0']);
        expect(phone.byId('n')!.notice, isNull);
      });
    }

    /// Session `w`, open here and discarded with [who] signed in, or nobody.
    Future<void> discardedUnder(String? who) async {
      account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
      await refresh();
      openIt();
      signedIn = null;
      await phone.clear();
      signedIn = who;
      await phone.discardSession('w', from: from);
    }

    Future<bool> remembered() async =>
        (await GymDiscardsOwed.load('a')).containsKey('w');

    for (final who in [null, 'b']) {
      test('a session discarded with ${who ?? 'nobody'} signed in goes when '
          'its account is back (decisions § 3540)', () async {
        await discardedUnder(who);
        expect(phone.rowsById, isEmpty);
        expect(await phone.carryOutDiscards(account), isFalse);
        expect(await remembered(), isTrue);

        signedIn = 'a';
        expect(await phone.carryOutDiscards(account), isTrue);
        await refresh();
        expect(phone.workouts, isEmpty, reason: 'it is not offered again');
        await phone.syncWithServer(account);
        expect(account.deleted, ['w']);
        expect(phone.rowsById, isEmpty);
        expect(await remembered(), isFalse);
      });
    }

    test('signing in sends it', () async {
      await discardedUnder(null);
      signedIn = 'a';
      phone.onSignIn(account);
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while ((account.deleted.isEmpty ||
              phone.hasPending ||
              await remembered()) &&
          DateTime.now().isBefore(deadline)) {
        await pumpEventQueue();
      }
      expect(account.deleted, ['w']);
      expect(await remembered(), isFalse);
      await phone.debugWritesSettled();
    });

    for (final (what, metadata) in [
      ('finished', _done),
      ('carried on', _open),
    ]) {
      test('one $what on another device since the discard stays', () async {
        await discardedUnder(null);
        account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
            row: {'metadata': metadata});
        signedIn = 'a';
        expect(await phone.carryOutDiscards(account), isFalse);
        expect(await remembered(), isFalse);
        await refresh();
        await phone.syncWithServer(account);
        expect(account.deleted, isEmpty);
        settledOn(['Squat 5x100.0', 'Row 8x50.0']);
      });
    }

    test('one carried on elsewhere before the discard was pressed stays',
        () async {
      account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
      await refresh();
      openIt();
      signedIn = null;
      await phone.clear();
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]);
      await phone.discardSession('w', from: from);
      signedIn = 'a';
      expect(await phone.carryOutDiscards(account), isFalse);
      expect(await remembered(), isFalse);
      await refresh();
      await phone.syncWithServer(account);
      expect(account.deleted, isEmpty);
      settledOn(['Squat 5x100.0', 'Row 8x50.0']);
    });

    test('one carried on elsewhere while the delete waits to be sent stays',
        () async {
      await discardedUnder(null);
      signedIn = 'a';
      expect(await phone.carryOutDiscards(account), isTrue);
      account.offline = true;
      await phone.syncWithServer(account);
      account.offline = false;
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]);
      expect(await phone.carryOutDiscards(account), isTrue);
      await phone.syncWithServer(account);
      expect(account.deleted, isEmpty);
      expect(await remembered(), isFalse);
      settledOn(['Squat 5x100.0', 'Row 8x50.0']);
    });

    test('a later version the runner deletes themselves goes, whatever is '
        'remembered', () async {
      await discardedUnder(null);
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]);
      signedIn = 'a';
      await refresh();
      await phone.deleteLocal('w');
      await phone.syncWithServer(account);
      expect(account.deleted, ['w']);
      expect(await remembered(), isFalse);
    });

    test('one carried on here before the discard was sent stays', () async {
      await discardedUnder(null);
      signedIn = 'a';
      await refresh();
      await phone.updateLocal('w',
          sets: [_in('Squat', 5, 100), _in('Row', 8, 50)]);
      expect(await phone.carryOutDiscards(account), isFalse);
      expect(await remembered(), isFalse);
      await phone.syncWithServer(account);
      expect(account.deleted, isEmpty);
      settledOn(['Squat 5x100.0', 'Row 8x50.0']);
    });

    test('a discard waits for a connection', () async {
      await discardedUnder(null);
      signedIn = 'a';
      account.offline = true;
      expect(await phone.carryOutDiscards(account), isFalse);
      expect(await remembered(), isTrue);
      account.offline = false;
      expect(await phone.carryOutDiscards(account), isTrue);

      account.offline = true;
      await phone.syncWithServer(account);
      expect(await remembered(), isTrue);
      account.offline = false;
      await phone.syncWithServer(account);
      expect(account.deleted, ['w']);
      expect(await remembered(), isFalse);
    });

    test('a finished workout, or a session never sent, leaves no word',
        () async {
      await phone.createLocal(
          mark: phone.accountMark(),
          id: 'n',
          startedAt: DateTime.utc(2026, 6, 2),
          metadata: _open,
          sets: [_in('Dip', 6, 0)]);
      final finished = startOf('w');
      final unsent = startOf('n');
      signedIn = null;
      await phone.clear();
      await phone.discardSession('w', from: finished);
      await phone.discardSession('n', from: unsent);
      expect(await GymDiscardsOwed.load('a'), isEmpty);
    });

    test('a discard asks nothing for a session never sent, or for another '
        'account', () async {
      await phone.createLocal(
          mark: phone.accountMark(),
          id: 'n',
          startedAt: DateTime.utc(2026, 6, 2),
          metadata: _open,
          sets: [_in('Dip', 6, 0)]);
      openIt('n');
      await outAndBack();
      await phone.discardSession('n', from: from);
      expect(phone.rowsById, isEmpty);

      account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
      await refresh();
      openIt();
      await outAndBack();
      signedIn = 'b';
      await phone.discardSession('w', from: from);
      expect(phone.rowsById, isEmpty);
    });

    // decisions § 3684
    group('a delete waiting to be sent when its account signs out', () {
      Future<void> signOut() async {
        signedIn = null;
        await phone.clearForSignOut('a');
        expect(phone.rowsById, isEmpty);
      }

      Future<void> back() async {
        signedIn = 'a';
        if (await phone.carryOutDiscards(account)) {
          expect(phone.byId('w'), isNull, reason: 'it is not shown again');
          await phone.syncWithServer(account);
        }
        await refresh();
      }

      test('goes once it is back, a finished workout too', () async {
        await phone.deleteLocal('w');
        await signOut();
        expect(await remembered(), isTrue);
        await back();
        expect(account.deleted, ['w']);
        expect(account.discarded, isEmpty);
        expect(phone.workouts, isEmpty);
        expect(await remembered(), isFalse);
      });

      test('goes though the workout was changed elsewhere since, as it would '
          'have without the sign-out', () async {
        await phone.deleteLocal('w');
        await signOut();
        account.put('w', [_s('Squat', 5, 100), _s('Dip', 6, 0)]);
        await back();
        expect(account.deleted, ['w']);
      });

      test('of a draft goes while it is open, and not once finished elsewhere',
          () async {
        for (final finished in [false, true]) {
          account
            ..rows.remove('w')
            ..deleted.clear()
            ..put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
          await refresh();
          await phone.deleteLocal('w');
          await signOut();
          account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
              row: {'metadata': finished ? _done : _open});
          await back();
          expect(account.deleted, finished ? isEmpty : ['w']);
          expect(phone.workouts, hasLength(finished ? 1 : 0));
          expect(await remembered(), isFalse);
        }
      });

      test('of one finished here alone goes as a finished workout', () async {
        account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
        await refresh();
        await phone.updateLocal('w', metadata: {'gym_adherence': 'completed'});
        final held = phone.byId('w')!;
        await phone.persist(StoredGymWorkout(
          row: {...held.row, 'metadata': _done},
          sets: held.sets,
          syncState: SyncState.pendingUpdate,
          base: held.base,
        ));
        await phone.deleteLocal('w');
        await signOut();
        await back();
        expect(account.deleted, ['w']);
        expect(account.discarded, isEmpty);
      });

      test('keeps to what the runner was told', () async {
        for (final on in [true, false]) {
          for (final promise in DeletePromise.values) {
            account
              ..trashOn = on
              ..trash.clear()
              ..deleted.clear()
              ..put('w', [_s('Squat', 5, 100)]);
            await refresh();
            await phone.deleteLocal('w', promise: promise);
            await signOut();
            await back();
            final why = '${promise.name}, on: $on';
            final trashed = on && promise != DeletePromise.forGood;
            final kept = !on && promise == DeletePromise.restorable;
            expect(account.trash, trashed ? {'w'} : isEmpty, reason: why);
            expect(account.deleted, trashed || kept ? isEmpty : ['w'],
                reason: why);
            expect(phone.byId('w') != null, kept, reason: why);
            expect(await remembered(), isFalse, reason: why);
          }
        }
      });

      test('for good takes the copy another device put in Recently deleted',
          () async {
        await phone.deleteLocal('w', promise: DeletePromise.forGood);
        await signOut();
        account
          ..trashOn = true
          ..bin('w');
        await back();
        expect(account.trash, isEmpty);
        expect(phone.rowsById, isEmpty);
      });

      test('promised as restorable and gone already, brings nothing back',
          () async {
        await phone.deleteLocal('w', promise: DeletePromise.restorable);
        await signOut();
        account.deleteForGood('w');
        await back();
        expect(phone.rowsById, isEmpty);
        expect(await remembered(), isFalse);
      });

      test('owes nothing for a workout never sent, and is owed for one that '
          'may have been', () async {
        for (final sent in [false, true]) {
          await phone.createLocal(
              mark: phone.accountMark(),
              id: 'n',
              startedAt: DateTime.utc(2026, 6, 2),
              sets: [_in('Dip', 6, 0)]);
          if (sent) {
            account.loseAnswer = true;
            await phone.syncWithServer(account);
            account.loseAnswer = false;
          }
          await phone.deleteLocal('n');
          await signOut();
          signedIn = 'a';
          expect((await GymDiscardsOwed.load('a')).keys, sent ? ['n'] : isEmpty);
        }
        await back();
        expect(account.deleted, ['n']);
      });

      test('waits for its own account, and for a connection', () async {
        await phone.deleteLocal('w');
        await signOut();
        signedIn = 'b';
        expect(await phone.carryOutDiscards(account), isFalse);
        signedIn = 'a';
        account.offline = true;
        expect(await phone.carryOutDiscards(account), isFalse);
        expect(await remembered(), isTrue);
        account.offline = false;
        await back();
        expect(account.deleted, ['w']);
      });

      test('outlives a second sign-out before it was sent', () async {
        await phone.deleteLocal('w', promise: DeletePromise.restorable);
        await signOut();
        signedIn = 'a';
        expect(await phone.carryOutDiscards(account), isTrue);
        await signOut();
        account.trashOn = true;
        await back();
        expect(account.trash, {'w'});
      });

      test('a discard owed before is still only of the version thrown away',
          () async {
        await discardedUnder(null);
        signedIn = 'a';
        expect(await phone.carryOutDiscards(account), isTrue);
        await signOut();
        account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]);
        await back();
        expect(account.deleted, isEmpty);
        expect(phone.workouts, hasLength(1));
      });

      /// What every screen that shows gym workouts does.
      Future<void> load() => phone.refreshFromServer(
            () async => [
              for (final e in account.rows.entries)
                (workout: {...e.value}, sets: account.sets[e.key]!),
            ],
            api: account,
            ask: (_) async => const [],
          );

      Future<void> sent() async {
        for (var i = 0; i < 200 && phone.hasPending; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(phone.hasPending, isFalse);
      }

      test('no refresh shows it again, whichever screen asks', () async {
        await phone.deleteLocal('w');
        await signOut();
        signedIn = 'a';
        await load();
        expect(phone.workouts, isEmpty);
        await sent();
        expect(account.deleted, ['w']);
        expect(await remembered(), isFalse);
      });

      test('back as the same account while the sign-out is still queued',
          () async {
        await phone.deleteLocal('w');
        signedIn = null;
        final out = phone.clearForSignOut('a');
        signedIn = 'a';
        await load();
        await out;
        expect(phone.workouts, isEmpty);
        await sent();
        expect(account.deleted, ['w']);
        await load();
        expect(phone.workouts, isEmpty);
      });

      for (final there in [true, false]) {
        for (final when in ['before', 'during', 'after']) {
          test('answered $when the sign-out it is not owed, and a restore '
              'since stands (there: $there)', () async {
            account.trashOn = true;
            if (!there) account.bin('w');
            await phone.deleteLocal('w', promise: DeletePromise.restorable);
            account.holdDelete = Completer();
            final drain = phone.syncWithServer(account);
            await account.deleteOut.future;
            if (when == 'before') {
              account.holdDelete!.complete();
              await Future<void>.delayed(Duration.zero);
            }
            signedIn = null;
            final out = phone.clearForSignOut('a');
            if (when == 'during') {
              await Future<void>.delayed(Duration.zero);
              account.holdDelete!.complete();
            }
            await out;
            if (when == 'after') {
              expect(await remembered(), isTrue);
              account.holdDelete!.complete();
            }
            await drain;
            expect(phone.rowsById, isEmpty);
            expect(await remembered(), isFalse);
            await account.restoreTrashedGymWorkout('w');
            await back();
            expect(account.rows, contains('w'));
            expect(phone.workouts, hasLength(1));
          });
        }
      }

      test('not found, with another account signed in, is no answer to it',
          () async {
        account.trashOn = true;
        account.bin('w');
        await phone.deleteLocal('w');
        account.holdDelete = Completer();
        final drain = phone.syncWithServer(account);
        await account.deleteOut.future;
        await signOut();
        signedIn = 'b';
        account.holdDelete!.complete();
        await drain;
        expect(await remembered(), isTrue);
      });

      test('a permanent delete answered after the sign-out is asked again',
          () async {
        await phone.deleteLocal('w');
        account.holdDelete = Completer();
        final drain = phone.syncWithServer(account);
        await account.deleteOut.future;
        await signOut();
        account.holdDelete!.complete();
        await drain;
        expect(await remembered(), isTrue);
      });

      for (final who in [null, 'b']) {
        test('of a session being read for it is not sent for '
            '${who ?? 'nobody'}, and stays owed', () async {
          account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
          await refresh();
          await phone.deleteLocal('w');
          account.holdRead = Completer();
          final drain = phone.syncWithServer(account);
          await account.readOut.future;
          await signOut();
          signedIn = who;
          account.holdRead!.complete();
          await drain;
          expect(account.deleted, isEmpty);
          expect(await remembered(), isTrue);
          await back();
          expect(account.discarded, ['w']);
          expect(await remembered(), isFalse);
        });
      }

      for (final (state, outAs) in [
        ('with its account here throughout', null),
        ('after the sign-out', (now: null)),
        ('with another account signed in', (now: 'b')),
        ('with its account out and back', (now: 'a')),
      ]) {
        test('refused for want of a trash $state, it is '
            '${outAs == null ? 'forgotten' : 'asked again'}', () async {
          final told = <DeletedItemKind>[];
          OfflineSyncStore.onDeleteNotKept = (kind, _) => told.add(kind);
          addTearDown(() => OfflineSyncStore.onDeleteNotKept = null);
          await phone.deleteLocal('w', promise: DeletePromise.restorable);
          await signOut();
          signedIn = 'a';
          expect(await phone.carryOutDiscards(account), isTrue);
          account.holdOff = Completer();
          final drain = phone.syncWithServer(account);
          await account.deleteOut.future;
          if (outAs != null) {
            await signOut();
            signedIn = outAs.now;
          }
          account.holdOff!.complete();
          await drain;
          expect(await remembered(), outAs != null);
          expect(told, hasLength(outAs == null ? 1 : 0));
          await back();
          expect(told, [DeletedItemKind.gymWorkout]);
          expect(account.deleted, isEmpty);
          expect(phone.workouts, hasLength(1));
          expect(await remembered(), isFalse);
        });
      }

      test('a read with no answer costs one wait, not one for each', () async {
        account.put('v', [_s('Dip', 6, 0)]);
        await refresh();
        await phone.deleteLocal('w');
        await phone.deleteLocal('v');
        await signOut();
        signedIn = 'a';
        account
          ..asked.clear()
          ..noAnswer = true;
        expect(await phone.carryOutDiscards(account), isFalse);
        expect(account.asked, hasLength(1));
        expect((await GymDiscardsOwed.load('a')).keys,
            unorderedEquals(['v', 'w']));
        account.noAnswer = false;
        await back();
        expect(account.deleted, unorderedEquals(['v', 'w']));
      });

      test('a note that is never written does not keep the store full',
          () async {
        await phone.deleteLocal('w');
        SharedPreferencesStorePlatform.instance = _StuckWrites();
        signedIn = null;
        await phone
            .clearForSignOut('a')
            .timeout(kGymDeletesNotedWithin + const Duration(seconds: 5));
        expect(phone.rowsById, isEmpty);
        expect(dir.listSync(), isEmpty);
      });

      for (final promise in [
        DeletePromise.restorable,
        DeletePromise.forGood,
      ]) {
        test('a discard owed before keeps its version and takes what the '
            'runner was told since: ${promise.name}', () async {
          await discardedUnder(null);
          final asOf = (await GymDiscardsOwed.load('a'))['w']!.asOf;
          signedIn = 'a';
          await refresh();
          await phone.deleteLocal('w', promise: promise);
          await signOut();
          final owed = (await GymDiscardsOwed.load('a'))['w']!;
          expect(owed.asOf, asOf);
          expect(owed.promise, promise);
          await back();
          final kept = promise == DeletePromise.restorable;
          expect(account.rows.containsKey('w'), kept);
          expect(phone.workouts, hasLength(kept ? 1 : 0));
        });
      }

      test('a workout restored from Recently deleted is not deleted again',
          () async {
        await phone.deleteLocal('w');
        await signOut();
        signedIn = 'a';
        await phone.forgetDelete('w');
        await back();
        expect(account.deleted, isEmpty);
        expect(phone.workouts, hasLength(1));
      });

      test('a workout restored while the account is asked about it is not '
          'deleted again', () async {
        await phone.deleteLocal('w');
        await signOut();
        signedIn = 'a';
        account.holdRead = Completer();
        final carried = phone.carryOutDiscards(account);
        await account.readOut.future;
        await phone.forgetDelete('w');
        account.holdRead!.complete();
        expect(await carried, isFalse);
        expect(phone.rowsById, isEmpty);
        await back();
        expect(account.deleted, isEmpty);
        expect(phone.workouts, hasLength(1));
      });

      test('a sign-out that cannot remember it still empties the store',
          () async {
        await phone.deleteLocal('w');
        File('${dir.path}/w.json').writeAsStringSync('{"pending_delete');
        await signOut();
        expect(dir.listSync(), isEmpty);
        expect(await remembered(), isFalse);
      });
    });

    test('a discard keeps to what the runner was told', () async {
      account.put('w', [_s('Squat', 5, 100)], row: {'metadata': _open});
      await refresh();
      openIt();
      signedIn = null;
      await phone.clear();
      await phone.discardSession('w',
          from: from, promise: DeletePromise.restorable);
      signedIn = 'a';
      expect(await phone.carryOutDiscards(account), isTrue);
      await phone.syncWithServer(account);
      expect(account.deleted, isEmpty, reason: 'there is no trash to take it');
      expect(await remembered(), isFalse);
    });

    test('is laid over an edit made since the return', () async {
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
          row: {'is_public': true});
      await refresh();
      final sets = [_in('Squat', 5, 110), _in('Row', 8, 50)];
      await phone.updateLocal('w', sets: sets);
      openIt();
      await outAndBack();
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
          row: {'is_public': false});
      await refresh();
      await phone.updateLocal('w', title: 'Since');
      await phone.updateLocal('w', from: from, isPublic: true, sets: sets);
      await phone.syncWithServer(account);
      settledOn(['Squat 5x110.0', 'Row 8x50.0']);
      expect(account.rows['w']!['title'], 'Since');
      expect(account.rows['w']!['is_public'], isFalse);
    });

    // decisions § 3685
    group('saved over another edit that waits too', () {
      final three = [
        _in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0), //
      ];

      /// [sets] saved here and sent with no answer, then a form opened on them,
      /// a sign-out and back, [web] written by another device, and another edit
      /// waiting here by the time the form is saved.
      Future<void> savedOverAnother(
        List<GymSetInput> sets, {
        required bool landed,
        void Function()? web,
        List<GymSetInput>? form,
      }) async {
        await phone.updateLocal('w', sets: sets);
        landed ? account.loseAnswer = true : account.drop = true;
        await phone.syncWithServer(account);
        account
          ..loseAnswer = false
          ..drop = false;
        openIt();
        await outAndBack();
        web?.call();
        await refresh();
        await phone.updateLocal('w', notes: 'Since');
        await phone.updateLocal('w',
            from: from, title: 'Mine', sets: form ?? sets);
      }

      void keptText() {
        expect(account.rows['w']!['title'], 'Mine');
        expect(account.rows['w']!['notes'], 'Since');
      }

      test('a set stored and then deleted on web stays deleted', () async {
        await savedOverAnother(three,
            landed: true,
            web: () => account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]));
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0']);
        keptText();
      });

      test('a set stored and then changed on web is one set', () async {
        await savedOverAnother(three,
            landed: true,
            web: () => account.put('w',
                [_s('Squat', 5, 100), _s('Row', 8, 50), _s('Dip', 9, 0)]));
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 9x0.0']);
        keptText();
      });

      test('a set never stored is sent, with nothing to check', () async {
        await savedOverAnother(three, landed: false);
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0']);
        keptText();
      });

      test('a set taken away in a save that never arrived goes, and is not one '
          'another device logged', () async {
        await savedOverAnother([_in('Squat', 5, 100)], landed: false);
        expect(phone.byId('w')!.notice, isNull,
            reason: 'nothing is said before the account is asked');
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0']);
        keptText();
      });

      test('it waits for a connection, over a restart, and what is changed '
          'meanwhile stays', () async {
        await savedOverAnother(three,
            landed: true,
            web: () => account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]));
        account.offline = true;
        await phone.syncWithServer(account);
        phone = await open();
        await phone.updateLocal('w', sets: [...three, _in('Curl', 10, 10)]);
        account.offline = false;
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Curl 10x10.0']);
        keptText();
      });

      test('an edit made while the account is asked waits for the next drain',
          () async {
        await savedOverAnother(three,
            landed: true,
            web: () => account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]));
        late Future<void> edit;
        account.meanwhile = () => edit = phone.updateLocal('w', durationS: 99);
        await phone.syncWithServer(account);
        await edit;
        expect(phone.hasPending, isTrue);
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0']);
        expect(account.rows['w']!['duration_s'], 99);
        keptText();
      });

      test('a second sign-out before it was asked loses none of it', () async {
        await savedOverAnother(three,
            landed: true,
            web: () => account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]));
        openIt();
        await outAndBack();
        await refresh();
        await phone.updateLocal('w', isPublic: true);
        await phone.updateLocal('w', from: from, durationS: 99);
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0']);
        expect(account.rows['w']!['is_public'], isTrue);
        expect(account.rows['w']!['duration_s'], 99);
        keptText();
      });

      test('a database that cannot say leaves it judged from the sets',
          () async {
        await savedOverAnother(three,
            landed: true,
            web: () => account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]));
        account.older = true;
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0']);
        keptText();
      });

      test('deleted elsewhere for good meanwhile, it comes back whole',
          () async {
        await savedOverAnother(three, landed: false);
        account.deleteForGood('w');
        await phone.syncWithServer(account);
        settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0'],
            notice: GymWorkoutNotice.broughtBack);
        keptText();
      });

      test('a first save stored and then changed on web is one set', () async {
        for (final landed in [true, false]) {
          final id = 'n$landed';
          await phone.createLocal(
              mark: phone.accountMark(),
              id: id,
              startedAt: DateTime.utc(2026, 6, 2),
              sets: [_in('Dip', 6, 0)]);
          account.loseAnswer = landed;
          account.drop = !landed;
          await phone.syncWithServer(account);
          account
            ..loseAnswer = false
            ..drop = false;
          openIt(id);
          await outAndBack();
          if (landed) account.put(id, [_s('Dip', 9, 0)]);
          await refresh();
          if (landed) await phone.updateLocal(id, notes: 'Since');
          final sets = [_in('Dip', 6, 0), _in('Curl', 10, 10)];
          await phone.updateLocal(id, from: from, sets: sets);
          await phone.updateLocal(id, from: from, title: 'Mine', sets: sets);
          await phone.syncWithServer(account);
          expect(_show(account.sets[id]!),
              [landed ? 'Dip 9x0.0' : 'Dip 6x0.0', 'Curl 10x10.0']);
          expect(account.rows[id]!['title'], 'Mine');
          expect(phone.byId(id)!.notice, isNull);
        }
      });

      test('a check-in withdrawn goes from what is kept to ask with', () async {
        account.put('w', [_s('Squat', 5, 100)], row: {
          'metadata': {'session_checkin': 3, 'routine_id': 'r'},
        });
        await refresh();
        await savedOverAnother(three, landed: false);
        String onDisk() => File('${dir.path}/w.json').readAsStringSync();
        expect(onDisk(), contains('session_checkin'));
        await phone.stripSessionCheckins();
        expect(onDisk(), isNot(contains('session_checkin')));
      });

      for (final seed in [7, 8, 9, 10]) {
        test('no set typed here is lost, whatever arrived and when ($seed)',
            () async {
          final random = Random(seed);
          for (var round = 0; round < 15; round++) {
            account
              ..rows.remove('w')
              ..put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)]);
            await phone.clear();
            await refresh();
            final landed = random.nextBool();
            account.delayed = !landed && random.nextBool();
            final form = [...three, if (random.nextBool()) _in('Press', 4, 40)];
            await savedOverAnother(three,
                landed: landed,
                form: form,
                web: random.nextBool()
                    ? null
                    : () => account.put(
                        'w', [...account.sets['w']!, _s('Web', 1, 1)]));
            final web = account.sets['w']!.any((s) => s['exercise_name'] == 'Web');
            if (random.nextBool()) {
              account.loseAnswer = true;
              await phone.syncWithServer(account);
              account.loseAnswer = false;
            }
            if (random.nextBool()) {
              phone.dispose();
              phone = await open();
            }
            await phone.updateLocal('w', sets: [
              for (final s in phone.byId('w')!.sets)
                _in(s['exercise_name'] as String, s['reps'] as int,
                    (s['weight_kg'] as num).toDouble()),
              _in('Last', 2, 20),
            ]);
            await phone.syncWithServer(account);
            await phone.syncWithServer(account);
            account.delayed = false;
            account.takeLate()?.call();
            expect(
              _show(account.sets['w']!),
              unorderedEquals([
                'Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0', 'Last 2x20.0', //
                if (form.length > 3) 'Press 4x40.0',
                if (web) 'Web 1x1.0',
              ]),
              reason: 'round $round',
            );
            expect(phone.hasPending, isFalse);
            keptText();
          }
        });
      }
    });

    test('one the account never had is saved, with no word of a delete',
        () async {
      await phone.createLocal(
          mark: phone.accountMark(),
          id: 'n',
          title: 'New',
          startedAt: DateTime.utc(2026, 6, 2),
          sets: [_in('Dip', 6, 0)]);
      openIt('n');
      await outAndBack();
      await phone.updateLocal('n',
          from: from, sets: [_in('Dip', 6, 0), _in('Curl', 10, 10)]);
      // The next save of the same open screen.
      await phone.updateLocal('n',
          from: from,
          sets: [_in('Dip', 6, 0), _in('Curl', 10, 10), _in('Row', 8, 50)]);
      await phone.syncWithServer(account);
      expect(_show(account.sets['n']!),
          ['Dip 6x0.0', 'Curl 10x10.0', 'Row 8x50.0']);
      expect(phone.byId('n')!.syncState, SyncState.synced);
      expect(phone.byId('n')!.notice, isNull);
    });

    test('one put back and then deleted is deleted on the account too',
        () async {
      openIt();
      await outAndBack();
      await phone.updateLocal('w', from: from, title: 'Again');
      await phone.deleteLocal('w');
      await phone.syncWithServer(account);
      expect(account.rows, isNot(contains('w')));
    });

    test('is never written for somebody else', () async {
      openIt();
      signedIn = null;
      await phone.clear();
      signedIn = 'b';
      await expectLater(phone.updateLocal('w', from: from, title: 'Theirs'),
          throwsStateError);
      expect(phone.rowsById, isEmpty);
    });
  });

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

  List<Map<String, dynamic>> squats(List<int> reps) =>
      [for (final r in reps) _s('Squat', r, 100)];
  List<int> repsOf(List<Map<String, dynamic>> sets) =>
      [for (final s in sets) s['reps'] as int];
  Future<void> edit(List<int> reps) =>
      phone.updateLocal('w', sets: [for (final r in reps) _in('Squat', r, 100)]);

  for (final killed in [false, true]) {
    test('lost answers change neither the sets nor the notice '
        '(app killed: $killed)', () async {
      for (final (base, here, there, want, notice) in [
        ([5, 5, 5], [5, 5], [5, 5, 5, 5], [5, 5, 5], null),
        (
          [5, 5, 5], [4, 5, 5], [6, 5, 5], [6, 4, 5, 5], //
          GymWorkoutNotice.keptBoth
        ),
        ([5, 5], [5, 5, 9], [5, 5, 5], [5, 5, 5, 9], null),
      ]) {
        for (final (lost, older) in [
          for (final lost in [0, 1, 2, 5]) ...[(lost, false), (lost, true)],
        ]) {
          account
            ..older = older
            ..put('w', squats(base));
          await phone.dropGone('w');
          await refresh();
          await edit(here);
          account.put('w', squats(there));
          for (var i = 0; i < lost; i++) {
            account
              ..loseAnswer = i == 0
              ..offline = i > 0;
            await phone.syncWithServer(account);
            expect(repsOf(account.sets['w']!), want);
            if (killed) phone = await open();
          }
          account.loseAnswer = account.offline = false;
          await phone.syncWithServer(account);
          expect(repsOf(account.sets['w']!), want,
              reason: '$base / $here / $there, $lost lost, older $older');
          expect(repsOf(phone.byId('w')!.sets), want);
          expect(phone.byId('w')!.notice, notice);
          expect(phone.hasPending, isFalse);
          await phone.dismissNotice('w');
        }
      }
    });
  }

  for (final landed in [true, false]) {
    test('a set corrected after its save was lost is one set '
        '(landed: $landed)', () async {
      await phone.updateLocal('w', sets: [_in('Squat', 5, 100), _in('Row', 9, 50)]);
      landed ? account.loseAnswer = true : account.drop = true;
      await phone.syncWithServer(account);
      account.loseAnswer = account.drop = false;
      await phone.updateLocal('w', sets: [_in('Squat', 5, 100), _in('Row', 10, 50)]);
      phone = await open();
      await phone.syncWithServer(account);
      settledOn(['Squat 5x100.0', 'Row 10x50.0']);
    });
  }

  for (final (base, here, there, landed, want) in [
    ([5], [5, 9], [5, 12], true, [5, 12]),
    ([5], [5, 9], [5], true, [5]),
    ([5, 8], [5, 9], [5, 8, 7], true, [5, 8, 7]),
    ([5, 5], [5], [5, 5, 8], false, [5, 8]),
    ([5], [5, 9], [5, 12], false, [5, 12, 9]),
  ]) {
    test('the account knows whether $here over $base was stored, not guessed '
        'from $there (stored: $landed)', () async {
      account.put('w', squats(base));
      await refresh();
      await edit(here);
      landed ? account.loseAnswer = true : account.drop = true;
      await phone.syncWithServer(account);
      account.loseAnswer = account.drop = false;
      account.put('w', squats(there));
      phone = await open();
      await phone.syncWithServer(account);
      expect(repsOf(account.sets['w']!), want);
      expect(repsOf(phone.byId('w')!.sets), want);
      expect(phone.byId('w')!.notice, isNull);
    });
  }

  test('a first save an older app cut short before its sets gets them, once',
      () async {
    final made = await phone.createLocal(
      mark: phone.accountMark(),
      startedAt: DateTime.utc(2026, 6, 2),
      sets: [_in('Squat', 5, 100)],
    );
    account.put(made.id, []);
    account.rows[made.id]!['last_modified_at'] =
        made.lastModifiedAt.toIso8601String();
    await phone.syncWithServer(account);
    expect(repsOf(account.sets[made.id]!), [5]);
    expect(phone.byId(made.id)!.syncState, SyncState.synced);
    expect(repsOf(phone.byId(made.id)!.sets), [5]);
  });

  test('sets another device took away do not come back with a first save',
      () async {
    final made = await phone.createLocal(
      mark: phone.accountMark(),
      startedAt: DateTime.utc(2026, 6, 2),
      sets: [_in('Squat', 5, 100)],
    );
    account.put(made.id, []);
    await phone.syncWithServer(account);
    expect(account.sets[made.id], isEmpty);
    expect(phone.byId(made.id)!.sets, isEmpty);
    expect(phone.hasPending, isFalse);
  });

  test('a finished workout is deleted plainly', () async {
    await phone.deleteLocal('w');
    await phone.syncWithServer(account);
    expect(account.deleted, ['w']);
    expect(account.discarded, isEmpty);
  });

  test('an older database gets the save without an id, once', () async {
    account
      ..older = true
      ..put('w', squats([5]));
    await refresh();
    await edit([5, 9]);
    account.loseAnswer = true;
    await phone.syncWithServer(account);
    expect(account.patches, hasLength(1));
    expect(phone.byId('w')!.sent.single.saveId, isNull);
    account.loseAnswer = false;
    phone = await open();
    await phone.syncWithServer(account);
    expect(repsOf(account.sets['w']!), [5, 9]);
    expect(phone.byId('w')!.notice, isNull);
    expect(phone.hasPending, isFalse);
  });

  test('a title and a note written on both devices are not lost unsaid',
      () async {
    await phone.updateLocal('w', title: 'Mine', notes: 'Mine');
    account.put('w', account.sets['w']!,
        row: {'title': 'Theirs', 'notes': 'Theirs'});
    await phone.syncWithServer(account);
    expect(account.rows['w']!['title'], 'Mine');
    expect(account.rows['w']!['notes'], 'Theirs\n\nMine');
    settledOn(['Squat 5x100.0', 'Row 8x50.0'],
        notice: GymWorkoutNotice.keptBoth);
  });

  test('a set corrected while its save is out and lost is one set', () async {
    await phone.updateLocal('w', sets: [_in('Squat', 5, 100), _in('Row', 9, 50)]);
    account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50), _s('Curl', 1, 1)]);
    account
      ..hold = Completer()
      ..loseAnswer = true;
    final drain = phone.syncWithServer(account);
    await account.sent.future;
    final shown = phone.byId('w')!;
    await phone.updateLocal('w',
        from: (copy: shown.copy, era: phone.era, mark: phone.accountMark()),
        sets: [_in('Squat', 5, 100), _in('Row', 10, 50), _in('Curl', 1, 1)]);
    account.hold!.complete();
    await drain;
    account.loseAnswer = false;
    await phone.syncWithServer(account);
    settledOn(['Squat 5x100.0', 'Row 10x50.0', 'Curl 1x1.0']);
  });

  for (final landed in [0, 1, 2]) {
    test('of several first saves, the one stored is what the next is an edit '
        'of (stored: $landed)', () async {
      account.deleteForGood('w');
      await phone.dropGone('w');
      final reps = [[5], [5, 6], [5, 7]];
      final made = await phone.createLocal(
          mark: phone.accountMark(),
          startedAt: DateTime.utc(2026, 6, 1), sets: [_in('Squat', 5, 100)]);
      for (var i = 0; i <= landed; i++) {
        if (i > 0) {
          await phone.updateLocal(made.id,
              sets: [for (final r in reps[i]) _in('Squat', r, 100)]);
        }
        account
          ..drop = i != landed
          ..loseAnswer = true;
        await phone.syncWithServer(account);
      }
      expect(repsOf(account.sets[made.id]!), reps[landed]);
      account.loseAnswer = false;
      phone = await open();
      await phone.updateLocal(made.id,
          sets: [_in('Squat', 5, 100), _in('Squat', 8, 100)]);
      await phone.syncWithServer(account);
      expect(repsOf(account.sets[made.id]!), [5, 8]);
      expect(phone.byId(made.id)!.notice, isNull);
      expect(phone.hasPending, isFalse);
    });
  }

  for (final older in [false, true]) {
    test('the first save the account names is the one, whatever another device '
        'wrote on it (older: $older)', () async {
      account.deleteForGood('w');
      await phone.dropGone('w');
      account
        ..older = older
        ..drop = true
        ..delayed = true;
      final made = await phone.createLocal(
          mark: phone.accountMark(),
          startedAt: DateTime.utc(2026, 6, 1),
          sets: [_in('Squat', 5, 100), _in('Squat', 9, 100)]);
      await phone.syncWithServer(account);
      final first = account.takeLate()!;
      await phone.updateLocal(made.id,
          sets: [_in('Squat', 5, 100), _in('Squat', 8, 100)]);
      await phone.syncWithServer(account);
      account.takeLate();
      expect(account.creates.toSet(), hasLength(older ? 1 : 2));
      account
        ..drop = false
        ..delayed = false;
      first();
      account.put(made.id, squats([5, 9, 7]));
      phone = await open();
      await phone.syncWithServer(account);
      // An older database names none, so the corrected set stays, and it is
      // said.
      expect(repsOf(account.sets[made.id]!), older ? [5, 9, 7, 8] : [5, 8, 7]);
      expect(phone.byId(made.id)!.notice,
          older ? GymWorkoutNotice.keptBoth : isNull);
      expect(phone.hasPending, isFalse);
    });
  }

  test('a first save goes again with the id it had, and without one to an '
      'older database', () async {
    account.deleteForGood('w');
    await phone.dropGone('w');
    account.drop = true;
    final made = await phone.createLocal(
        mark: phone.accountMark(),
        startedAt: DateTime.utc(2026, 6, 1), sets: [_in('Squat', 5, 100)]);
    await phone.syncWithServer(account);
    phone = await open();
    await phone.syncWithServer(account);
    expect(account.creates, [isNotNull, account.creates.first]);
    account
      ..drop = false
      ..older = true;
    await phone.syncWithServer(account);
    expect(account.creates.last, isNull);
    expect(repsOf(account.sets[made.id]!), [5]);
    expect(phone.byId(made.id)!.syncState, SyncState.synced);
  });

  test('a save taken back before its answer came does not return', () async {
    account.put('w', squats([5]));
    await refresh();
    await edit([5, 9]);
    account.drop = account.delayed = true;
    await phone.syncWithServer(account);
    account.drop = false;
    final late = account.takeLate()!;
    await edit([5]);
    await phone.syncWithServer(account);
    late();
    expect(repsOf(account.sets['w']!), [5]);
    expect(phone.hasPending, isFalse);
  });

  test('no set is lost and none multiplies, whatever answers are', () async {
    final rand = Random(11);
    for (var round = 0; round < 300; round++) {
      final start = List.filled(1 + rand.nextInt(3), 5);
      account
        ..older = round.isOdd
        ..takeLate()
        ..deleteForGood('w');
      await phone.dropGone('w');
      if (rand.nextBool()) {
        account.put('w', squats(start));
        await refresh();
      } else {
        await phone.createLocal(
            mark: phone.accountMark(),
            id: 'w',
            startedAt: DateTime.utc(2026, 6, 1),
            sets: [for (final r in start) _in('Squat', r, 100)]);
      }
      var fives = start.length, most = start.length, fresh = 100;
      final alive = <int>{}, gone = <int>{};
      var noticed = false;
      final said = <String>['$start'];
      List<int> change(String who, List<int> sets) {
        final at = rand.nextInt(sets.length + 1);
        final was = at < sets.length ? sets[at] : null;
        final kind = was == null ? 0 : rand.nextInt(4);
        final reps =
            who == 'there' && kind == 0 && rand.nextBool() ? 5 : ++fresh;
        final next = [...sets];
        if (kind > 0) next.removeAt(at);
        if (kind < 3) next.insert(at, reps);
        if (next.isEmpty) return sets;
        if (kind > 0) {
          was == 5 ? fives-- : alive.remove(was);
          if (was != 5 && who == 'here') gone.add(was!);
        }
        if (kind < 3) {
          most++;
          reps == 5 ? fives++ : alive.add(reps);
        }
        said.add('$who $next');
        return next;
      }

      for (var i = 1 + rand.nextInt(5); i > 0; i--) {
        if (rand.nextInt(3) > 0) {
          await edit(change('here', repsOf(phone.byId('w')!.sets)));
        }
        if (account.rows.containsKey('w') && rand.nextBool()) {
          account.put('w', squats(change('there', repsOf(account.sets['w']!))));
        }
        final fate = rand.nextInt(4);
        account
          ..loseAnswer = fate == 0
          ..drop = fate == 1 || fate == 3
          ..delayed = fate == 3;
        said.add(['answer lost', 'never arrived', 'saved', 'late'][fate]);
        await phone.syncWithServer(account);
        said.add('account ${repsOf(account.sets['w'] ?? const [])}');
        noticed |= phone.byId('w')!.notice != null;
        if (rand.nextInt(4) == 0) {
          phone.dispose();
          phone = await open();
        }
      }
      account.loseAnswer = account.drop = false;
      final late = rand.nextBool() ? account.takeLate() : null;
      await phone.syncWithServer(account);
      late?.call();
      noticed |= phone.byId('w')!.notice != null;
      final reps = repsOf(account.sets['w']!);
      final why = '$round: ${said.join(' | ')} gave $reps';
      expect(reps.toSet().containsAll(alive), isTrue, reason: 'lost, $why');
      expect(reps.where((r) => r == 5).length, greaterThanOrEqualTo(fives),
          reason: 'a five lost, $why');
      expect(reps.length, lessThanOrEqualTo(most), reason: 'too many, $why');
      expect(noticed || reps.toSet().intersection(gone).isEmpty, isTrue,
          reason: 'came back unsaid, $why');
      expect(phone.hasPending, isFalse, reason: why);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a finish with no recorded start beats a later autosave elsewhere',
      () async {
    await phone.persist(StoredGymWorkout(
      row: {...account.rows['w']!, 'metadata': _done},
      sets: account.sets['w']!,
      syncState: SyncState.pendingUpdate,
      lastModifiedAt: DateTime.utc(2029),
    ));
    account.put('w', account.sets['w']!, row: {'metadata': _open});
    await phone.syncWithServer(account);
    expect(account.rows['w']!['metadata'], _done);
  });

  test('a name whose capitals alone were corrected is saved', () async {
    await phone.updateLocal('w',
        from: startOf('w'),
        sets: [_in('SQUAT', 5, 100), _in('Row', 8, 50)]);
    await phone.syncWithServer(account);
    settledOn(['SQUAT 5x100.0', 'Row 8x50.0']);
  });

  for (final forGood in [false, true]) {
    test('deleted elsewhere after a lost answer, it comes back whole '
        '(for good: $forGood)', () async {
      await phone.updateLocal('w', sets: [_in('Squat', 4, 100), _in('Dip', 6, 0)]);
      account.loseAnswer = true;
      await phone.syncWithServer(account);
      account.loseAnswer = false;
      forGood ? account.deleteForGood('w') : account.bin('w');
      await phone.syncWithServer(account);
      settledOn(['Squat 4x100.0', 'Dip 6x0.0'],
          notice: GymWorkoutNotice.broughtBack);
    });
  }

  test('signed out while the account is being read, nothing is sent', () async {
    await phone.updateLocal('w', sets: [_in('Squat', 4, 100)]);
    account.meanwhile = () => unawaited(phone.clear());
    await phone.syncWithServer(account);
    expect(account.patches, isEmpty);
    expect(phone.byId('w'), isNull);
    expect((await open()).byId('w'), isNull);
  });

  test('an edit made while the save is out goes next, on what was stored',
      () async {
    await phone.updateLocal('w', sets: [_in('Squat', 5, 105), _in('Row', 8, 50)]);
    account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50), _s('Curl', 1, 1)]);
    account.hold = Completer();
    final opened = startOf('w');
    final drain = phone.syncWithServer(account);
    await account.sent.future;
    await phone.updateLocal('w',
        from: opened,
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

  test('sets logged after a discard on another device are saved at once',
      () async {
    await phone.updateLocal('w', sets: [
      _in('Squat', 5, 100), _in('Row', 8, 50), _in('Dip', 6, 0), //
    ]);
    account.discardElsewhere('w');
    await phone.syncWithServer(account);
    settledOn(['Squat 5x100.0', 'Row 8x50.0', 'Dip 6x0.0'],
        notice: GymWorkoutNotice.broughtBack);
  });

  for (final edited in [false, true]) {
    test('a first save with no answer, discarded elsewhere, goes up again only '
        'for a set logged since (logged: $edited)', () async {
      await phone.dropGone('w');
      account
        ..deleteForGood('w')
        ..loseAnswer = true;
      final made = await phone.createLocal(
          mark: phone.accountMark(),
          startedAt: DateTime.utc(2026, 6, 1),
          sets: [_in('Squat', 5, 100)]);
      await phone.syncWithServer(account);
      account
        ..loseAnswer = false
        ..discardElsewhere(made.id);
      if (edited) {
        await phone.updateLocal(made.id,
            sets: [_in('Squat', 5, 100), _in('Squat', 7, 100)]);
      }
      await phone.syncWithServer(account);
      expect(account.rows.containsKey(made.id), edited);
      expect(phone.hasPending, !edited);
      if (!edited) return;
      expect(repsOf(account.sets[made.id]!), [5, 7]);
      expect(phone.byId(made.id)!.notice, GymWorkoutNotice.broughtBack);
    });
  }

  for (final (what, before, fail) in <(String, bool, void Function(_Account))>[
    ('its row never arrives', true, (a) => a.rowCut = (landed: false)),
    ('its row lands with no answer', true, (a) => a.rowCut = (landed: true)),
    ('the save itself never arrives', false, (a) => a.drop = true),
  ]) {
    test('discarded elsewhere, a set logged since still goes up when $what',
        () async {
      await phone.dropGone('w');
      account
        ..deleteForGood('w')
        ..drop = true;
      final made = await phone.createLocal(
          mark: phone.accountMark(),
          startedAt: DateTime.utc(2026, 6, 1),
          sets: [_in('Squat', 5, 100)]);
      await phone.syncWithServer(account);
      account.drop = false;
      if (before) account.discardElsewhere(made.id);
      await phone.updateLocal(made.id,
          sets: [_in('Squat', 5, 100), _in('Squat', 7, 100)]);
      fail(account);
      await phone.syncWithServer(account);
      expect(phone.hasPending, isTrue);
      expect(account.rows.containsKey(made.id),
          account.rowCut?.landed ?? false);
      account
        ..drop = false
        ..rowCut = null;
      if (!before) account.discardElsewhere(made.id);
      phone = await open();
      await phone.syncWithServer(account);
      expect(repsOf(account.sets[made.id]!), [5, 7]);
      expect(phone.hasPending, isFalse);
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
    final opened = startOf('w');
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
    final opened = startOf('w');
    account.bin('w');
    await phone.dropGone('w');
    await phone.updateLocal('w',
        from: opened, sets: [_in('Squat', 5, 105), _in('Row', 8, 50)]);
    await phone.syncWithServer(account);
    settledOn(['Squat 5x105.0', 'Row 8x50.0'],
        notice: GymWorkoutNotice.broughtBack);
  });

  test('a form left open over a sign-out is refused, not saved for the next account',
      () async {
    final opened = startOf('w');
    await phone.clear();
    await expectLater(
        phone.updateLocal('w', from: opened, sets: [_in('Squat', 5, 105)]),
        throwsStateError);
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

  test('an edit on top of one an older app version kept leaves it the older',
      () async {
    await phone.persist(StoredGymWorkout(
      row: {...account.rows['w']!},
      sets: [_s('Squat', 5, 105)],
      syncState: SyncState.pendingUpdate,
      lastModifiedAt: DateTime.utc(2025),
    ));
    account.put('w', [_s('Squat', 5, 100), _s('Curl', 1, 1)]);
    account.rows['w']!['last_modified_at'] = '2025-06-01T10:00:00.000Z';
    await phone.updateLocal('w', title: 'Mine');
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
      var last = startOf('w');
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
        last = (copy: GymWorkoutCopy(
          row: {...last.copy.row, 'metadata': meta},
          sets: LocalGymStore.gymSetMaps(sets),
        ), era: phone.era, mark: phone.accountMark());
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
      final last = startOf('w');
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

    test('discarded while still open everywhere, it goes, and its late first '
        'save is refused', () async {
      await phone.deleteLocal('w');
      await phone.syncWithServer(account);
      expect(account.discarded, ['w']);
      expect(phone.byId('w'), isNull);
    });

    test('saved as it is from an old card keeps the finished workout', () async {
      final card = phone.byId('w')!;
      account.put('w', [_s('Squat', 5, 100), _s('Row', 8, 50)],
          row: {'metadata': _done});
      await refresh();
      await saveGymDraftAsIs(phone, card, phone.accountMark());
      settledOn(['Squat 5x100.0', 'Row 8x50.0']);
      expect(phone.byId('w')!.row['metadata'], _done);
    });
  });
}
