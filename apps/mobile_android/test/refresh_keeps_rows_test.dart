// What a refresh may not do to the rows already on the phone (decisions
// § 3437): delete or write over the file of work only another open store, or
// none, still has to send; lose its rows to a load queued ahead of it; or pass
// over the server's version of a row because the copy held here is dated
// outside the page.

import 'dart:async';
import 'dart:convert';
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

typedef _Workout = ({
  Map<String, dynamic> workout,
  List<Map<String, dynamic>> sets,
});

final _june = DateTime.utc(2026, 6, 1);

_Workout _workout(String id,
        {String title = 'Legs', DateTime? startedAt, DateTime? changedAt}) =>
    (
      workout: {
        'id': id,
        'title': title,
        'started_at': (startedAt ?? _june).toIso8601String(),
        'last_modified_at': (changedAt ?? _june).toIso8601String(),
      },
      sets: const [],
    );

Map<String, dynamic> _row(String id, {DateTime? at, DateTime? changedAt}) => {
      'id': id,
      'user_id': 'u1',
      'item_name': 'Porridge',
      'title': 'Row',
      'name': 'Row',
      'started_at': (at ?? _june).toIso8601String(),
      'last_modified_at': (changedAt ?? _june).toIso8601String(),
    };

class _Refusing extends ApiClient {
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
  }) async =>
      throw StateError('offline');
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('refresh_keeps_rows'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<LocalGymStore> open() async {
    final store = LocalGymStore();
    await store.init(overrideDirectory: dir);
    return store;
  }

  group('a refresh through one open store, then a relaunch', () {
    test('keeps a workout only another open store holds unsent', () async {
      final first = await open();
      final second = await open();
      final made = await second.createLocal(mark: second.accountMark(), title: 'Mine', startedAt: _june);

      await first.replaceFromServer([_workout('w1')]);

      final relaunched = await open();
      expect(relaunched.byId(made.id)?.row['title'], 'Mine');
      expect(relaunched.rowsById[made.id]!.syncState, SyncState.pendingCreate);
      expect(relaunched.byId('w1'), isNotNull);
    });

    test('keeps one made in a store that has since closed', () async {
      final first = await open();
      final second = await open();
      final made = await second.createLocal(mark: second.accountMark(), title: 'Mine', startedAt: _june);
      second.dispose();

      await first.replaceFromServer([_workout('w1')]);

      expect((await open()).byId(made.id)?.row['title'], 'Mine');
    });

    test('keeps a file no store of this isolate wrote', () async {
      final first = await open();
      final waiting = StoredGymWorkout(
        row: _workout('bg').workout,
        sets: const [],
        syncState: SyncState.pendingCreate,
        lastModifiedAt: _june,
      );
      File('${dir.path}/bg.json').writeAsStringSync(jsonEncode(waiting.toJson()));

      await first.replaceFromServer([_workout('w1')]);

      expect((await open()).byId('bg'), isNotNull);
    });

    test('keeps a delete another open store has not sent, over a newer server '
        'version', () async {
      final first = await open();
      await first.replaceFromServer([_workout('w1')]);
      final second = await open();
      await second.deleteLocal('w1');

      for (var i = 0; i < 2; i++) {
        await first.replaceFromServer([
          _workout('w1',
              title: 'Renamed $i', changedAt: DateTime.utc(2026, 7, 1 + i)),
        ]);
      }

      final relaunched = await open();
      expect(relaunched.byId('w1'), isNull);
      expect(relaunched.rowsById['w1']!.syncState, SyncState.pendingDelete);
    });

    test('keeps a later edit another open store holds, over an older unsent '
        'copy of the same entry', () async {
      Future<LocalFoodStore> openFood() async {
        final store = LocalFoodStore();
        await store.init(overrideDirectory: dir);
        return store;
      }

      final second = await openFood();
      final made =
          await second.createLocal(mark: second.accountMark(), startedAt: _june, itemName: 'Mine');
      final first = await openFood();
      // Marks the create as sent in both stores, so the first one's record is
      // no longer what it last wrote.
      await second.syncWithServer(_Refusing());
      await second.persist(StoredFood(
        row: {...made.row, 'item_name': 'Edited'},
        syncState: SyncState.pendingCreate,
        lastModifiedAt: made.lastModifiedAt.add(const Duration(minutes: 1)),
      ));

      await first.replaceFromServer([_row('f1')]);

      final relaunched = await openFood();
      expect(relaunched.rowsById[made.id]!.row['item_name'], 'Edited');
    });

    test('still drops a workout sent by another store and gone from the '
        'server', () async {
      final first = await open();
      final second = await open();
      final made = await second.createLocal(mark: second.accountMark(), title: 'Mine', startedAt: _june);
      await second.persist(second.asSynced(made));

      await first.replaceFromServer([_workout('w1')]);

      expect((await open()).rowsById.keys, ['w1']);
    });

    test('does not bring back a workout another store deleted', () async {
      final first = await open();
      await first.replaceFromServer([
        _workout('old', startedAt: DateTime.utc(2026, 1, 1)),
        _workout('w1'),
      ]);
      final second = await open();
      final made = await second.createLocal(mark: second.accountMark(), title: 'Mine', startedAt: _june);
      await second.deleteLocal(made.id);
      await second.deleteLocal('old');
      await first.replaceFromServer([_workout('w1')], fetchLimit: 1);
      await second.dropRow('old');

      await first.replaceFromServer([_workout('w1')], fetchLimit: 1);

      expect((await open()).rowsById.keys, ['w1']);
    });

    test('drops a file that cannot be read as a workout', () async {
      final first = await open();
      File('${dir.path}/torn.json').writeAsStringSync('{"row":');
      await first.replaceFromServer([_workout('w1')]);
      expect(File('${dir.path}/torn.json').existsSync(), isFalse);
    });
  });

  final gear = LocalGearStore.new;
  final stores = <String,
      (OfflineSyncStore Function(), Future<void> Function(OfflineSyncStore, String))>{
    'gear': (
      gear,
      (s, id) => (s as LocalGearStore).replaceFromServer([_row(id)]),
    ),
    'food': (
      LocalFoodStore.new,
      (s, id) => (s as LocalFoodStore).replaceFromServer([_row(id)]),
    ),
    'routines': (
      LocalRoutineStore.new,
      (s, id) => (s as LocalRoutineStore)
          .replaceFromServer([(routine: _row(id), exercises: const [])]),
    ),
    'recipes': (
      LocalRecipeStore.new,
      (s, id) => (s as LocalRecipeStore)
          .replaceFromServer([(recipe: _row(id), ingredients: const [])]),
    ),
    'saved meals': (
      LocalMealTemplateStore.new,
      (s, id) => (s as LocalMealTemplateStore)
          .replaceFromServer([(template: _row(id), items: const [])]),
    ),
    'crossings': (
      LocalCrossingsStore.new,
      (s, id) => (s as LocalCrossingsStore).replaceFromServer([
            {..._row(id), 'recorded_at': DateTime.now().toUtc().toIso8601String()},
          ]),
    ),
  };

  for (final MapEntry(key: name, value: (make, fill)) in stores.entries) {
    group('$name:', () {
      test('a load queued ahead of a refresh does not undo it', () async {
        final store = make();
        await store.init(overrideDirectory: dir);
        await fill(store, 'old');

        final gate = Completer<void>();
        final busy = serialiseStoreWrite(dir.path, () => gate.future);
        final load = store.loadAll();
        final refresh = fill(store, 'new');
        gate.complete();
        await Future.wait([busy, load, refresh]);

        expect(store.rowsById.keys, ['new']);
        final relaunched = make();
        await relaunched.init(overrideDirectory: dir);
        expect(relaunched.rowsById.keys, ['new']);
      });

      test('a refresh queued behind a sign-out writes nothing', () async {
        final store = make();
        await store.init(overrideDirectory: dir);

        final gate = Completer<void>();
        final busy = serialiseStoreWrite(dir.path, () => gate.future);
        final wipe = store.clear();
        final refresh = fill(store, 'departed');
        gate.complete();
        await Future.wait([busy, wipe, refresh]);

        expect(store.rowsById, isEmpty);
        expect(dir.listSync(), isEmpty);
      });
    });
  }

  test('an answer that cannot be taken leaves the rows as they were', () async {
    final store = LocalFoodStore();
    await store.init(overrideDirectory: dir);
    await store.replaceFromServer([_row('kept')]);
    await expectLater(
      store.replaceFromServer([
        _row('new'),
        {'item_name': 'no id'},
      ]),
      throwsA(isA<TypeError>()),
    );
    expect(store.rowsById.keys, ['kept']);
  });

  group('the page is checked before the bound:', () {
    final january = DateTime.utc(2026, 1, 1);
    final july = DateTime.utc(2026, 7, 1);

    test('a workout moved to a later date takes the server\'s version',
        () async {
      final store = await open();
      await store.replaceFromServer(
          [_workout('w1'), _workout('moved', startedAt: january)]);
      await store.replaceFromServer([
        _workout('moved', title: 'Later', startedAt: july, changedAt: july),
        _workout('w1'),
      ], fetchLimit: 2);
      expect(store.byId('moved')!.startedAt, july);
      expect(store.byId('moved')!.row['title'], 'Later');
    });

    test('a workout moved earlier than the page leaves it, and the sets behind '
        'the page are read again', () async {
      final store = await open();
      await store.replaceFromServer([
        _workout('moved', startedAt: july),
        _workout('w1'),
      ], fetchLimit: 2);
      await store.replaceFromServer([
        _workout('w1'),
        _workout('w0', startedAt: DateTime.utc(2026, 5, 1)),
      ], fetchLimit: 2);
      expect(store.byId('moved'), isNull);
      expect(store.olderSetsMissing, isTrue);
    });

    for (final (how, limit, start) in [
      ('a full page', 2, null),
      ('a window of days', null, DateTime.utc(2026, 5, 1)),
    ]) {
      test('a food entry moved into $how takes the server\'s version',
          () async {
        final store = LocalFoodStore();
        await store.init(overrideDirectory: dir);
        await store
            .replaceFromServer([_row('f1'), _row('moved', at: january)]);
        await store.replaceFromServer(
          [_row('moved', at: july, changedAt: july), _row('f1')],
          fetchLimit: limit,
          windowStart: start,
        );
        expect(store.rowsById['moved']!.startedAt, july);
      });
    }

    test('a routine changed on another device takes the server\'s version',
        () async {
      final store = LocalRoutineStore();
      await store.init(overrideDirectory: dir);
      await store.replaceFromServer([
        (routine: _row('r1'), exercises: const []),
        (routine: _row('old', changedAt: january), exercises: const []),
      ]);
      await store.replaceFromServer([
        (
          routine: {..._row('old', changedAt: july), 'title': 'Changed'},
          exercises: const [],
        ),
        (routine: _row('r1'), exercises: const []),
      ], fetchLimit: 2);
      expect(store.rowsById['old']!.row['title'], 'Changed');
    });
  });
}
