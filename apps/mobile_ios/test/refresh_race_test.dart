// What happens on the phone between a refresh's read going out and its answer
// being taken (decisions § 3449): a row sent meanwhile is on the account though
// the answer lacks it, one deleted meanwhile is gone though the answer holds
// it, and unsent work a closed store left in the files is taken up.

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_crossings_store.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gear_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';

final _june = DateTime.utc(2026, 6, 1);
final _july = DateTime.utc(2026, 7, 1);

Map<String, dynamic> _row(String id,
        {String name = 'Row', DateTime? at, DateTime? changedAt}) =>
    {
      'id': id,
      'user_id': 'u1',
      'item_name': name,
      'title': name,
      'name': name,
      'started_at': (at ?? _june).toIso8601String(),
      'last_modified_at': (changedAt ?? _june).toIso8601String(),
      'updated_at': (changedAt ?? _june).toIso8601String(),
      'recorded_at': DateTime.now().toUtc().toIso8601String(),
    };

/// For a refresh with no workout to ask about.
Future<List<GymServerWorkout>> _noAsk(List<String> ids) =>
    throw StateError('asked about $ids');

typedef _Kind = (
  OfflineSyncStore Function(),
  Future<void> Function(OfflineSyncStore, List<Map<String, dynamic>>),
);

final _kinds = <String, _Kind>{
  'gym': (
    LocalGymStore.new,
    (s, rows) => (s as LocalGymStore).replaceFromServer(
        [for (final r in rows) (workout: r, sets: const [])]),
  ),
  'food': (
    LocalFoodStore.new,
    (s, rows) => (s as LocalFoodStore).replaceFromServer(rows),
  ),
  'gear': (
    LocalGearStore.new,
    (s, rows) => (s as LocalGearStore).replaceFromServer(rows),
  ),
  'routines': (
    LocalRoutineStore.new,
    (s, rows) => (s as LocalRoutineStore).replaceFromServer(
        [for (final r in rows) (routine: r, exercises: const [])]),
  ),
  'recipes': (
    LocalRecipeStore.new,
    (s, rows) => (s as LocalRecipeStore).replaceFromServer(
        [for (final r in rows) (recipe: r, ingredients: const [])]),
  ),
  'saved meals': (
    LocalMealTemplateStore.new,
    (s, rows) => (s as LocalMealTemplateStore).replaceFromServer(
        [for (final r in rows) (template: r, items: const [])]),
  ),
  'crossings': (
    LocalCrossingsStore.new,
    (s, rows) => (s as LocalCrossingsStore).replaceFromServer(rows),
  ),
};

SyncEntry _entry(
  OfflineSyncStore store,
  Map<String, dynamic> row,
  SyncState state, {
  DateTime? at,
}) =>
    store.entryFromJson({
      'row': row,
      'sync_state': state.wire,
      'last_modified_at': (at ?? _june).toIso8601String(),
      'sets': const [],
      'exercises': const [],
      'items': const [],
      'ingredients': const [],
    });

Future<SyncEntry> _keep(
  OfflineSyncStore store,
  Map<String, dynamic> row,
  SyncState state, {
  DateTime? at,
}) async {
  final entry = _entry(store, row, state, at: at);
  await store.persist(entry);
  return entry;
}

Future<void> _send(OfflineSyncStore store, String id) =>
    store.markSynced(store.rowsById[id]!);

class _Api extends ApiClient {
  final deleted = <String>[];
  Completer<void>? gate;
  final started = Completer<void>();
  int created = 0;

  @override
  Future<void> deleteGear(String id) async => deleted.add(id);

