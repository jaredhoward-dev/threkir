import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:core_models/core_models.dart';

import '../lib/account_erasure_markers.dart';
import '../lib/gym_compose_draft.dart';
import '../lib/last_browse_fix.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gear_store.dart';
import '../lib/local_run_store.dart';
import '../lib/map_view_memory.dart';
import '../lib/offline_store_wipe.dart';
import '../lib/offline_sync_store.dart';
import '../lib/orphaned_recording.dart';
import '../lib/push_token_debt.dart';
import '../lib/screens/roadbook_screen.dart';
import '../lib/watch_sent_routes.dart';
import 'source_scan.dart';

/// Pins the issue #228 fix: sign-out must wipe EVERY OfflineSyncStore-backed
/// local store, including the screen-owned types that main.dart holds no
/// singleton for (routines, meal templates, recipes, checkpoint crossings).
/// Before the fix, a different user signing in on the same device both saw
/// the prior user's rows and adopted them — replaceFromServer
/// preserves pendingCreate rows and syncWithServer pushes them into the new
/// account. The list-completeness half (a NEW subclass must land in a wipe
/// list) is the offline-store guard in architecture_guards_test.dart.
void main() {
  test('registry builds one instance of each screen-owned store type', () {
    final types = buildScreenOwnedOfflineStores()
        .map((s) => s.runtimeType.toString())
        .toList();
    expect(types, [
      'LocalRoutineStore',
      'LocalMealTemplateStore',
      'LocalRecipeStore',
      'LocalCrossingsStore',
    ]);
  });

  test('wipe clears every screen-owned store directory on disk', () async {
    final root = Directory.systemTemp.createTempSync('wipe_test');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory dirFor(String subdir) => Directory('${root.path}/$subdir');

    // Plant a row-shaped file in each store's directory, the way a prior
    // user's unsynced rows would sit there at sign-out.
    for (final store in buildScreenOwnedOfflineStores()) {
      final d = dirFor(store.storeSubdir)..createSync(recursive: true);
      File('${d.path}/prior-user-row.json').writeAsStringSync('{}');
    }

    await wipeScreenOwnedOfflineStores(dirFor: dirFor);

    for (final store in buildScreenOwnedOfflineStores()) {
      final left = dirFor(store.storeSubdir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      expect(left, isEmpty,
          reason: '${store.debugLabel} must not survive sign-out');
    }
  });

  test('a failing store does not strand the rest', () async {
    final root = Directory.systemTemp.createTempSync('wipe_fail_test');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory dirFor(String subdir) => Directory('${root.path}/$subdir');

    for (final store in buildScreenOwnedOfflineStores()) {
      final d = dirFor(store.storeSubdir)..createSync(recursive: true);
      File('${d.path}/prior-user-row.json').writeAsStringSync('{}');
    }

    // The first store's init throws (unreadable path); the others must
    // still be wiped.
    final failingSubdir = buildScreenOwnedOfflineStores().first.storeSubdir;
    Directory failingDirFor(String subdir) => subdir == failingSubdir
        ? (throw const FileSystemException('boom'))
        : dirFor(subdir);

    await wipeScreenOwnedOfflineStores(dirFor: failingDirFor);

    for (final store in buildScreenOwnedOfflineStores().skip(1)) {
      final left = dirFor(store.storeSubdir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      expect(left, isEmpty,
          reason: '${store.debugLabel} must be wiped even when an earlier '
              'store failed');
    }
  });

  test('an atomic-write temp orphan does not survive sign-out', () async {
    // writeStringAtomic leaves `<name>.json.<n>.tmp` behind when the process
    // dies between its flush and its rename, and every listing in this layer
    // filters on `.json` — so the orphan was invisible to the store and
    // outlived the wipe still holding a full row (a LocalCrossingsStore one
    // carries a bib number and weigh-in fields).
    final root = Directory.systemTemp.createTempSync('wipe_tmp_test');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory dirFor(String subdir) => Directory('${root.path}/$subdir');

    for (final store in buildScreenOwnedOfflineStores()) {
      final d = dirFor(store.storeSubdir)..createSync(recursive: true);
      File('${d.path}/prior-user-row.json').writeAsStringSync('{}');
      File('${d.path}/prior-user-row.json.0.tmp')
          .writeAsStringSync('{"bib":"1234"}');
    }

    await wipeScreenOwnedOfflineStores(dirFor: dirFor);

    for (final store in buildScreenOwnedOfflineStores()) {
      expect(dirFor(store.storeSubdir).listSync().whereType<File>(), isEmpty,
          reason: 'nothing of ${store.debugLabel} may survive sign-out');
    }
  });

  test('the unfinished gym form goes, with a write still in flight', () async {
    final root = Directory.systemTemp.createTempSync('wipe_gym_form');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory dirFor(String subdir) => Directory('${root.path}/$subdir');
    final drafts = GymComposeDraftStore();
    await drafts.init(overrideDirectory: dirFor(GymComposeDraftStore.subdir));
    GymComposeDraft draft(String title) => GymComposeDraft(
          title: title,
          isPublic: false,
          exercises: const [],
          savedAt: DateTime.utc(2026, 12, 22),
        );
    await drafts.write(draft('Leg day'));

    final inFlight = drafts.write(draft('Leg day two'));
    await wipeScreenOwnedOfflineStores(dirFor: dirFor, gymDrafts: drafts);
    await inFlight;

    expect(dirFor(GymComposeDraftStore.subdir).listSync(), isEmpty);
  });

  test('the last map positions are forgotten, and nothing else', () async {
    SharedPreferences.setMockInitialValues({
      kLastBrowseFixKey: '{"lat":37.5}',
      kExploreViewKey: '37.5,-77.5,14',
      'theme_mode': 'dark',
    });
    expect(await wipeMapPositions(), isTrue);
    expect((await SharedPreferences.getInstance()).getKeys(), {'theme_mode'});
  });

  group('race plans and the ids sent to the watch', () {
    const sent = '["3f2b8c1e-5a47-4d0b-9c36-1e7a2b9d4f10"]';
    Map<String, Object> left() => {
          roadbookPlanPrefsKey('route-1'): '{"goal_s":14400,"start_min":420}',
          roadbookPlanPrefsKey('route-2'): '{"goal_s":3000}',
          WatchSentRoutes.prefsKey: sent,
          kLastBrowseFixKey: '{"lat":37.5}',
          'roadbook_plans_seen': true,
          'theme_mode': 'dark',
        };

    test('are forgotten, and nothing else', () async {
      SharedPreferences.setMockInitialValues(left());
      await wipeRouteLeftovers();
      expect(
        (await SharedPreferences.getInstance()).getKeys(),
        {kLastBrowseFixKey, 'roadbook_plans_seen', 'theme_mode'},
      );
      expect(await loadRoadbookPlan('route-1'), isNull);
      expect(await WatchSentRoutes.load(), isEmpty);
    });

    test('the plans failing leaves the watch ids going', () async {
      SharedPreferences.setMockInitialValues(left());
      await wipeRouteLeftovers(
        roadbookPlans: () async => throw StateError('disk'),
      );
      final keys = (await SharedPreferences.getInstance()).getKeys();
      expect(keys, isNot(contains(WatchSentRoutes.prefsKey)));
      expect(keys, contains(roadbookPlanPrefsKey('route-1')));
    });

    test('the watch ids failing leaves the plans gone, and does not throw',
        () async {
      SharedPreferences.setMockInitialValues(left());
      await wipeRouteLeftovers(
        watchSentRoutes: () async => throw StateError('disk'),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(WatchSentRoutes.prefsKey), sent);
      expect(
        prefs.getKeys().where((k) => k.startsWith('roadbook_plan.')),
        isEmpty,
      );
    });

    test('naming routes forgets only their plans', () async {
      SharedPreferences.setMockInitialValues(left());
      await forgetRoadbookPlans(routeIds: ['route-2', 'route-9']);
      final keys = (await SharedPreferences.getInstance()).getKeys();
      expect(keys, contains(roadbookPlanPrefsKey('route-1')));
      expect(keys, isNot(contains(roadbookPlanPrefsKey('route-2'))));
      expect(keys, contains(WatchSentRoutes.prefsKey));
    });
  });

  test('sign-out reaches the gym form, the map positions and the backup', () {
    final code = blankNonCode(File('lib/main.dart').readAsStringSync());
    final start = code.indexOf('event.event == AuthChangeEvent.signedOut');
    expect(start, greaterThan(0));
    final branch = code.substring(start, code.indexOf('onError:', start));
    expect(branch, contains('wipeScreenOwnedOfflineStores()'));
    expect(branch, contains('wipeMapPositions()'));
    expect(branch, contains('wipeRouteLeftovers()'));
    expect(
      branch.indexOf('AppleWatchRouteBridge().attach(routeStore)'),
      greaterThan(branch.indexOf('wipeRouteLeftovers()')),
      reason: 'the wipe drops the ids of every push begun before it '
          '(decisions § 3540)',
    );
    expect(branch, contains('FullBackupJob.instance.clear()'));
    expect(
      branch,
      contains('gymStore.clearForSignOut(departingUserId)'),
      reason: 'a plain clear loses the deletes waiting to be sent '
          '(decisions § 3684)',
    );
    expect(
      code,
      contains('GymComposeDraftStore.shared.currentUserIdProvider ='),
      reason: 'without it a form left open cannot tell its account has gone',
    );
  });

  group('a sign-out the app was closed in', () {
    late Directory root;
    late AccountErasureMarkers markers;

    File put(String path, {Duration ago = Duration.zero}) =>
        File('${root.path}/$path')
          ..createSync(recursive: true)
          ..setLastModifiedSync(DateTime.now().subtract(ago));

    setUp(() {
      root = Directory.systemTemp.createTempSync('sign_out_cut_');
      markers = AccountErasureMarkers(
        Directory('${root.path}/documents')..createSync(),
        temp: Directory('${root.path}/temp')..createSync(),
      );
      SharedPreferences.setMockInitialValues({
        kExploreViewKey: '37.5,-77.5,14',
        kRoutesFiltersKey: '{"search":"Elm Street"}',
        kRunsFiltersKey: '{}',
        'race_active_cache': '{}',
        'session_resume.a': '{}',
        'roadbook_plan.route-1': '{}',
        'theme_mode': 'dark',
      });
    });
    tearDown(() {
      PushTokenDebt.forgetForTest();
      root.deleteSync(recursive: true);
    });

    Future<List<String>> finish({String? signedIn, bool started = true}) async {
      final emptied = <String>[];
      await finishSignOut(
        markers: markers,
        clientStarted: started,
        signedIn: signedIn,
        settings: {
          'fails': (_) async => throw StateError('busy'),
          'settings': (userId) async => emptied.add(userId),
        },
      );
      return emptied;
    }

    test('is finished at the next start, once', () async {
      markers.noteSignOut('a');
      expect(await finish(), ['a']);
      final keys = (await SharedPreferences.getInstance()).getKeys();
      expect(keys.where((k) => !PushTokenDebt.isNote(k)), ['theme_mode']);
      expect(keys.where(PushTokenDebt.isNote), hasLength(1),
          reason: 'nobody told the push bridge, so its token is still owed');
      expect(await finish(), isEmpty);
    });

    test('does nothing when no sign-out was cut short', () async {
      expect(await finish(), isEmpty);
      expect((await SharedPreferences.getInstance()).getKeys(), hasLength(7));
    });

    test('a client that did not start is not a sign-out, and is asked again',
        () async {
      markers.noteSignOut('a');
      expect(await finish(started: false), isEmpty);
      expect(markers.signOutUnfinished?.userId, 'a');
    });

    test('with somebody signed in, their settings are left', () async {
      markers.noteSignOut('a');
      expect(await finish(signedIn: 'b'), isEmpty);
      final keys = (await SharedPreferences.getInstance()).getKeys();
      expect(keys.where((k) => !PushTokenDebt.isNote(k)),
          unorderedEquals(
              ['theme_mode', 'race_active_cache', 'roadbook_plan.route-1']));
      expect(keys.where(PushTokenDebt.isNote), hasLength(1));
      expect(markers.signOutUnfinished, isNull);
    });

    test('the sweep takes what was there and leaves what came after', () {
      final row = put('documents/gym/row.json', ago: const Duration(hours: 1));
      final partial =
          put('documents/runs/in_progress.json', ago: const Duration(hours: 1));
      final run = put('documents/runs/r1.json', ago: const Duration(hours: 1));
      markers.noteSignOut('a');
      final since = put('documents/gym/since.json')
        ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));

      markers.sweepDeviceWide(markers.signOutUnfinished!.at,
          importsToo: false);

      expect(row.existsSync(), isFalse);
      expect(partial.existsSync(), isTrue,
          reason: 'finishSignOut puts it away for its account');
      expect(run.existsSync(), isTrue, reason: 'runs carry their owner');
      expect(since.existsSync(), isTrue);
    });

    test('shared files go; an archive being imported and caches stay', () {
      const hour = Duration(hours: 1);
      final gone = [
        for (final name in [
          'run-1.gpx', 'run-1.fit', 'route-1.png', 'threkir-runs-2026-12-26.csv',
          'threkir-full-backup-2026-12-26.zip', 'share_plus/run-1.gpx', //
        ])
          put('temp/$name', ago: hour),
      ];
      final kept = [
        for (final name in ['export_123.zip', 'tiles/1.png', 'libCached.db'])
          put('temp/$name', ago: hour),
      ];
      expect(markers.sweepShared(DateTime.now()), isTrue);
      expect([for (final f in gone) f.existsSync()], everyElement(isFalse));
      expect([for (final f in kept) f.existsSync()], everyElement(isTrue));
    });

    test('main notes it first, clears it last, and finishes it at launch', () {
      final code = blankNonCode(File('lib/main.dart').readAsStringSync());
      final start = code.indexOf('event.event == AuthChangeEvent.signedOut');
      final branch = code.substring(start, code.indexOf('onError:', start));
      final noted = branch.indexOf('noteSignOut(');
      expect(noted, greaterThan(0));
      expect(noted, lessThan(branch.indexOf('.onSignedOut(')));
      expect(branch.indexOf('clearSignOut()'),
          greaterThan(branch.indexOf('Future.wait(wipes)')));
      for (final call in [
        'wipeListFilters()',
        'sweepShared(',
        'clearDeliveredNotifications()',
        'settleUnconfirmed()',
        'WatchWorkoutBridge().publish(null)',
      ]) {
        expect(branch, contains(call));
      }
      expect(code.indexOf('await finishSignOut('),
          lessThan(code.indexOf('await loadUnfinishedRecording(store)')));
    });
  });

  group('the in-progress recording snapshot', () {
    // A partial A left behind must not become B's run, and must not be lost to
    // A either (decisions § 3476).
    Run partial({String? owner, DateTime? savedAt}) => Run(
          id: 'partial-1',
          startedAt: DateTime.utc(2026, 5, 1, 6),
          duration: const Duration(minutes: 12),
          distanceMetres: 2400,
          source: RunSource.app,
          track: const [
            Waypoint(lat: 51.5007, lng: -0.1246),
            Waypoint(lat: 51.5010, lng: -0.1250),
          ],
          metadata: {
            'created_by_user_id': ?owner,
            'in_progress_saved_at': ?savedAt?.toIso8601String(),
          },
        );

    group('at a sign-out', () {
      late Directory dir;
      late LocalRunStore store;
      String? user;

      setUp(() async {
        dir = Directory.systemTemp.createTempSync('in_progress_keep');
        user = null;
        store = LocalRunStore()..currentUserIdProvider = () => user;
        await store.init(overrideDirectory: dir);
      });
      tearDown(() => dir.deleteSync(recursive: true));

      Future<void> expectKeptFor(String owner) async {
        expect(File('${dir.path}/in_progress.json').existsSync(), isFalse);
        user = 'someone-else';
        expect(store.runs, isEmpty);
        expect(store.unsyncedRuns, isEmpty);
        user = owner;
        final kept = store.unsyncedRuns.single;
        expect(kept.track, hasLength(2));
        expect(kept.distanceMetres, 2400);
        expect(kept.metadata, isNot(contains('in_progress_saved_at')));
      }

      test('it is kept for the account that started it', () async {
        await store.saveInProgress(partial(owner: 'a'));
        await keepInProgressRecording(store, departing: 'b');
        await expectKeptFor('a');
      });

      test('one that names nobody goes to who is leaving', () async {
        await store.saveInProgress(partial());
        await keepInProgressRecording(store, departing: 'a');
        await expectKeptFor('a');
      });

      test('with nobody to name, it is left where it is', () async {
        await store.saveInProgress(partial());
        await keepInProgressRecording(store, departing: null);
        expect(await store.loadInProgress(), isNotNull);
      });

      test('a run being recorded now is left alone', () async {
        await store.saveInProgress(partial(owner: 'a'));
        await keepInProgressRecording(store, departing: 'a', recording: true);
        expect(await store.loadInProgress(), isNotNull);
        user = 'a';
        expect(store.runs, isEmpty);
      });

      test('a torn-down screen\'s hand-off is kept too', () async {
        orphanedRecording.value = partial(owner: 'a');
        await keepInProgressRecording(store, departing: 'a');
        expect(orphanedRecording.value, isNull);
        await expectKeptFor('a');
      });

      test('a fuller saved copy is not written over', () async {
        final whole = Run(
          id: 'partial-1',
          startedAt: DateTime.utc(2026, 5, 1, 6),
          duration: const Duration(minutes: 13),
          distanceMetres: 2600,
          source: RunSource.app,
          track: const [],
        );
        await store.saveRecording(whole, owner: 'a');
        await store.saveInProgress(partial(owner: 'a'));
        await keepInProgressRecording(store, departing: 'a');
        user = 'a';
        expect(store.runs.single.distanceMetres, 2600);
      });

      test('cut short, the next start does it, and leaves one begun since',
          () async {
        SharedPreferences.setMockInitialValues({});
        final docs = Directory('${dir.path}/documents')..createSync();
        final markers = AccountErasureMarkers(docs)..noteSignOut('a');
        Future<void> finish() => finishSignOut(
              markers: markers,
              clientStarted: true,
              signedIn: null,
              settings: const {},
              runStore: store,
            );
        await store.saveInProgress(partial(
            savedAt: DateTime.now().add(const Duration(minutes: 5))));
        await finish();
        expect(await store.loadInProgress(), isNotNull);

        await store.clearInProgress();
        markers.noteSignOut('a');
        await store.saveInProgress(partial(
            savedAt: DateTime.now().subtract(const Duration(minutes: 5))));
        await finish();
        await expectKeptFor('a');
      });
    });

    test('does not survive its account being deleted', () async {
      final dir = Directory.systemTemp.createTempSync('in_progress_wipe');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = LocalRunStore();
      await store.init(overrideDirectory: dir);
      await store.saveInProgress(partial());
      expect(File('${dir.path}/in_progress.json').existsSync(), isTrue,
          reason: 'the precondition this test exists for must hold');

      await wipeInProgressRecording(store);

      expect(File('${dir.path}/in_progress.json').existsSync(), isFalse,
          reason: "a stranger's GPS trace must not be left for the next "
              'account to adopt');
      expect(await store.loadInProgress(), isNull);
    });

    test("drops a torn-down run screen's hand-off with the file", () async {
      // The hand-off carries the same GPS trace by another route: left set,
      // the next account's run screen would offer to resume it as its own.
      final store = LocalRunStore();
      orphanedRecording.value = Run(
        id: 'orphan-1',
        startedAt: DateTime(2026, 4, 10, 9),
        duration: const Duration(minutes: 5),
        distanceMetres: 800,
        source: RunSource.app,
      );

      await wipeInProgressRecording(store);

      expect(orphanedRecording.value, isNull);
    });

    test('is idempotent when there is nothing to wipe', () async {
      final dir = Directory.systemTemp.createTempSync('in_progress_wipe_none');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = LocalRunStore();
      await store.init(overrideDirectory: dir);

      await expectLater(wipeInProgressRecording(store), completes);
    });

    test('a failure is isolated, like every other store wipe', () async {
      // One erasure step throwing must not strand the rest.
      final store = LocalRunStore();
      await expectLater(wipeInProgressRecording(store), completes);
    });

    test('sign-out actually calls it', () async {
      // The behaviour above is worth nothing if the auth listener does not
      // reach it. main.dart's signedOut branch is not mountable from a test,
      // so this reads it.
      final main = File('lib/main.dart').readAsStringSync();
      final code = blankNonCode(main);
      final at = code.indexOf('AuthChangeEvent.signedOut');
      expect(at, greaterThan(0),
          reason: 'the signedOut branch has moved — retarget this guard');
      expect(code.substring(at).contains('keepInProgressRecording('), isTrue,
          reason: 'left alone, an unfinished run is offered to the next '
              'account');
    });
  });


  group('an answer from before a sign-out', () {
    for (final store in <OfflineSyncStore>[
      ...buildScreenOwnedOfflineStores(),
      LocalGearStore(),
      LocalFoodStore(),
    ]) {
      test('is not taken by ${store.debugLabel}', () async {
        final dir = Directory.systemTemp.createTempSync('wipe_answer_test');
        addTearDown(() => dir.deleteSync(recursive: true));
        await store.init(overrideDirectory: dir);
        final answer = Completer<int>();
        var taken = 0;
        final refresh =
            store.refreshWith(() => answer.future, (n) async => taken = n);
        await store.clear();
        answer.complete(1);
        expect(await refresh, isNull);
        expect(taken, 0);

        expect(await store.refreshWith(() async => 2, (n) async => taken = n),
            2);
        expect(taken, 2);
      });
    }

    test('cannot reach a store past refreshWith', () {
      final fills = RegExp(r'\.(replaceFromServer|upsertFromServer)\b');
      final offenders = <String>[];
      var found = 0;
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final code = f
            .readAsLinesSync()
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        final calls = fills.allMatches(code).length;
        if (calls == 0) continue;
        found++;
        if ('.refreshWith('.allMatches(code).length < calls) {
          offenders.add(f.path);
        }
      }
      expect(found, greaterThanOrEqualTo(6));
      expect(offenders, isEmpty,
          reason: 'read inside refreshWith (or the gym store\'s '
              'refreshFromServer), or a sign-out while the request is out '
              'leaves the departed account\'s rows for the next one');
    });
  });
}
