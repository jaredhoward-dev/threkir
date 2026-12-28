// A row made by something begun before a sign-out is refused, however late its
// write is asked for (decisions § 3475), unless the same account is back
// (decisions § 3512).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/local_crossings_store.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gear_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_store_wipe.dart';
import '../lib/offline_sync_store.dart';

final _at = DateTime.utc(2026, 6, 1);

Future<SyncEntry> _create(OfflineSyncStore store, AccountMark mark) =>
    switch (store) {
      LocalGearStore s => s.createLocal(mark: mark, kind: 'shoe', name: 'A'),
      LocalGymStore s => s.createLocal(mark: mark, startedAt: _at),
      LocalFoodStore s =>
        s.createLocal(mark: mark, startedAt: _at, itemName: 'A'),
      LocalRoutineStore s => s.createLocal(mark: mark, title: 'A'),
      LocalMealTemplateStore s => s.createLocal(mark: mark, name: 'A'),
      LocalRecipeStore s => s.createLocal(mark: mark, name: 'A'),
      LocalCrossingsStore s => s.createLocal(
          mark: mark, eventId: 'e', checkpointId: 'c', instanceStart: _at),
      _ => throw StateError('add ${store.debugLabel} here'),
    };

/// Every way a caller changes or deletes a row by its id.
Map<String, Future<Object?> Function()> _byId(
        OfflineSyncStore store, String id) =>
    {
      'forgetDelete': () => store.forgetDelete(id).then((_) => null),
      'dropGone': () => store.dropGone(id).then((_) => null),
      ...switch (store) {
        LocalGearStore s => {
            'updateLocal': () => s.updateLocal(id, {'name': 'B'}),
            'retireLocal': () => s.retireLocal(id).then((_) => null),
            'unretireLocal': () => s.unretireLocal(id).then((_) => null),
            'deleteLocal': () => s.deleteLocal(id).then((_) => null),
          },
        LocalGymStore s => {
            'updateLocal': () =>
                s.updateLocal(id, title: 'B').then((_) => null),
            'dismissNotice': () => s.dismissNotice(id).then((_) => null),
            'deleteLocal': () => s.deleteLocal(id).then((_) => null),
          },
        LocalFoodStore s => {
            'updateLocal': () => s.updateLocal(id, itemName: 'B'),
            'deleteLocal': () => s.deleteLocal(id).then((_) => null),
          },
        LocalRoutineStore s => {
            'setPublicLocal': () =>
                s.setPublicLocal(id, true).then((_) => null),
            'keepMine': () => s.keepMine(id).then((_) => null),
            'saveAsNew': () => s.saveAsNew(id),
            'deleteLocal': () => s.deleteLocal(id).then((_) => null),
          },
        LocalMealTemplateStore s => {
            'deleteLocal': () => s.deleteLocal(id).then((_) => null),
          },
        LocalRecipeStore s => {
            'deleteLocal': () => s.deleteLocal(id).then((_) => null),
          },
        _ => const <String, Future<Object?> Function()>{},
      },
    };

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('account_mark_'));
  tearDown(() {
    OfflineSyncStore.currentUserIdProvider = null;
    dir.deleteSync(recursive: true);
  });

  final stores = <OfflineSyncStore Function()>[
    for (var i = 0; i < buildScreenOwnedOfflineStores().length; i++)
      () => buildScreenOwnedOfflineStores()[i],
    LocalGearStore.new,
    LocalGymStore.new,
    LocalFoodStore.new,
  ];

  for (final make in stores) {
    group(make().debugLabel, () {
      late OfflineSyncStore store;

      setUp(() async {
        store = make();
        await store.init(overrideDirectory: dir);
      });

      /// Sign-out clears through an instance of its own.
      Future<void> signOut() async {
        final other = make();
        await other.init(overrideDirectory: dir);
        await other.clear();
      }

      void expectNothing() {
        expect(store.rowsById, isEmpty);
        expect(dir.listSync(), isEmpty);
      }

      test('refuses a create begun before a sign-out and asked for after',
          () async {
        final mark = store.accountMark();
        await signOut();
        await expectLater(_create(store, mark), throwsStateError);
        expectNothing();

        await _create(store, store.accountMark());
        expect(store.rowsById, hasLength(1));
      });

      test('takes one from the same account once it is back, and from nobody '
          'else', () async {
        String? signedIn = 'a';
        OfflineSyncStore.currentUserIdProvider = () => signedIn;
        final mark = store.accountMark();

        // Before the sign-out has emptied the store, too.
        signedIn = 'b';
        await expectLater(_create(store, mark), throwsStateError);
        signedIn = null;
        await signOut();
        await expectLater(_create(store, mark), throwsStateError);
        signedIn = 'b';
        await expectLater(_create(store, mark), throwsStateError);
        expectNothing();

        signedIn = 'a';
        expect(mark.stands, isFalse,
            reason: 'what the store held then is still gone');
        await _create(store, mark);
        expect(store.rowsById, hasLength(1));
      });

      test('refuses one begun with nobody signed in, whoever is now', () async {
        String? signedIn;
        OfflineSyncStore.currentUserIdProvider = () => signedIn;
        final mark = store.accountMark();
        await signOut();
        signedIn = 'a';
        await expectLater(_create(store, mark), throwsStateError);
        expectNothing();
      });

      test('refuses one queued behind the sign-out', () async {
        final mark = store.accountMark();
        final cleared = store.clear();
        await expectLater(_create(store, mark), throwsStateError);
        await cleared;
        expectNothing();
      });

      test('refuses a restored row and a backup begun before it', () async {
        final made = await _create(store, store.accountMark());
        final record = {...made.toJson(), 'sync_state': 'synced'};
        final mark = store.accountMark();
        await signOut();
        await store.installRestored(store.entryFromJson(record), mark: mark);
        await expectLater(
            store.restoreFromBackup([record], mark: mark), throwsStateError);
        expectNothing();
      });

      test('changes and deletes nothing by the id of a row a sign-out took',
          () async {
        final made = await _create(store, store.accountMark());
        await signOut();
        for (final MapEntry(key: name, value: change)
            in _byId(store, made.id).entries) {
          expect(await change(), anyOf(isNull, isFalse), reason: name);
          expectNothing();
        }
      });
    });
  }

  test('a workout edit begun before a sign-out does not put it back', () async {
    final store = LocalGymStore();
    await store.init(overrideDirectory: dir);
    final made =
        await store.createLocal(mark: store.accountMark(), startedAt: _at);
    final from = (copy: made.copy, era: store.era, mark: store.accountMark());
    await store.clear();
    await expectLater(
        store.updateLocal(made.id, from: from, title: 'B'), throwsStateError);
    expect(store.rowsById, isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('a mark of another store is refused', () async {
    final store = LocalGearStore();
    await store.init(overrideDirectory: dir);
    await expectLater(
        _create(store, LocalGearStore().accountMark()), throwsArgumentError);
  });
}
