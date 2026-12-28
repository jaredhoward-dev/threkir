import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/background_sync.dart';
import '../lib/foreign_row_cleanup.dart';
import '../lib/imported_run_id.dart' show ImportAccountChanged;
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/offline_tile_pack.dart';
import '../lib/preferences.dart';
import '../lib/server_route_reconcile.dart';
import '../lib/sync_service.dart';

const _me = 'me';
const _clubMate = 'club-mate';
const _athlete = 'athlete';

/// The server as the reconcile sees it: what the caller owns, what they
/// bookmarked, and who holds each row RLS lets them read.
class _ServerApi extends ApiClient {
  String? session = _me;
  Set<String> ownedRuns = {};
  Set<String> ownedRoutes = {};
  Set<String> savedRoutes = {};
  Map<String, String> runOwners = {};
  Map<String, String> routeOwners = {};
  bool failOwnedRead = false;
  int ownedReads = 0;
  final List<String> pushedRoutes = [];

  @override
  String? get userId => session;

  @override
  Future<Set<String>> fetchOwnedRunIds() async {
    ownedReads++;
    if (failOwnedRead) throw Exception('network down');
    return ownedRuns;
  }

  @override
  Future<Set<String>> fetchOwnedRouteIds() async {
    ownedReads++;
    if (failOwnedRead) throw Exception('network down');
    await duringRouteRead?.call();
    return ownedRoutes;
  }

  @override
  Future<Set<String>> fetchSavedRouteIds() async => savedRoutes;

  @override
  Future<Map<String, String>> fetchRunOwners(Iterable<String> ids) async => {
        for (final id in ids)
          if (runOwners.containsKey(id)) id: runOwners[id]!,
      };

  int routeReads = 0;
  Set<String> failingRoutes = {};

  @override
  Future<({Route? route, String? ownerId})> fetchRouteById(
      String routeId) async {
    routeReads++;
    if (failingRoutes.contains(routeId)) throw Exception('500');
    final owner = routeOwners[routeId];
    return owner == null
        ? (route: null, ownerId: null)
        : (route: _route(routeId, userId: owner), ownerId: owner);
  }

  /// Run while the owned routes are being read.
  Future<void> Function()? duringRouteRead;

  @override
  Future<void> saveRoute(Route route) async {
    final owner = routeOwners[route.id];
    if (owner != null && owner != _me) throw RouteIdTakenException(route.id);
    pushedRoutes.add(route.id);
  }
}

Run _run(String id) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 4, 10, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      track: const [],
      source: RunSource.app,
    );