  @override
  Future<GearRow> createGear({
    required String kind,
    required String name,
    String? id,
    String? brand,
    String? model,
    DateTime? purchasedAt,
    int? targetDistanceM,
    String? notes,
  }) async {
    created++;
    if (!started.isCompleted) started.complete();
    await gate?.future;
    return GearRow.fromJson({
      'id': id,
      'owner_id': 'u1',
      'kind': kind,
      'name': name,
      'created_at': _june.toIso8601String(),
      'updated_at': _june.toIso8601String(),
    });
  }
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('refresh_race'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<T> open<T extends OfflineSyncStore>(T Function() make) async {
    final store = make();
    await store.init(overrideDirectory: dir);
    return store;
  }

  for (final MapEntry(key: name, value: (make, fill)) in _kinds.entries) {
    group('$name:', () {
      test('a row sent while the read is out stays', () async {
        final store = await open(make);
        await fill(store, [_row('old')]);
        await _keep(store, _row('waiting'), SyncState.pendingCreate);

        await store.refreshWith(() async {
          await _send(store, 'waiting');
          await _keep(store, _row('made'), SyncState.pendingCreate);
          await _send(store, 'made');
          return [_row('old')];
        }, (rows) => fill(store, rows));

        expect(store.rowsById.keys, unorderedEquals(['old', 'waiting', 'made']));
        final relaunched = await open(make);
        expect(relaunched.rowsById.keys,
            unorderedEquals(['old', 'waiting', 'made']));
      });

      test('a row sent before the read, and gone from the server, goes',
          () async {
        final store = await open(make);
        await _keep(store, _row('gone'), SyncState.pendingCreate);
        await _send(store, 'gone');

        await store.refreshWith(
            () async => [_row('w1')], (rows) => fill(store, rows));

        expect(store.rowsById.keys, ['w1']);
        expect((await open(make)).rowsById.keys, ['w1']);
      });

      test('a row deleted while the read is out does not come back', () async {
        final store = await open(make);
        await fill(store, [_row('w1'), _row('bin')]);

        await store.refreshWith(() async {
          await store.dropRow('bin');
          return [_row('w1'), _row('bin')];
        }, (rows) => fill(store, rows));

        expect(store.rowsById.keys, ['w1']);
        expect((await open(make)).rowsById.keys, ['w1']);
      });
    });
  }

  group('a row sent while the read is out', () {
    final (make, fill) = _kinds['gym']!;

    test('by another open store is taken, and stays there', () async {
      final first = await open(make);
      final second = await open(make);
      await first.refreshWith(() async {
        await _keep(second, _row('made'), SyncState.pendingCreate);
        await _send(second, 'made');
        return [_row('w1')];
      }, (rows) => fill(first, rows));

      expect(first.rowsById.keys, unorderedEquals(['w1', 'made']));
      expect(second.rowsById.keys, contains('made'));
      expect((await open(make)).rowsById.keys, unorderedEquals(['w1', 'made']));
    });

    test('and then deleted in that other store is not taken', () async {
      final first = await open(make);
      final second = await open(make);
      await first.refreshWith(() async {
        await _keep(second, _row('made'), SyncState.pendingCreate);
        await _send(second, 'made');
        await _keep(second, _row('made'), SyncState.pendingDelete);
        return [_row('w1')];
      }, (rows) => fill(first, rows));

      expect(first.rowsById.keys, ['w1']);
      expect((await open(make)).rowsById['made']!.syncState,
          SyncState.pendingDelete);
    });

    test('is not written after a sign-out', () async {
      final store = await open(make);
      await _keep(store, _row('waiting'), SyncState.pendingCreate);
      await store.refreshWith(() async {
        await _send(store, 'waiting');
        await (await open(make)).clear();
        return [_row('w1')];
      }, (rows) => fill(store, rows));
      expect(store.rowsById, isEmpty);
      expect((await open(make)).rowsById, isEmpty);
    });

    test('and edited since keeps the edit to send', () async {
      final store = await open(make);
      await _keep(store, _row('w1'), SyncState.pendingCreate);
      await store.refreshWith(() async {
        await _send(store, 'w1');
        await _keep(store, _row('w1', name: 'Edited'), SyncState.pendingUpdate,
            at: _july);
        return <Map<String, dynamic>>[];
      }, (rows) => fill(store, rows));
      expect(store.rowsById['w1']!.syncState, SyncState.pendingUpdate);
      expect((store.rowsById['w1'] as StoredGymWorkout).row['title'], 'Edited');
    });

    test('stays over an empty answer, which clears the rest', () async {
      final store = await open(make);
      await fill(store, [_row('old')]);
      await _keep(store, _row('waiting'), SyncState.pendingCreate);
      await store.refreshWith(() async {
        await _send(store, 'waiting');
        return <Map<String, dynamic>>[];
      }, (rows) => fill(store, rows));
      expect(store.rowsById.keys, ['waiting']);
    });

    test('stays inside a full page that has no room for it', () async {
      final store = LocalGymStore();
      await store.init(overrideDirectory: dir);
      final older = DateTime.utc(2026, 1, 1);
      await fill(store, [_row('gone', at: _july), _row('older', at: older)]);
      await store.refreshFromServer(() async {
        await _keep(store, _row('made', at: _july), SyncState.pendingCreate);
        await _send(store, 'made');
        return [(workout: _row('w1'), sets: const [])];
      }, fetchLimit: 1, ask: (ids) async => const []);
      expect(store.rowsById.keys, unorderedEquals(['w1', 'made', 'older']));
    });

    test('goes with the next refresh once the server no longer has it',
        () async {
      final store = await open(make);
      await _keep(store, _row('waiting'), SyncState.pendingCreate);
      await expectLater(
        store.refreshWith<List<Map<String, dynamic>>>(() async {
          await _send(store, 'waiting');
          throw StateError('offline');
        }, (rows) => fill(store, rows)),
        throwsStateError,
      );
      expect(store.rowsById.keys, ['waiting']);
      await store.refreshWith(
          () async => [_row('w1')], (rows) => fill(store, rows));
      expect(store.rowsById.keys, ['w1']);
    });

    test('as an edit is not undone by an answer from before it', () async {
      for (final kind in ['gear', 'food']) {
        final (make, fill) = _kinds[kind]!;
        final store = await open(make);
        await fill(store, [_row('g1')]);
        await store.refreshWith(() async {
          await _keep(store, {..._row('g1'), 'name': 'New', 'item_name': 'New'},
              SyncState.pendingUpdate,
              at: _july);
          await _send(store, 'g1');
          return [_row('g1')];
        }, (rows) => fill(store, rows));
        final row = store.rowsById['g1']!.toJson()['row'] as Map;
        expect(row['name'], 'New', reason: kind);
        await store.clear();
      }
    });
  });

  group('a checkpoint crossing, which the server keeps under an id of its own,', () {
    final start = DateTime.utc(2026, 12, 27, 8);
    Map<String, dynamic> held(String id,
            {String? bib = '7',
            String? user,
            String checkpoint = 'c',
            DateTime? inTime,
            DateTime? outTime}) =>
        {
          'id': id,
          'event_id': 'e',
          'checkpoint_id': checkpoint,
          'instance_start': '2026-12-27T08:00:00+00:00',
          'user_id': user,
          'bib': bib,
          'in_time': inTime?.toIso8601String(),
          'out_time': outTime?.toIso8601String(),
          'recorded_at': DateTime.now().toUtc().toIso8601String(),
          'updated_at': start.toIso8601String(),
        };

    Future<List<Map<String, dynamic>>> sentDuring(
      List<Map<String, dynamic>> answer, {
      String? bib = '7',
      String? user,
      DateTime? inTime,
      DateTime? outTime,
    }) async {
      final store = await open(LocalCrossingsStore.new);
      final made = await store.createLocal(
          mark: store.accountMark(),
          eventId: 'e',
          checkpointId: 'c',
          instanceStart: start,
          bib: bib,
          userId: user,
          inTime: inTime,
          outTime: outTime);
      await store.refreshWith(() async {
        await _send(store, made.id);
        return answer;
      },
          (rows) => store.replaceFromServer(rows,
              eventId: 'e', instanceStart: start));
      final relaunched = await open(LocalCrossingsStore.new);
      expect(relaunched.rowsById.keys, unorderedEquals(store.rowsById.keys));
      return store.rows;
    }

    final at = start.add(const Duration(hours: 1));
    final later = start.add(const Duration(hours: 2));

    test('shows once when the answer already holds it', () async {
      final rows =
          await sentDuring([held('server', inTime: at)], inTime: at);
      expect(rows.map((r) => r['id']), ['server']);
    });

    test('stays when the answer lacks it', () async {
      final rows = await sentDuring([
        held('other bib', bib: '8'),
        held('other stop', checkpoint: 'd'),
      ], inTime: at);
      expect(rows, hasLength(3));
      expect(rows.where((r) => r['bib'] == '7' && r['checkpoint_id'] == 'c'),
          hasLength(1));
    });

    test('is matched by runner before bib', () async {
      final rows = await sentDuring([
        held('same runner', bib: null, user: 'u7', inTime: at),
        held('same bib', user: 'u8', inTime: at),
      ], user: 'u7', inTime: at);
      expect(rows.map((r) => r['id']),
          unorderedEquals(['same runner', 'same bib']));
    });

    test('keeps the OUT when the answer is from before it was merged in',
        () async {
      final rows =
          await sentDuring([held('server', inTime: at)], outTime: later);
      expect(rows.map((r) => r['id']), ['server']);
      expect(parseServerTimestamp(rows.single['in_time']), at);
      expect(parseServerTimestamp(rows.single['out_time']), later);
    });
  });

  group('an older answer that lands after a newer one', () {
    /// Starts a read answering [older], takes [newer] through [through], then
    /// lets the older one land.
    Future<void> outOfOrder(
      OfflineSyncStore store,
      Future<void> Function(OfflineSyncStore, List<Map<String, dynamic>>) fill,
      List<Map<String, dynamic>> older,
      List<Map<String, dynamic>> newer, {
      OfflineSyncStore? through,
      Future<void> Function()? between,
    }) async {
      final slow = Completer<void>();
      final first = store.refreshWith(() async {
        await slow.future;
        return older;
      }, (rows) => fill(store, rows));
      final taker = through ?? store;
      await taker.refreshWith(() async => newer, (rows) => fill(taker, rows));
      await between?.call();
      slow.complete();
      expect(await first, older);
    }

    for (final MapEntry(key: name, value: (make, fill)) in _kinds.entries) {
      test('$name: changes nothing', () async {
        final store = await open(make);
        await outOfOrder(store, fill, [_row('w1'), _row('gone')],
            [_row('w1', name: 'New', changedAt: _july), _row('added')]);
        expect(store.rowsById.keys, unorderedEquals(['w1', 'added']));
        expect((store.rowsById['w1']!.toJson()['row'] as Map)['name'], 'New');
        expect((await open(make)).rowsById.keys,
            unorderedEquals(['w1', 'added']));
      });

      test('$name: through another open store takes none of its rows away',
          () async {
        final store = await open(make);
        final other = await open(make);
        await outOfOrder(store, fill, [_row('w1')],
            [_row('w1', name: 'New', changedAt: _july), _row('added')],
            through: other);
        expect(store.rowsById.keys, unorderedEquals(['w1', 'added']));
        expect((store.rowsById['w1']!.toJson()['row'] as Map)['name'], 'New');
        expect((await open(make)).rowsById.keys,
            unorderedEquals(['w1', 'added']));
      });
    }

    test('does not say the gym history is whole', () async {
      final store = LocalGymStore();
      await store.init(overrideDirectory: dir);
      final slow = Completer<void>();
      final first = store.refreshFromServer(() async {
        await slow.future;
        return [(workout: _row('w1'), sets: const [])];
      }, fetchLimit: 2, ask: _noAsk);
      await store.refreshFromServer(
          () async => [
                (workout: _row('w1'), sets: const []),
                (workout: _row('w2', at: _july), sets: const []),
              ],
          fetchLimit: 2,
          ask: _noAsk);
      slow.complete();
      await first;
      expect(store.rowsById.keys, unorderedEquals(['w1', 'w2']));
      expect(store.olderSetsMissing, isTrue);
      final relaunched = LocalGymStore();
      await relaunched.init(overrideDirectory: dir);
      expect(relaunched.olderSetsMissing, isTrue);
    });

    test('does not say so through another store that has work of its own',
        () async {
      final store = LocalGymStore();
      final other = LocalGymStore();
      await store.init(overrideDirectory: dir);
      await other.init(overrideDirectory: dir);
      await _keep(store, _row('mine'), SyncState.pendingCreate);
      final slow = Completer<void>();
      final first = store.refreshFromServer(() async {
        await slow.future;
        return [(workout: _row('w1'), sets: const [])];
      }, fetchLimit: 2, ask: _noAsk);
      await other.refreshFromServer(
          () async => [
                (workout: _row('w1'), sets: const []),
                (workout: _row('w2', at: _july), sets: const []),
              ],
          fetchLimit: 2,
          ask: _noAsk);
      slow.complete();
      await first;
      expect(store.rowsById.keys, unorderedEquals(['w1', 'w2', 'mine']));
      expect(store.olderSetsMissing, isTrue);
      final relaunched = LocalGymStore();
      await relaunched.init(overrideDirectory: dir);
      expect(relaunched.olderSetsMissing, isTrue);
    });

    test('leaves a row sent between the two, and one still to send', () async {
      final (make, fill) = _kinds['gym']!;
      final store = await open(make);
      await _keep(store, _row('sent'), SyncState.pendingCreate);
      await _keep(store, _row('waiting'), SyncState.pendingCreate);
      await outOfOrder(store, fill, [_row('w1')], [_row('w1')],
          between: () => _send(store, 'sent'));
      expect(store.rowsById.keys, unorderedEquals(['w1', 'sent', 'waiting']));
      expect(store.rowsById['waiting']!.syncState, SyncState.pendingCreate);
    });

    group('food moved or deleted elsewhere,', () {
      final d1 = DateTime.utc(2026, 6, 1);
      final d8 = DateTime.utc(2026, 6, 8);

      /// Holds an entry of 8 June. The week of 1 June is asked for first and
      /// answers [week] last, after [newer].
      Future<LocalFoodStore> lastWeek(
        List<Map<String, dynamic>> week,
        Future<void> Function(LocalFoodStore store) newer,
      ) async {
        final store = LocalFoodStore();
        await store.init(overrideDirectory: dir);
        await store.replaceFromServer([_row('m', at: d8)]);
        final slow = Completer<void>();
        final first = store.refreshWith(() async {
          await slow.future;
          return week;
        },
            (rows) => store.replaceFromServer(rows,
                windowStart: d1, windowEnd: d8),
            partial: true);
        await newer(store);
        expect(store.rowsById.containsKey('m'), isFalse);
        slow.complete();
        await first;
        final relaunched = LocalFoodStore();
        await relaunched.init(overrideDirectory: dir);
        expect(
            relaunched.rowsById.keys, unorderedEquals(store.rowsById.keys));
        return store;
      }

      Future<void> nextWeek(LocalFoodStore store) =>
          store.refreshWith<List<Map<String, dynamic>>>(
          () async => <Map<String, dynamic>>[],
          (rows) => store.replaceFromServer(rows,
              windowStart: d8, windowEnd: d8.add(const Duration(days: 7))),
          partial: true);

      Future<void> fullPage(LocalFoodStore store) =>
          store.refreshWith<List<Map<String, dynamic>>>(
          () async => [_row('n', at: d8.subtract(const Duration(hours: 1)))],
          (rows) => store.replaceFromServer(rows, fetchLimit: 1));

      Future<void> whole(LocalFoodStore store) =>
          store.refreshWith<List<Map<String, dynamic>>>(
          () async => <Map<String, dynamic>>[],
          (rows) => store.replaceFromServer(rows));

      for (final (name, newer) in [
        ('the week it left', nextWeek),
        ('a full page', fullPage),
      ]) {
        test('is shown on its new day after $name dropped it', () async {
          final store =
              await lastWeek([_row('m', at: d1, changedAt: _july)], newer);
          expect(store.rowsById['m']!.startedAt, d1);
        });

        test('stays gone after $name dropped it, over the version dropped',
            () async {
          final store = await lastWeek([_row('m', at: d8)], newer);
          expect(store.rowsById.containsKey('m'), isFalse);
        });
      }

      test('stays gone after a read of everything, whatever the older holds',
          () async {
        final store =
            await lastWeek([_row('m', at: d1, changedAt: _july)], whole);
        expect(store.rowsById, isEmpty);
      });

      test('stays gone when it was deleted here', () async {
        final store = await lastWeek(
            [_row('m', at: d1, changedAt: _july)], (s) => s.dropRow('m'));
        expect(store.rowsById, isEmpty);
      });
    });

    for (final MapEntry(key: name, value: (make, page)) in {
      'gym': (
        LocalGymStore.new as OfflineSyncStore Function(),
        (OfflineSyncStore s, List<Map<String, dynamic>> rows) =>
            (s as LocalGymStore).replaceFromServer(
                [for (final r in rows) (workout: r, sets: const [])],
                fetchLimit: 1),
      ),
      'routines': (
        LocalRoutineStore.new as OfflineSyncStore Function(),
        (OfflineSyncStore s, List<Map<String, dynamic>> rows) =>
            (s as LocalRoutineStore).replaceFromServer(
                [for (final r in rows) (routine: r, exercises: const [])],
                fetchLimit: 1),
      ),
    }.entries) {
      test('$name: brings a later version of a row another store\'s full page '
          'dropped', () async {
        final august = DateTime.utc(2026, 8, 1);
        for (final (changedAt, shown) in [(_july, false), (august, true)]) {
          final store = await open(make);
          await page(store, [_row('m', at: _july, changedAt: _july)]);
          final other = await open(make);
          await outOfOrder(
              store,
              page,
              [_row('m', at: _july, changedAt: changedAt)],
              [_row('w1')],
              through: other);
          expect(store.rowsById.containsKey('m'), shown);
          await store.clear();
        }
      });
    }

    test('of other days than the newer one is still taken', () async {
      final store = LocalFoodStore();
      await store.init(overrideDirectory: dir);
      Future<void> read(DateTime day, Future<List<Map<String, dynamic>>> rows) =>
          store.refreshWith<List<Map<String, dynamic>>>(
              () => rows,
              (r) => store.replaceFromServer(r,
                  windowStart: day,
                  windowEnd: day.add(const Duration(days: 1))),
              partial: true);
      final slow = Completer<List<Map<String, dynamic>>>();
      final first = read(_june, slow.future);
      await read(_july, Future.value([_row('july', at: _july)]));
      slow.complete([_row('june')]);
      await first;
      expect(store.rowsById.keys, unorderedEquals(['july', 'june']));
    });
  });

  test('an edit from a phone whose clock is behind stands, and gives way to a '
      'later one', () async {
    final store = LocalFoodStore();
    await store.init(overrideDirectory: dir);
    Map<String, dynamic> food(String name, int minute) => _row('f',
        name: name, changedAt: _july.add(Duration(minutes: minute)));
    await store.replaceFromServer([_row('f')]);
    String name() => store.rowsById['f']!.row['item_name'] as String;

    await store.refreshWith(() async {
      await _keep(store, food('Mine', 50), SyncState.pendingUpdate,
          at: _july.add(const Duration(minutes: 50)));
      await _send(store, 'f');
      return [food('Web', 60)];
    }, store.replaceFromServer);
    expect(name(), 'Mine');
    await store.refreshWith(
        () async => [food('Mine', 50)], store.replaceFromServer);
    expect(name(), 'Mine');
    await store.refreshWith(
        () async => [food('Web later', 90)], store.replaceFromServer);
    expect(name(), 'Web later');
  });

  test('an edit to a shoe no refresh has brought back yet stands', () async {
    final store = LocalGearStore();
    await store.init(overrideDirectory: dir);
    final made = await store.createLocal(mark: store.accountMark(), kind: 'shoe', name: 'Old');
    await _send(store, made.id);
    await store.refreshWith(() async {
      await store.updateLocal(made.id, {'name': 'New'});
      await _send(store, made.id);
      return [_row(made.id, name: 'Old')];
    }, store.replaceFromServer);
    expect(store.rows.single['name'], 'New');
  });

  test('a routine made private while the read is out stays private', () async {
    final store = LocalRoutineStore();
    await store.init(overrideDirectory: dir);
    final row = {..._row('r'), 'is_public_template': true};
    Future<void> fill(bool? _) =>
        store.replaceFromServer([(routine: row, exercises: const [])]);
    await fill(null);
    await store.refreshWith(() async {
      await store.setPublicLocal('r', false);
      return true;
    }, fill);
    expect(store.rowsById['r']!.row['is_public_template'], isFalse);
  });

  test('a delete taken back while the read is out does not hide the row',
      () async {
    final (make, fill) = _kinds['gym']!;
    final store = await open(make);
    await _keep(store, _row('w1'), SyncState.pendingDelete);
    await store.refreshWith(() async {
      await store.forgetDelete('w1');
      return [_row('w1')];
    }, (rows) => fill(store, rows));
    expect(store.rowsById['w1']!.syncState, SyncState.synced);
  });

  group('unsent work left in the files by a store that has closed', () {
    Future<LocalGearStore> gear() => open(LocalGearStore.new);

    test('is shown and sent by the store that refreshes', () async {
      final first = await gear();
      final second = await gear();
      final made = await second.createLocal(mark: second.accountMark(), kind: 'shoe', name: 'Mine');
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById.keys, unorderedEquals(['g1', made.id]));
      expect(first.rowsById[made.id]!.syncState, SyncState.pendingCreate);
      expect(first.isOnlyHere(made.id), isTrue);
      final api = _Api();
      expect(await first.syncWithServer(api), 1);
      expect(api.created, 1);
      expect((await gear()).hasPending, isFalse);
    });

    test('is taken when the answer changes nothing', () async {
      final first = await gear();
      final server = [_row('g1')];
      await first.replaceFromServer(server);
      final second = await gear();
      await second.updateLocal('g1', {'name': 'Edited'});
      second.dispose();

      await first.refreshWith(() async => server, first.replaceFromServer);

      expect(first.rowsById['g1']!.syncState, SyncState.pendingUpdate);
      expect(first.rowsById['g1']!.row['name'], 'Edited');
    });

    test('hides and sends a delete', () async {
      final first = await gear();
      await first.replaceFromServer([_row('g1')]);
      final second = await gear();
      await second.deleteLocal('g1');
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rows, isEmpty);
      final api = _Api();
      await first.syncWithServer(api);
      expect(api.deleted, ['g1']);
      expect((await gear()).rowsById, isEmpty);
    });

    test('is left alone while another open store holds it', () async {
      final first = await gear();
      final second = await gear();
      final made = await second.createLocal(mark: second.accountMark(), kind: 'shoe', name: 'Mine');

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById.keys, ['g1']);
      expect((await gear()).rowsById.keys, contains(made.id));
    });

    test('is left alone while that store is still sending it', () async {
      final first = await gear();
      final second = await gear();
      final made = await second.createLocal(mark: second.accountMark(), kind: 'shoe', name: 'Mine');
      final api = _Api()..gate = Completer<void>();
      final drain = second.syncWithServer(api);
      await api.started.future;
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);
      expect(first.rowsById.keys, ['g1']);
      await first.syncWithServer(api);
      expect(api.created, 1);

      api.gate!.complete();
      expect(await drain, 1);
      expect((await gear()).rowsById[made.id]!.syncState, SyncState.synced);
    });

    test('is not written back by a send that outlives a sign-out', () async {
      final first = await gear();
      final second = await gear();
      await second.createLocal(mark: second.accountMark(), kind: 'shoe', name: 'One');
      await second.createLocal(mark: second.accountMark(), kind: 'shoe', name: 'Two');
      final api = _Api()..gate = Completer<void>();
      final drain = second.syncWithServer(api);
      await api.started.future;
      second.dispose();
      await first.clear();
      api.gate!.complete();
      await drain;

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(api.created, 1);
      expect(first.rowsById.keys, ['g1']);
      expect((await gear()).rowsById.keys, ['g1']);
    });

    test('does not replace this store\'s own unsent work', () async {
      final first = await gear();
      await first.replaceFromServer([_row('g1')]);
      final second = await gear();
      await _keep(
          first, _row('g1', name: 'First'), SyncState.pendingUpdate);
      await _keep(
          second, _row('g1', name: 'Second'), SyncState.pendingUpdate);
      second.dispose();

      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById['g1']!.row['name'], 'First');
      expect((await gear()).rowsById['g1']!.row['name'], 'Second');
    });

    test('is not taken after a sign-out', () async {
      final first = await gear();
      final second = await gear();
      await second.createLocal(mark: second.accountMark(), kind: 'shoe', name: 'Mine');
      second.dispose();
      await first.refreshWith(() async {
        await first.clear();
        return [_row('g1')];
      }, first.replaceFromServer);
      expect(first.rowsById, isEmpty);
      await first.refreshWith(() async => [_row('g2')], first.replaceFromServer);
      expect(first.rowsById.keys, ['g2']);
    });

    test('is not a delete once that delete has been taken back', () async {
      final first = await gear();
      await first.replaceFromServer([_row('g1')]);
      final second = await gear();
      await second.deleteLocal('g1');
      second.dispose();

      await first.forgetDelete('g1');
      await first.refreshWith(() async => [_row('g1')], first.replaceFromServer);

      expect(first.rowsById['g1']!.syncState, SyncState.synced);
    });
  });
}