Route _route(String id, {String userId = _me, DateTime? createdAt}) => Route(
      id: id,
      userId: userId,
      name: 'Loop $id',
      createdAt: createdAt,
      waypoints: const [
        Waypoint(lat: 47.37, lng: 8.54),
        Waypoint(lat: 47.371, lng: 8.541),
      ],
      distanceMetres: 5000,
      isPublic: false,
      isStarred: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('foreignRowIds', () {
    test('drops a synced row the owned set lacks, and keeps an owned one', () {
      expect(
        foreignRowIds(
            userId: _me, syncedIds: {'mine', 'club'}, ownedIds: {'mine'}),
        {'club'},
      );
    });

    test('keeps a foreign row the caller bookmarked or pinned', () {
      expect(
        foreignRowIds(
          userId: _me,
          syncedIds: {'bookmarked'},
          ownedIds: const {},
          keepIds: {'bookmarked'},
        ),
        isEmpty,
      );
    });

    test('a failed owned read, or no account, plans nothing', () {
      expect(
          foreignRowIds(userId: _me, syncedIds: {'a'}, ownedIds: null), isEmpty);
      expect(foreignRowIds(userId: '', syncedIds: {'a'}, ownedIds: const {}),
          isEmpty);
    });
  });

  group('ForeignRowCleanup', () {
    late Directory runDir;
    late Directory routeDir;
    late LocalRunStore runs;
    late LocalRouteStore routes;
    late Preferences prefs;
    late _ServerApi api;

    setUp(() async {
      runDir = Directory.systemTemp.createTempSync('foreign_rows_runs_');
      routeDir = Directory.systemTemp.createTempSync('foreign_rows_routes_');
      SharedPreferences.setMockInitialValues({});
      prefs = Preferences();
      await prefs.init();
      api = _ServerApi();
      runs = LocalRunStore()..currentUserIdProvider = () => api.userId;
      await runs.init(overrideDirectory: runDir);
      routes = LocalRouteStore()..currentUserIdProvider = () => api.userId;
      await routes.init(overrideDirectory: routeDir);
    });

    tearDown(() {
      for (final d in [runDir, routeDir]) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
    });

    ForeignRowCleanup cleanup() =>
        ForeignRowCleanup(preferences: prefs, runStore: runs, routeStore: routes);

    Future<void> seedPreFixDevice() async {
      // What an older build's readers left behind: owned and foreign rows
      // pulled side by side, all marked synced.
      await runs.saveManyFromRemote([_run('my-run'), _run('athlete-run')]);
      await runs.save(_run('offline-run'));
      await routes.saveBatch([
        _route('my-route'),
        _route('club-route', userId: _clubMate),
        _route('pinned-club-route', userId: _clubMate),
        _route('bookmarked-route', userId: _clubMate),
      ]);
      await routes.pinOffline('pinned-club-route');
      await routes.save(_route('built-offline'));
      api
        ..ownedRuns = {'my-run'}
        ..runOwners = {'my-run': _me, 'athlete-run': _athlete}
        ..ownedRoutes = {'my-route'}
        ..savedRoutes = {'bookmarked-route'}
        ..routeOwners = {
          'my-route': _me,
          'club-route': _clubMate,
          'pinned-club-route': _clubMate,
          'bookmarked-route': _clubMate,
        };
    }

    test('drops foreign synced rows and keeps owned, kept and unsynced ones',
        () async {
      await seedPreFixDevice();

      expect(await cleanup().runOnce(api), isTrue);

      expect(runs.summaries.map((s) => s.id).toSet(),
          {'my-run', 'offline-run'});
      expect(runs.unsyncedRuns.map((r) => r.id), ['offline-run']);
      expect(routes.routes.map((r) => r.id).toSet(), {
        'my-route',
        'pinned-club-route',
        'bookmarked-route',
        'built-offline',
      });
      expect(routes.unsyncedRoutes.map((r) => r.id), ['built-offline']);
      expect(prefs.foreignRowCleanupDone(_me), isTrue);

      // The deletes are durable, not just in memory.
      final reloaded = LocalRouteStore();
      await reloaded.init(overrideDirectory: routeDir);
      expect(reloaded.routes.map((r) => r.id), isNot(contains('club-route')));
    });

    test('an unsent route the server lists under another owner stays, and is '
        'sent under an id of its own', () async {
      await routes.save(_route('unsent', userId: _clubMate));
      await routes.save(_route('mine-offline'));
      api.routeOwners = {'unsent': _clubMate};
      final sync = SyncService(
        apiClient: api,
        runStore: runs,
        routeStore: routes,
        foreignRowCleanup: cleanup(),
      )..tilePacks = OfflineTilePackStore(root: () async => routeDir);

      await sync.debugTrySync('manual');

      expect(prefs.foreignRowCleanupDone(_me), isTrue);
      final own = restoredCopyId(_me, 'unsent');
      expect(routes.routes.map((r) => r.id).toSet(), {own, 'mine-offline'});
      expect(routes.isSynced(own), isTrue);
      expect(api.pushedRoutes.toSet(), {own, 'mine-offline'});
      expect(sync.debugBackoffState().failures, 0);

      final reloaded = LocalRouteStore();
      await reloaded.init(overrideDirectory: routeDir);
      expect(
          reloaded.routes.map((r) => r.id).toSet(), {own, 'mine-offline'});
    });

    test('a background wake keeps it too', () async {
      await routes.save(_route('unsent', userId: _clubMate));
      api.routeOwners = {'unsent': _clubMate};
      await runBackgroundSyncCycle(api, runs, routes,
          foreignRowCleanup: cleanup());
      expect(routes.routes.map((r) => r.id), ['unsent']);
      expect(prefs.foreignRowCleanupDone(_me), isTrue);
    });

    test('a foreign route with an edit waiting stays', () async {
      await routes.saveBatch([_route('club-route', userId: _clubMate)]);
      await routes.editRoute('club-route', isStarred: true, pushed: false);
      expect(routes.hasPendingEdit('club-route'), isTrue);
      expect(await cleanup().runOnce(api), isTrue);
      expect(routes.routes.map((r) => r.id), ['club-route']);
    });

    group('when the list of synced routes cannot be read (decisions § 3438)',
        () {
      File list() => File('${routeDir.path}/synced_route_ids.json');

      Future<void> relaunch() async {
        routes = LocalRouteStore()..currentUserIdProvider = () => api.userId;
        await routes.init(overrideDirectory: routeDir);
      }

      test('an unsent route under another owner is queued, at once', () async {
        await routes.save(_route('unsent', userId: _clubMate));
        list().writeAsStringSync('{');
        await relaunch();
        expect(await cleanup().runOnce(api), isTrue);
        expect(routes.routes.map((r) => r.id), contains('unsent'));
        expect(routes.unsyncedRoutes.map((r) => r.id), ['unsent'],
            reason: 'saved here and still naming its old owner: never sent');
      });

      Future<void> presumeAll() async {
        list().writeAsStringSync('{');
        await relaunch();
        await routes.saveBatch([_route('my-route')]);
        api.ownedRoutes = {'my-route'};
        await relaunch();
      }

      Set<String> shown() => {for (final r in routes.routes) r.id};

      test('a pulled one the server is seen to hold is judged as any other: '
          'kept only if bookmarked, pinned or edited', () async {
        await routes.saveBatch([
          for (final id in ['club', 'saved', 'pinned', 'edited'])
            _route(id, userId: _clubMate),
        ]);
        await routes.pinOffline('pinned');
        await routes.editRoute('edited', isStarred: true, pushed: false);
        await presumeAll();
        api
          ..savedRoutes = {'saved'}
          ..routeOwners = {
            for (final id in ['club', 'saved', 'pinned', 'edited'])
              id: _clubMate,
          };
        expect(await cleanup().runOnce(api), isTrue);
        const kept = {'my-route', 'saved', 'pinned', 'edited'};
        expect(shown(), kept);
        await relaunch();
        expect(shown(), kept);
        expect(File('${routeDir.path}/club.json').existsSync(), isFalse);
        expect(routes.presumedForeignIds, isEmpty);
        expect(routes.unsyncedRoutes, isEmpty);
      });

      test("another account's route kept offline here is not copied to this one",
          () async {
        api.session = _clubMate;
        await routes.save(_route('theirs', userId: _clubMate));
        await routes.markRouteSynced('theirs');
        api.session = _me;
        await routes.keepOffline(_route('theirs', userId: _clubMate));
        await presumeAll();
        api.routeOwners = {'theirs': _clubMate};
        expect(await cleanup().runOnce(api), isTrue);
        expect(routes.unsyncedRoutes, isEmpty);
        expect(shown(), contains('theirs'));
      });

      test('one they saved here and this account pulled is not sent once it is '
          'gone from the server', () async {
        api.session = _clubMate;
        await routes.save(_route('theirs', userId: _clubMate));
        await routes.markRouteSynced('theirs');
        api.session = _me;
        await routes.saveBatch([
          _route('theirs', userId: _clubMate, createdAt: DateTime.utc(2026)),
        ]);
        await presumeAll();
        expect(routes.presumedForeignIds, {'theirs'});
        expect(await cleanup().runOnce(api), isFalse);
        expect(routes.unsyncedRoutes, isEmpty);
      });

      test('one whose id the server has under a third person stays', () async {
        await routes.save(_route('restored', userId: _clubMate));
        File('${routeDir.path}/route_visibility_known.json')
            .writeAsStringSync('{');
        await presumeAll();
        api.routeOwners = {'restored': 'user-c'};
        expect(await cleanup().runOnce(api), isFalse);
        expect(File('${routeDir.path}/restored.json').existsSync(), isTrue);
        expect(routes.unsyncedRoutes, isEmpty);
      });

      test('it is settled at once, though nothing else writes the list',
          () async {
        await routes.saveBatch([_route('club', userId: _clubMate)]);
        list().writeAsStringSync('{');
        await relaunch();
        api.savedRoutes = {'club'};
        expect(await cleanup().runOnce(api), isTrue);
        expect(shown(), {'club'});
        await relaunch();
        expect(shown(), {'club'});
      });

      test('one read that fails does not hold back the others', () async {
        await routes.saveBatch([
          for (final id in ['broken', 'club', 'saved'])
            _route(id, userId: _clubMate),
        ]);
        await presumeAll();
        api
          ..savedRoutes = {'saved'}
          ..failingRoutes = {'broken'}
          ..routeOwners = {'club': _clubMate};
        expect(await cleanup().runOnce(api), isFalse);
        expect(shown(), {'my-route', 'saved'});
        expect(routes.presumedForeignIds, {'broken'});
        expect(routes.unplacedRoutes, isEmpty,
            reason: 'an unread answer is not an answer');
      });

      test('the list is not written while what was presumed cannot be noted',
          () async {
        await routes.save(_route('unsent', userId: _clubMate));
        final note =
            Directory('${routeDir.path}/presumed_synced_route_ids.json')
              ..createSync();
        list().writeAsStringSync('{');
        await relaunch();
        await routes.saveBatch([_route('my-route')]);
        expect(list().readAsStringSync(), '{');
        note.deleteSync();
        await relaunch();
        expect(routes.syncedOnlyPresumed('unsent'), isTrue);
      });

      test('one the server does not show stays, unseen, and is asked again',
          () async {
        await routes.saveBatch([_route('club', userId: _clubMate)]);
        await routes.editRoute('club', isStarred: true, pushed: false);
        await presumeAll();
        for (var i = 0; i < 2; i++) {
          expect(await cleanup().runOnce(api), isFalse);
          expect(prefs.foreignRowCleanupDone(_me), isFalse);
          expect(shown(), {'my-route'});
          expect(routes.pendingEdits, isEmpty);
          expect(await routes.editRoute('club', isStarred: false, pushed: false),
              isNull);
          await relaunch();
        }
        expect(File('${routeDir.path}/club.json').existsSync(), isTrue);

        api.routeOwners = {'club': _clubMate};
        expect(await cleanup().runOnce(api), isTrue);
        expect(shown(), {'my-route', 'club'}, reason: 'its edit still waits');
      });

      test('a list lost after the cleanup is settled too', () async {
        await prefs.markForeignRowCleanupDone(_me);
        await routes.saveBatch([_route('club', userId: _clubMate)]);
        await presumeAll();
        await routes.saveBatch([_route('late', userId: _clubMate)]);
        api.routeOwners = {'club': _clubMate, 'late': _clubMate};
        expect(await cleanup().runOnce(api), isTrue);
        expect(shown(), {'my-route', 'late', 'club'});
        final reads = api.ownedReads;
        expect(await cleanup().runOnce(api), isTrue);
        expect(api.ownedReads, reads);
      });

      List<String> unplaced() => [for (final r in routes.unplacedRoutes) r.id];

      /// What an older build left: no word of who a route was saved for.
      void forgetOwners() =>
          File('${routeDir.path}/route_owner_tags.json').writeAsStringSync('{}');

      Future<void> buildSignedOut(String id) async {
        api.session = null;
        await routes.save(_route(id, userId: ''));
        api.session = _me;
      }

      test('one built signed out is asked about, and goes up once kept',
          () async {
        await buildSignedOut('built');
        await presumeAll();
        final sync = SyncService(
          apiClient: api,
          runStore: runs,
          routeStore: routes,
          foreignRowCleanup: cleanup(),
        )..tilePacks = OfflineTilePackStore(root: () async => routeDir);
        expect(unplaced(), isEmpty, reason: 'the server was not asked yet');
        await sync.debugTrySync('manual');
        expect(unplaced(), ['built']);
        expect(api.pushedRoutes, isEmpty);

        expect(await routes.keepUnplaced('built', askedBy: _me), isTrue);
        expect(unplaced(), isEmpty);
        await relaunch();
        final kept = routes.unsyncedRoutes.single;
        expect((kept.id, kept.userId, kept.isPublic), ('built', _me, false));
        expect(routes.ownerTag('built'), _me);
      });

      test('a kept one is sent by the next sync', () async {
        await buildSignedOut('built');
        await presumeAll();
        final sync = SyncService(
          apiClient: api,
          runStore: runs,
          routeStore: routes,
          foreignRowCleanup: cleanup(),
        )..tilePacks = OfflineTilePackStore(root: () async => routeDir);
        await sync.debugTrySync('manual');
        await routes.keepUnplaced('built', askedBy: _me);
        await sync.debugTrySync('manual');
        expect(api.pushedRoutes, ['built']);
      });

      test('one built signed out that the server has is not asked about',
          () async {
        await buildSignedOut('built');
        await presumeAll();
        api.ownedRoutes = {'my-route', 'built'};
        expect(await cleanup().runOnce(api), isTrue);
        expect(unplaced(), isEmpty);
        expect(routes.syncedOnlyPresumed('built'), isFalse);
      });

      test('one built signed out is asked about after the cleanup was done',
          () async {
        await prefs.markForeignRowCleanupDone(_me);
        await buildSignedOut('built');
        await presumeAll();
        expect(await cleanup().runOnce(api), isTrue);
        expect(unplaced(), ['built']);
        await relaunch();
        expect(await cleanup().runOnce(api), isTrue);
        expect(unplaced(), ['built'], reason: 'still unanswered');
      });

      test('one that may be another person\'s can only be left for them',
          () async {
        await routes.saveBatch([_route('theirs', userId: _clubMate)]);
        forgetOwners();
        await presumeAll();
        expect(await cleanup().runOnce(api), isFalse);
        expect(unplaced(), ['theirs']);
        expect(routes.mayBeAnothers(routes.unplacedRoutes.single), isTrue);

        expect(await routes.keepUnplaced('theirs', askedBy: _me), isFalse);
        expect(await routes.removeUnplaced('theirs', askedBy: _me), isFalse);
        expect(await routes.leaveUnplaced('theirs', askedBy: _me), isTrue);
        expect(unplaced(), isEmpty);
        expect(shown(), {'my-route'});
        expect(File('${routeDir.path}/theirs.json').existsSync(), isTrue);

        await relaunch();
        expect(await cleanup().runOnce(api), isTrue);
        api.session = _clubMate;
        expect(shown(), contains('theirs'));
      });

      test('one held for this account can be kept or removed', () async {
        await routes.saveBatch([
          for (final id in ['keep', 'remove']) _route(id, userId: _clubMate),
        ]);
        await presumeAll();
        expect(await cleanup().runOnce(api), isFalse);
        expect(unplaced(), unorderedEquals(['keep', 'remove']));
        expect(await routes.keepUnplaced('keep', askedBy: _me), isTrue);
        expect(await routes.removeUnplaced('remove', askedBy: _me), isTrue);
        await relaunch();
        expect(shown(), {'my-route', 'keep'});
        expect(routes.unsyncedRoutes.single.userId, _me);
        expect(File('${routeDir.path}/remove.json').existsSync(), isFalse);
      });

      test('an answer given for another account does nothing', () async {
        await buildSignedOut('built');
        await presumeAll();
        await cleanup().runOnce(api);
        api.session = _clubMate;
        expect(unplaced(), isEmpty, reason: 'nobody asked for this account');
        for (final answer in [
          routes.keepUnplaced,
          routes.removeUnplaced,
          routes.leaveUnplaced,
        ]) {
          await expectLater(answer('built', askedBy: _me),
              throwsA(isA<ImportAccountChanged>()));
        }
        api.session = _me;
        expect(unplaced(), ['built']);
      });

      test('a session that changes while they are asked about changes nothing',
          () async {
        await routes.saveBatch([_route('club', userId: _clubMate)]);
        await presumeAll();
        api
          ..routeOwners = {'club': _clubMate}
          ..duringRouteRead = () async => api.session = 'user-b';
        expect(await cleanup().runOnce(api), isFalse);
        api.session = _me;
        expect(routes.presumedForeignIds, {'club'});
      });

      test('a list that can be read again is believed', () async {
        await routes.saveBatch([_route('club-route', userId: _clubMate)]);
        await routes.save(_route('unsent', userId: _clubMate));
        final good = list().readAsStringSync();
        list().writeAsStringSync('{');
        await relaunch();
        list().writeAsStringSync(good);
        await routes.saveBatch([_route('my-route')]);
        expect(routes.unsyncedRoutes.map((r) => r.id), ['unsent']);

        await relaunch();
        api.ownedRoutes = {'my-route'};
        expect(await cleanup().runOnce(api), isTrue);
        expect(routes.routes.map((r) => r.id).toSet(), {'my-route', 'unsent'});
      });
    });

    test('a route edited or pinned while the server is read stays', () async {
      await routes.saveBatch([
        _route('edited', userId: _clubMate),
        _route('pinned', userId: _clubMate),
        _route('left', userId: _clubMate),
      ]);
      api.duringRouteRead = () async {
        await routes.editRoute('edited', isStarred: true, pushed: false);
        await routes.pinOffline('pinned');
      };
      expect(await cleanup().runOnce(api), isTrue);
      expect(routes.routes.map((r) => r.id).toSet(), {'edited', 'pinned'});
    });

    test('a route deleted on the server stays while its markers wait',
        () async {
      await routes.saveImported(_route('ridge'), const [
        PendingRouteMarker(
            id: 'm1', kind: 'water', label: 'Spring', lat: 47.37, lng: 8.54),
      ], readFor: null);
      await routes.markRouteSynced('ridge');

      await reconcileServerRoutes(api, routes);
      expect(routes.routes.map((r) => r.id), ['ridge']);

      await routes.settleMarkers('ridge');
      await reconcileServerRoutes(api, routes);
      expect(routes.routes, isEmpty);
    });

    test('a failed read deletes nothing and is not marked done', () async {
      await seedPreFixDevice();
      api.failOwnedRead = true;

      expect(await cleanup().runOnce(api), isFalse);

      expect(runs.summaries, hasLength(3));
      expect(routes.routes, hasLength(5));
      expect(prefs.foreignRowCleanupDone(_me), isFalse);
    });

    test('a failure retries on the next launch, not on every sync', () async {
      await seedPreFixDevice();
      api.failOwnedRead = true;
      final thisLaunch = cleanup();
      await thisLaunch.runOnce(api);
      final readsAfterFirst = api.ownedReads;

      expect(await thisLaunch.runOnce(api), isFalse);
      expect(api.ownedReads, readsAfterFirst);

      api.failOwnedRead = false;
      expect(await cleanup().runOnce(api), isTrue);
      expect(routes.routes.map((r) => r.id), isNot(contains('club-route')));
    });

    test('the marker stops a second run for the same account', () async {
      await seedPreFixDevice();
      await cleanup().runOnce(api);
      final reads = api.ownedReads;
      // A club route that arrives after the reconcile is not its business.
      await routes.saveBatch([_route('late-club-route', userId: _clubMate)]);

      expect(await cleanup().runOnce(api), isTrue);

      expect(api.ownedReads, reads);
      expect(routes.routes.map((r) => r.id), contains('late-club-route'));
    });

    test('the marker is per account', () async {
      await prefs.markForeignRowCleanupDone('someone-else');
      expect(prefs.foreignRowCleanupDone(_me), isFalse);
      await cleanup().runOnce(api);
      expect(prefs.foreignRowCleanupDone(_me), isTrue);
    });

    test('signed out, it reads nothing and marks nothing', () async {
      await seedPreFixDevice();
      api.session = null;

      expect(await cleanup().runOnce(api), isFalse);

      expect(api.ownedReads, 0);
      expect(prefs.foreignRowCleanupDone(_me), isFalse);
      // Signed out, the stores hide the account's tagged rows; sign back in
      // to see that none of them went.
      api.session = _me;
      expect(runs.summaries, hasLength(3));
      expect(routes.routes, hasLength(5));
    });
  });
}
