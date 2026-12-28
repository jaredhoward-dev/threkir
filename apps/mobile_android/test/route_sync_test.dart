import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/background_sync.dart';
import '../lib/legacy_route_id.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/offline_tile_pack.dart';
import '../lib/screens/roadbook_screen.dart';
import '../lib/server_route_reconcile.dart';
import '../lib/sync_service.dart';
import '../lib/watch_ingest_queue.dart';
import '../lib/watch_sent_routes.dart';

const _me = 'user-a';
const _legacy = '1760000000123';
const _watched = 'a1b2c3d4-0000-4000-8000-00000000000a';

class _Docs extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Docs(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// The server as a sync cycle sees it: a `routes` table, a `runs` table whose
/// `route_id` is a foreign key onto it, and the caller's session.
class _Server extends ApiClient {
  String? session = _me;
  final Map<String, Route> routes = {};
  final Map<String, String> routeOwner = {};
  final Map<String, Run> runs = {};
  final Set<String> refusedRoutes = {};
  bool failOwnedRead = false;
  Future<void> Function()? duringOwnedRead;
  Completer<void>? holdRoutePush;
  String? loseAnswerFor;

  /// The ids of the markers each route was given.
  final Map<String, List<String>> markers = {};

  /// Every write, in the order it arrived.
  final List<String> log = [];

  void addRoute(Route route, {String owner = _me}) {
    routes[route.id] = route;
    routeOwner[route.id] = owner;
  }

  @override
  String? get userId => session;

  @override
  Future<void> saveRoute(Route route) async {
    log.add('insert route ${route.id}');
    await holdRoutePush?.future;
    if (refusedRoutes.contains(route.id)) throw Exception('refused');
    if (routes.containsKey(route.id)) {
      if (routeOwner[route.id] == session) {
        throw RouteAlreadySavedException(route.id);
      }
      throw RouteIdTakenException(route.id);
    }
    addRoute(route, owner: session!);
    if (loseAnswerFor == route.id) {
      loseAnswerFor = null;
      throw const SocketException('connection closed');
    }
  }

  @override
  Future<void> deleteRoute(String routeId) async {
    log.add('delete route $routeId');
    if (!routes.containsKey(routeId)) return;
    if (routeOwner[routeId] != session && !clubRoutes.contains(routeId)) {
      throw RouteDeleteRefusedException(routeId);
    }
    routes.remove(routeId);
    routeOwner.remove(routeId);
  }

  /// Another member's routes in a club the caller runs, which "club admins
  /// delete club routes" lets them delete.
  final Set<String> clubRoutes = {};

  @override
  Future<bool> deleteOwnRoute(String routeId) async {
    log.add('delete own route $routeId');
    if (routeOwner[routeId] != session) return false;
    routes.remove(routeId);
    routeOwner.remove(routeId);
    return true;
  }

  Future<void> Function()? duringRunSave;
  bool failRunLink = false;

  @override
  Future<void> saveRun(Run run,
      {bool? isPublic, bool followersOnly = false}) async {
    await saveRunsBatch([run]);
    await duringRunSave?.call();
  }

  @override
  Future<void> linkRunToLandedRoute(String runId, String routeId) async {
    log.add('link run $runId $routeId');
    if (failRunLink) throw const SocketException('offline');
    final run = runs[runId];
    if (run == null || run.routeId != null) return;
    if (!routes.containsKey(routeId)) {
      throw const PostgrestException(
        code: '23503',
        message: 'violates foreign key constraint "runs_route_id_fkey"',
      );
    }
    _land(run, routeId);
  }

  @override
  Future<void> addRouteMarkers(
    String routeId,
    List<
            ({
              String id,
              String kind,
              String label,
              double lat,
              double lng,
              Map<String, dynamic> meta
            })>
        added,
  ) async {
    markers.putIfAbsent(routeId, () => []).addAll(added.map((m) => m.id));
  }

  bool failRouteRead = false;

  @override
  Future<({Route? route, String? ownerId})> fetchRouteById(
      String routeId) async {
    if (failRouteRead) throw Exception('network down');
    return (route: routes[routeId], ownerId: routeOwner[routeId]);
  }

  @override
  Future<bool> updateRouteFields(Route route, Set<String> fields) async {
    log.add('update route ${route.id} ${(fields.toList()..sort()).join(',')}');
    if (routeOwner[route.id] != session) return false;
    routes[route.id] = routes[route.id]!.copyWith(
      name: fields.contains('name') ? route.name : null,
      waypoints: fields.contains('waypoints') ? route.waypoints : null,
      description: fields.contains('description') ? route.description : null,
      isPublic: fields.contains('is_public') ? route.isPublic : null,
      isStarred: fields.contains('is_starred') ? route.isStarred : null,
      tags: fields.contains('tags') ? route.tags : null,
    );
    return true;
  }

  @override
  Future<Set<String>> fetchOwnedRouteIds() async {
    if (failOwnedRead) throw Exception('network down');
    final ids = {
      for (final e in routeOwner.entries)
        if (e.value == session) e.key,
    };
    await duringOwnedRead?.call();
    return ids;
  }

  Run _land(Run run, String? routeId) => runs[run.id] = Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        routeId: routeId,
        source: run.source,
        metadata: {
          ...?run.metadata,
          MetadataKeys.serverUpdatedAt: 'v${log.length}',
        },
      );

  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async {
    for (final run in runs) {
      log.add('upsert run ${run.id}');
      final route = run.routeId;
      final dead = route != null &&
          (!routes.containsKey(route) ||
              (ApiClient.runRouteLinkWaits?.call(route) ?? false));
      _land(run, dead ? null : run.routeId);
      if (dead) ApiClient.onRunRouteLinkDropped?.call(run.id, run.routeId!);
    }
    return const RunPushOutcome();
  }

  @override
  Future<List<Run>> getRunsByIds(Iterable<String> ids) async =>
      [for (final id in ids) ?runs[id]];

  @override
  Future<Run?> updateRunFieldsIfUnchanged(
    Run run, {
    required Set<String> fields,
    required String? baseUpdatedAt,
  }) async {
    log.add('edit run ${run.id}');
    if (serverUpdatedAtOf(runs[run.id]!) != baseUpdatedAt) return null;
    final route = run.routeId;
    if (fields.contains(RunEditField.routeId) &&
        route != null &&
        !routes.containsKey(route)) {
      throw const PostgrestException(
        code: '23503',
        message: 'violates foreign key constraint "runs_route_id_fkey"',
      );
    }
    return _land(
        run,
        fields.contains(RunEditField.routeId)
            ? route
            : runs[run.id]!.routeId);
  }
}

class _HookPacks extends OfflineTilePackStore {
  _HookPacks(Future<Directory> Function() root, this.onMove)
      : super(root: root);
  final Future<void> Function() onMove;

  @override
  Future<void> movePack(String oldRouteId, String newRouteId) async {
    await super.movePack(oldRouteId, newRouteId);
    await onMove();
  }
}

class _StuckPacks extends OfflineTilePackStore {
  _StuckPacks(Future<Directory> Function() root, {this.onMove})
      : super(root: root);
  final void Function()? onMove;

  @override
  Future<void> movePack(String oldRouteId, String newRouteId) async {
    onMove?.call();
    throw const FileSystemException('disk full');
  }
}

Route _route(String id,
        {String userId = '',
        bool starred = false,
        bool isPublic = false,
        String? clubId,
        DateTime? createdAt}) =>
    Route(
      id: id,
      userId: userId,
      name: 'Loop $id',
      waypoints: const [
        Waypoint(lat: 10.0, lng: 20.0),
        Waypoint(lat: 10.01, lng: 20.0),
      ],
      distanceMetres: 1100,
      isStarred: starred,
      isPublic: isPublic,
      clubId: clubId,
      createdAt: createdAt,
    );

/// A route as the server sends it.
Route _pulled(String id, {String userId = _me}) =>
    _route(id, userId: userId, createdAt: DateTime.utc(2026, 11, 1));

const _watchRun = {
  'id': 'w',
  'started_at': '2026-12-01T08:00:00Z',
  'duration_s': 1500,
  'distance_m': 5000.0,
  'source': 'watch',
};

Run _run(String id, {String? routeId}) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      track: const [Waypoint(lat: 10.0, lng: 20.0)],
      routeId: routeId,
      source: RunSource.app,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory routeDir;
  late Directory runDir;
  late _Server server;
  late LocalRouteStore routes;
  late LocalRunStore runs;
  late SyncService sync;
  late WatchIngestQueue watch;

  late Directory packDir;
  var recording = false;

  Future<void> launch() async {
    routes = LocalRouteStore()..currentUserIdProvider = () => server.session;
    await routes.init(
        overrideDirectory: routeDir,
        renamePack: (from, to) =>
            OfflineTilePackStore.renamePack(from, to, root: packDir));
    runs = LocalRunStore()
      ..currentUserIdProvider = (() => server.session)
      ..currentRouteIdProvider = routes.currentRouteId;
    await runs.init(overrideDirectory: runDir);
    PathProviderPlatform.instance = _Docs(root.path);
    watch = WatchIngestQueue();
    await watch.init();
    sync = SyncService(
      apiClient: server,
      runStore: runs,
      routeStore: routes,
      watchQueue: watch,
      recording: () => recording,
    )..tilePacks = OfflineTilePackStore(root: () async => packDir);
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('route_sync_');
    routeDir = Directory('${root.path}/routes')..createSync();
    runDir = Directory('${root.path}/runs')..createSync();
    packDir = Directory('${root.path}/packs')..createSync();
    recording = false;
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    await launch();
  });

  tearDown(() async {
    ApiClient.onRunRouteLinkDropped = null;
    ApiClient.runRouteLinkWaits = null;
    await routes.debugWritesSettled();
    await runs.debugWritesSettled();
    root.deleteSync(recursive: true);
  });

  Future<void> cycle() => sync.debugTrySync('manual');

  Run stored(String id) => runs.runs.firstWhere((r) => r.id == id);

  group('a watch run on a route the phone has not sent (decisions § 3438)',
      () {
    setUp(() => WatchSentRoutes.currentRouteId = (id) => routes.currentRouteId(id));
    tearDown(() => WatchSentRoutes.currentRouteId = null);

    Future<void> watchCycle() async {
      RouteLinkKeeper(runs, routes).listen();
      await cycle();
      await watch.drain(server);
    }

    Future<void> deliver() async {
      await WatchSentRoutes.record([_watched]);
      expect(
          await watch.enqueue({
            'id': 'w',
            'started_at': '2026-12-01T08:00:00Z',
            'duration_s': 1500,
            'distance_m': 5000.0,
            'source': 'watch',
            'route_id': _watched,
          }, owner: _me),
          isTrue);
    }

    int pushes() => server.log.where((l) => l == 'upsert run w').length;

    test('is linked once the route lands, after the app was closed', () async {
      await routes.save(_route(_watched));
      server.refusedRoutes.add(_watched);
      await deliver();
      await watchCycle();
      expect(server.runs['w']!.routeId, isNull);

      await launch();
      server.refusedRoutes.clear();
      await watchCycle();
      await watchCycle();
      expect(server.runs['w']!.routeId, _watched);
      expect(pushes(), 1, reason: 'only the link is sent, not the run again');
      expect(watch.pendingCount, 0);
    });

    test('is linked when the route lands while the run is going up', () async {
      await routes.save(_route(_watched));
      server.refusedRoutes.add(_watched);
      RouteLinkKeeper(runs, routes).listen();
      await cycle();
      server.addRoute(_route(_watched));
      await deliver();
      await watch.drain(server);
      expect(server.runs['w']!.routeId, isNull,
          reason: 'the row is there, the phone has not heard');
      server.refusedRoutes.clear();
      await watchCycle();
      await watchCycle();
      expect(server.runs['w']!.routeId, _watched);
      expect(watch.pendingCount, 0);
    });

    test('is linked under the new id when the old one is another account\'s',
        () async {
      server.addRoute(_route(_watched, userId: 'b'), owner: 'user-b');
      await routes.save(_route(_watched));
      await deliver();
      RouteLinkKeeper(runs, routes).listen();
      await watch.drain(server);
      expect(server.runs['w']!.routeId, isNull);
      await watchCycle();
      await watchCycle();
      expect(server.runs['w']!.routeId, restoredCopyId(_me, _watched));
      expect(server.log, isNot(contains('link run w $_watched')));
    });

    test('is not linked, and nothing waits, once the route is deleted unsent',
        () async {
      await routes.save(_route(_watched));
      server.refusedRoutes.add(_watched);
      await deliver();
      await watchCycle();
      await routes.deleteAsked([_watched], ownerUserId: _me);
      server.addRoute(_route(_watched, userId: 'b'), owner: 'user-b');
      await watchCycle();
      await watchCycle();
      expect(server.runs['w']!.routeId, isNull);
      expect(watch.pendingCount, 0);
    });

    test('a route neither here nor on the server is let go', () async {
      await deliver();
      await watchCycle();
      await watchCycle();
      expect(server.runs['w']!.routeId, isNull);
      expect(watch.pendingCount, 0);
    });

    test('keeps the link while offline, and for the account it is', () async {
      await routes.save(_route(_watched));
      server.refusedRoutes.add(_watched);
      await deliver();
      await watchCycle();
      server
        ..refusedRoutes.clear()
        ..failRunLink = true;
      await watchCycle();
      await watchCycle();
      expect(watch.pendingCount, 1);
      server
        ..failRunLink = false
        ..session = 'user-b';
      final before = server.log.length;
      await watch.drain(server);
      expect(server.log.skip(before), isEmpty);
      expect(watch.pendingCount, 1);
      server.session = _me;
      await watch.drain(server);
      expect(server.runs['w']!.routeId, _watched);
    });

    test('a link the runner chose meanwhile stands', () async {
      await routes.save(_route(_watched));
      server.refusedRoutes.add(_watched);
      await deliver();
      await watchCycle();
      server.addRoute(_route('chosen'));
      server._land(server.runs['w']!, 'chosen');
      server.refusedRoutes.clear();
      await watchCycle();
      await watchCycle();
      expect(server.runs['w']!.routeId, 'chosen');
      expect(watch.pendingCount, 0);
    });

    test('keeps its route when it waits here past a sign-out', () async {
      server.addRoute(_route(_watched));
      await deliver();
      await WatchSentRoutes.clear();
      await watch.drain(server);
      expect(server.runs['w']!.routeId, _watched);
    });

    test('is not linked to a route only sent to the watch after it arrived',
        () async {
      server.addRoute(_route(_watched));
      await watch.enqueue({..._watchRun, 'route_id': _watched}, owner: _me);
      await WatchSentRoutes.record([_watched]);
      await watch.drain(server);
      expect(server.runs['w']!.routeId, isNull);
    });

    test('in a file an older build queued is asked about when it is sent',
        () async {
      server.addRoute(_route(_watched));
      for (final (id, body) in [
        ('envelope', {
          'intended_owner_user_id': _me,
          'payload': {..._watchRun, 'id': 'envelope', 'route_id': _watched},
        }),
        ('bare', {..._watchRun, 'id': 'bare', 'route_id': _watched}),
      ]) {
        File('${root.path}/watch_ingest_queue/$id.json')
            .writeAsStringSync(jsonEncode(body));
      }
      await WatchSentRoutes.record([_watched]);
      await watch.drain(server);
      expect(server.runs['envelope']!.routeId, _watched);
      expect(server.runs['bare']!.routeId, _watched);
    });

    test('waits when the account changes while its file is read', () async {
      server.addRoute(_route(_watched));
      File('${root.path}/watch_ingest_queue/old.json')
          .writeAsStringSync(jsonEncode({
        'intended_owner_user_id': _me,
        'payload': {..._watchRun, 'route_id': _watched},
      }));
      final draining = watch.drain(server);
      server.session = 'user-b';
      await draining;
      expect(server.log, isEmpty);
      expect(watch.pendingCount, 1);
    });

    test('a waiting link waits when the account changes while it is read',
        () async {
      server.addRoute(_route(_watched));
      server._land(_run('w'), null);
      await watch.keepRouteLink('w', _watched, _me);
      final draining = watch.drain(server);
      server.session = 'user-b';
      await draining;
      expect(server.log, isEmpty);
      expect(watch.pendingCount, 1);
    });

    test('nobody\'s run goes with the account that was sending it', () async {
      await routes.save(_route(_watched));
      await WatchSentRoutes.record([_watched]);
      RouteLinkKeeper(runs, routes).listen();
      await watch.enqueue({..._watchRun, 'route_id': _watched});
      server.duringRunSave = () => watch.eraseOwner(_me);
      await watch.drain(server);
      expect(watch.pendingCount, 0);
      server
        ..duringRunSave = null
        ..session = 'user-b';
      await watch.drain(server);
      expect(pushes(), 1);
    });

    test('an account erased while its run goes up leaves nothing behind',
        () async {
      await routes.save(_route(_watched));
      RouteLinkKeeper(runs, routes).listen();
      await deliver();
      server.duringRunSave = () => watch.eraseOwner(_me);
      await watch.drain(server);
      expect(watch.pendingCount, 0);
    });
  });

  group('a queued delete of a route that was never sent (decisions § 3438)',
      () {
    test('leaves a club\'s route that holds the same id', () async {
      await routes.save(_route('r'));
      server
        ..addRoute(_route('r', userId: 'b', clubId: 'club'), owner: 'user-b')
        ..clubRoutes.add('r');
      await routes.deleteAsked(['r'], ownerUserId: _me);
      await launch();
      await cycle();
      expect(server.routes.keys, ['r']);
      expect(routes.pendingRemoteDeleteIds, isEmpty);
    });

    test('still deletes the runner\'s own row when the push had landed',
        () async {
      await routes.save(_route('r'));
      server.addRoute(_route('r'));
      await routes.deleteAsked(['r'], ownerUserId: _me);
      await launch();
      await runBackgroundSyncCycle(server, runs, routes);
      expect(server.routes, isEmpty);
      expect(routes.pendingRemoteDeleteIds, isEmpty);
    });

    test('a club route pulled since under the id stays on the phone',
        () async {
      await routes.save(_route('r'));
      final theirs = _route('r',
          userId: 'b', clubId: 'club', createdAt: DateTime.utc(2026, 11, 1));
      server
        ..addRoute(theirs, owner: 'user-b')
        ..clubRoutes.add('r');
      await routes.deleteAsked(['r'], ownerUserId: _me);
      await routes.saveBatch([theirs]);
      await drainPendingRouteDeletes(server, routes);
      expect(server.routes.keys, ['r']);
      expect(routes.routes.map((r) => r.id), ['r']);
    });

    test('an admin\'s delete of a club route still goes through', () async {
      final theirs = _route('r',
          userId: 'b', clubId: 'club', createdAt: DateTime.utc(2026, 11, 1));
      server
        ..addRoute(theirs, owner: 'user-b')
        ..clubRoutes.add('r');
      await routes.save(_route('r'));
      await routes.deleteAsked(['r'], ownerUserId: _me);
      await routes.saveBatch([theirs]);
      await routes.markManyPendingRemoteDelete(['r'], ownerUserId: _me);
      await launch();
      await drainPendingRouteDeletes(server, routes);
      expect(server.routes, isEmpty);
      expect(routes.routes, isEmpty);
    });
  });

  group('a drained delete leaves another account\'s route of the same id '
      '(decisions § 3438)', () {
    for (final ownRow in [true, false]) {
      test(ownRow ? 'sent for the own row' : 'sent as a normal one', () async {
        await routes.save(_route('r'));
        if (ownRow) {
          await routes.deleteAsked(['r'], ownerUserId: _me);
        } else {
          await routes.delete('r');
          await routes.markPendingRemoteDelete('r', ownerUserId: _me);
        }
        server.session = 'user-b';
        await routes.save(_route('r'));
        server.session = _me;
        await drainPendingRouteDeletes(server, routes);
        expect(routes.pendingRemoteDeleteIds, isEmpty);
        server.session = 'user-b';
        expect(routes.unsyncedRoutes.map((r) => r.id), ['r']);
      });
    }

    test('and still takes the runner\'s own and nobody\'s', () async {
      server.session = null;
      await routes.save(_route('nobodys'));
      server.session = _me;
      await routes.saveBatch([_pulled('mine')]);
      await routes.markManyPendingRemoteDelete(['mine', 'nobodys'],
          ownerUserId: _me);
      await drainPendingRouteDeletes(server, routes);
      expect(routes.routes, isEmpty);
    });
  });

  group('when the list of synced routes cannot be read (decisions § 3438)',
      () {
    File presumed() => File('${routeDir.path}/presumed_synced_route_ids.json');
    List<Object?> presumedOnDisk() =>
        (jsonDecode(presumed().readAsStringSync()) as Map)['ids'] as List;

    Future<void> loseList() async {
      File('${routeDir.path}/synced_route_ids.json').writeAsStringSync('{');
      await launch();
    }

    test('a route restored from a backup and never sent goes up', () async {
      await routes.save(_route('r', createdAt: DateTime.utc(2026, 1, 1)));
      await loseList();
      expect(routes.syncedOnlyPresumed('r'), isTrue);
      await cycle();
      expect(server.routes.keys, ['r']);
      expect(routes.routes.map((r) => r.id), ['r']);
      await launch();
      expect(routes.isSynced('r'), isTrue);
      expect(routes.syncedOnlyPresumed('r'), isFalse);
    });

    test('so does one that had been given an id of its own', () async {
      server.session = null;
      await routes.save(_route('r', createdAt: DateTime.utc(2026, 1, 1)));
      server.session = _me;
      final copy = await routes.giveNewId('r', _me);
      await routes.finishMove('r', _me);
      await loseList();
      await cycle();
      expect(server.routes.keys, [copy!.id]);
      expect(routes.routes.map((r) => r.id), [copy.id]);
    });

    test('one deleted elsewhere comes back, private', () async {
      await routes.saveBatch([_pulled('r').copyWith(isPublic: true)]);
      await loseList();
      await cycle();
      expect(server.routes['r']!.isPublic, isFalse);
      expect(routes.routes.map((r) => r.id), ['r']);
    });

    test('a run\'s route the server lacks is queued, not let go', () async {
      await routes.save(_route('r', createdAt: DateTime.utc(2026, 1, 1)));
      await routes.tagRoutesOwner(['r'], _me);
      await loseList();
      expect(await routes.requeueUnlessOnServer('r'), isTrue);
    });

    test('one the server was seen to hold is no longer presumed', () async {
      await routes.saveBatch([_pulled('r'), _pulled('gone')]);
      server
        ..addRoute(_pulled('r'))
        ..refusedRoutes.add('gone');
      await loseList();
      await cycle();
      await launch();
      expect(routes.isSynced('r'), isTrue);
      expect(routes.syncedOnlyPresumed('r'), isFalse);
      expect(routes.unsyncedRoutes.map((r) => r.id), ['gone']);

      server.routes.clear();
      server.routeOwner.clear();
      await cycle();
      expect(routes.routes.map((r) => r.id), ['gone'],
          reason: 'known to have been there, so it was deleted elsewhere');
    });

    test('a pull, a push and a delete each settle it on disk', () async {
      await routes.saveBatch(
          [for (final id in ['pulled', 'pushed', 'x', 'y', 'left']) _pulled(id)]);
      await loseList();
      await routes.saveBatch([_pulled('other')]);
      expect(presumedOnDisk().toSet(), {'pulled', 'pushed', 'x', 'y', 'left'});
      await routes.saveBatch([_pulled('pulled')]);
      await routes.markRouteSynced('pushed');
      await routes.delete('x');
      await routes.deleteMany(['y']);
      expect(presumedOnDisk(), ['left']);
      await launch();
      expect(routes.syncedOnlyPresumed('pulled'), isFalse);
      expect(routes.syncedOnlyPresumed('left'), isTrue);
    });

    test('nothing is written beside the list while it reads fine', () async {
      await routes.save(_route('r'));
      await cycle();
      await routes.delete('r');
      expect(presumed().existsSync(), isFalse);
    });

    test('a delete takes only the runner\'s own row', () async {
      await routes.save(_route('r'));
      server
        ..addRoute(_route('r', userId: 'b', clubId: 'club'), owner: 'user-b')
        ..clubRoutes.add('r');
      await loseList();
      await routes.deleteAsked(['r'], ownerUserId: _me);
      expect(routes.deletesOwnRowOnly('r'), isTrue);
      await cycle();
      expect(server.routes.keys, ['r']);
    });
  });

  group('runs stuck on an older build', () {
    void seedOldBuild({required bool savedOffline}) {
      File('${routeDir.path}/$_legacy.json')
          .writeAsStringSync(jsonEncode(_route(_legacy).toJson()));
      File('${routeDir.path}/synced_route_ids.json').writeAsStringSync(
          jsonEncode({
        'ids': [if (savedOffline) _legacy],
      }));
      File('${routeDir.path}/route_owner_tags.json').writeAsStringSync(
          jsonEncode({
        'tags': {_legacy: _me},
      }));
      File('${runDir.path}/stuck.json').writeAsStringSync(jsonEncode({
        'run': _run('stuck', routeId: _legacy).toJson(),
        'synced': false,
      }));
    }

    for (final savedOffline in [false, true]) {
      test(
          'upload on the first sync, linked to their route'
          '${savedOffline ? ', even after Save for offline' : ''}', () async {
        seedOldBuild(savedOffline: savedOffline);
        await launch();

        await cycle();

        final routeId = canonicalRouteId(_legacy);
        expect(server.log, ['insert route $routeId', 'upsert run stuck']);
        expect(server.runs['stuck']!.routeId, routeId);
        expect(runs.unsyncedCount, 0);
        expect(routes.unsyncedCount, 0);
        expect(sync.debugBackoffState().failures, 0);
      });
    }

    test('upload from the background wake too', () async {
      seedOldBuild(savedOffline: true);
      await launch();

      await runBackgroundSyncCycle(server, runs, routes);

      expect(server.runs['stuck']!.routeId, canonicalRouteId(_legacy));
      expect(runs.unsyncedCount, 0);
    });

    test('a drawn route whose upload "Save for offline" cancelled is pushed',
        () async {
      await routes.save(_route('drawn', userId: _me), markSynced: true);
      await routes.pinOffline('drawn');
      await runs.save(_run('r', routeId: 'drawn'));

      await cycle();

      expect(server.runs['r']!.routeId, 'drawn');
      expect(routes.isOfflinePinned('drawn'), isTrue);
    });

    test('its run keeps the link when the owned list could not be read',
        () async {
      await routes.save(_route('drawn', userId: _me), markSynced: true);
      await runs.save(_run('r', routeId: 'drawn'));
      server.failOwnedRead = true;

      await cycle();
      await cycle();

      expect(server.runs['r']!.routeId, 'drawn');
      expect(routes.unsyncedRoutes, isEmpty);
      expect(runs.pendingEditIds, isEmpty);
    });
  });

  group('visibility of a route sent back up', () {
    void seedOldBuild(Route route, {required bool synced}) {
      File('${routeDir.path}/${route.id}.json')
          .writeAsStringSync(jsonEncode(route.toJson()));
      File('${routeDir.path}/synced_route_ids.json')
          .writeAsStringSync(jsonEncode({
        'ids': [if (synced) route.id],
      }));
      File('${routeDir.path}/route_owner_tags.json')
          .writeAsStringSync(jsonEncode({
        'tags': {route.id: _me},
      }));
    }

    test('createdAt keeps its UTC flag on disk, and only a server one has it',
        () async {
      final fromServer = parseIsoStrictValue('2026-11-01T10:00:00.123456+00:00');
      await routes.saveBatch([_route('a', userId: _me, createdAt: fromServer)]);
      await routes.saveBatch(
          [_route('b', userId: _me, createdAt: DateTime(2026, 11, 1))]);
      await launch();
      final byId = {for (final r in routes.routes) r.id: r};
      expect(LocalRouteStore.isServerCopy(byId['a']!), isTrue);
      expect(LocalRouteStore.isServerCopy(byId['b']!), isFalse);
    });

    for (final (label, synced, createdAt) in [
      ('an older build pushed', true, null),
      ('an older build starred after pushing', false, null),
      ('an older build pulled, then starred', false, DateTime.utc(2026, 11)),
    ]) {
      test('a public club route $label goes up private, here too', () async {
        seedOldBuild(
            _route('old',
                userId: _me,
                isPublic: true,
                clubId: 'club-1',
                createdAt: createdAt),
            synced: synced);
        await launch();

        await cycle();

        for (final route in [server.routes['old']!, routes.routes.single]) {
          expect(route.isPublic, isFalse);
          expect(route.clubId, isNull);
          expect(route.waypoints, hasLength(2));
        }
        expect(routes.unsyncedRoutes, isEmpty);
        expect(routes.pendingEdits, isEmpty);
        await launch();
        expect(routes.routes.single.isPublic, isFalse);
      });
    }

    test('a route made public here and never pushed goes up public', () async {
      server.session = null;
      await routes.save(_route('built', isPublic: true));
      await routes.save(_route('toggled'));
      await routes.editRoute('toggled', isPublic: true, pushed: false);
      server.session = _me;
      await launch();

      await cycle();

      expect(server.routes['built']!.isPublic, isTrue);
      expect(server.routes['toggled']!.isPublic, isTrue);
    });

    test('an old import was never on the server, so its choice stands',
        () async {
      seedOldBuild(_route(_legacy, isPublic: true), synced: false);
      await launch();
      await launch();
      await cycle();
      expect(server.routes[canonicalRouteId(_legacy)]!.isPublic, isTrue);
    });

    test('a route published while its private copy is in the air ends public',
        () async {
      seedOldBuild(_route('old', userId: _me, isPublic: true), synced: false);
      await launch();
      server.holdRoutePush = Completer();
      final pushing = cycle();
      while (server.log.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      await routes.editRoute('old', isPublic: true, pushed: false);
      server.holdRoutePush!.complete();
      await pushing;

      expect(server.log, ['insert route old', 'update route old is_public']);
      expect(server.routes['old']!.isPublic, isTrue);
      expect(routes.routes.single.isPublic, isTrue);
    });
  });

  group('a run whose route has not landed', () {
    test('lands without the link and gets it back with the route', () async {
      await routes.save(_route('new'));
      server.refusedRoutes.add('new');
      await runs.save(_run('r', routeId: 'new'));

      await cycle();

      expect(server.runs['r']!.routeId, isNull);
      expect(runs.unsyncedCount, 0);
      expect(stored('r').routeId, 'new');
      expect(stored('r').track, hasLength(1));
      expect(runs.pendingEditIds, ['r']);

      // The link survives a relaunch, and lands behind the route.
      server.refusedRoutes.clear();
      await launch();
      await cycle();

      expect(server.runs['r']!.routeId, 'new');
      expect(runs.pendingEditIds, isEmpty);
      expect(sync.debugBackoffState().failures, 0);
    });

    test('has the link on disk by the time a background wake returns',
        () async {
      for (var i = 0; i < 5; i++) {
        await routes.save(_route('new-$i'));
        server.refusedRoutes.add('new-$i');
        await runs.save(_run('r-$i', routeId: 'new-$i'));
      }

      await runBackgroundSyncCycle(server, runs, routes);

      // The isolate ends here: nothing still in the air would be written.
      final sidecar =
          File('${runDir.path}/pending_edits.json').readAsStringSync();
      for (var i = 0; i < 5; i++) {
        expect(sidecar, contains('"r-$i"'));
      }
    });

    test('keeps its link when a run lands outside a cycle', () async {
      await routes.save(_route('new'));
      await runs.save(_run('r', routeId: 'new'));
      final links = RouteLinkKeeper(runs, routes)..listen();
      await server.saveRunsBatch(runs.unsyncedRuns);
      await links.kept;
      expect(runs.pendingEditIds, ['r']);
      links.stop();
      expect(ApiClient.onRunRouteLinkDropped, isNull);
    });

    test('stops waiting when the route is deleted before it lands', () async {
      await routes.save(_route('new'));
      server.refusedRoutes.add('new');
      await runs.save(_run('r', routeId: 'new'));
      await cycle();

      await routes.delete('new');
      await cycle();

      expect(runs.pendingEditIds, isEmpty);
      expect(runs.hasRun('r'), isTrue);
      expect(sync.debugBackoffState().failures, 0);
      await launch();
      expect(runs.pendingEditIds, isEmpty);
    });

    group('and the runner renames it meanwhile', () {
      setUp(() async {
        await routes.save(_route('new'));
        server.refusedRoutes.add('new');
        await runs.save(_run('r', routeId: 'new'));
        await cycle();
        final run = stored('r');
        await runs.update(Run(
          id: run.id,
          startedAt: run.startedAt,
          duration: run.duration,
          distanceMetres: run.distanceMetres,
          track: run.track,
          routeId: run.routeId,
          source: run.source,
          metadata: {...?run.metadata, 'title': 'Morning'},
        ));
      });

      test('the name goes up while the link waits, and then the link',
          () async {
        await cycle();

        expect(server.runs['r']!.metadata!['title'], 'Morning');
        expect(server.runs['r']!.routeId, isNull);
        expect(runs.pendingEdit('r')!.fields, {RunEditField.routeId});
        expect(stored('r').routeId, 'new');
        final edits = server.log.where((l) => l == 'edit run r').length;

        await launch();
        expect(runs.pendingEdit('r')!.fields, {RunEditField.routeId});
        await cycle();
        expect(server.log.where((l) => l == 'edit run r'), hasLength(edits),
            reason: 'a link that can only be refused is not sent');

        server.refusedRoutes.clear();
        await cycle();
        expect(server.runs['r']!.routeId, 'new');
        expect(server.runs['r']!.metadata!['title'], 'Morning');
        expect(runs.pendingEditIds, isEmpty);
      });

      test('run detail, which has no route store, sends the name too',
          () async {
        expect(await pushPendingRunEdit(server, runs, 'r'), isFalse);
        expect(server.runs['r']!.metadata!['title'], 'Morning');
        expect(runs.pendingEdit('r')!.fields, {RunEditField.routeId});
      });

      test('the name lands when the route is deleted instead', () async {
        await routes.delete('new');
        await cycle();
        expect(server.runs['r']!.metadata!['title'], 'Morning');
        expect(runs.pendingEditIds, isEmpty);
      });
    });

    test('a link to a route deleted everywhere is not queued', () async {
      await runs.save(_run('r', routeId: 'gone'));
      await cycle();
      expect(server.runs['r']!.routeId, isNull);
      expect(runs.pendingEditIds, isEmpty);
    });
  });

  group('editing a synced route', () {
    setUp(() async {
      server.addRoute(_pulled('r-1'));
      await routes.saveBatch([_pulled('r-1')]);
    });

    test('an edit the server took leaves nothing to push', () async {
      await routes.editRoute('r-1', isStarred: true, pushed: true);

      expect(routes.routes.single.isStarred, isTrue);
      expect(routes.unsyncedRoutes, isEmpty);
      expect(routes.pendingEdits, isEmpty);
      await cycle();
      expect(server.log, isEmpty);
    });

    test('an edit made offline goes up as an update of that column', () async {
      server.session = null;
      // The page stays open through the sign-out.
      await routes.editRoute('r-1', isPublic: true, pushed: false);
      server.session = _me;
      await launch();
      expect(routes.unsyncedRoutes, isEmpty);
      expect(routes.hasPendingEdit('r-1'), isTrue);

      await cycle();

      expect(server.log, ['update route r-1 is_public']);
      expect(server.routes['r-1']!.isPublic, isTrue);
      expect(routes.pendingEdits, isEmpty);
    });

    test('a pull keeps the waiting edit and takes everything else', () async {
      await routes.editRoute('r-1', isStarred: true, pushed: false);

      await routes.saveBatch([
        Route(
          id: 'r-1',
          userId: _me,
          name: 'Renamed on the web',
          waypoints: _pulled('r-1').waypoints,
          distanceMetres: 1100,
          isPublic: true,
          createdAt: DateTime.utc(2026, 11, 1),
        ),
      ]);

      final route = routes.routes.single;
      expect(route.name, 'Renamed on the web');
      expect(route.isPublic, isTrue);
      expect(route.isStarred, isTrue);
      expect(routes.hasPendingEdit('r-1'), isTrue);
    });

    test('an edit to a route deleted elsewhere never brings it back',
        () async {
      await routes.editRoute('r-1', isStarred: true, pushed: false);
      server.routes.clear();
      server.routeOwner.clear();

      await cycle();
      await cycle();

      expect(server.routes, isEmpty);
      expect(server.log, ['update route r-1 is_starred']);
      expect(routes.routes, isEmpty);
      expect(sync.debugBackoffState().failures, 0);
    });

    test("another account's waiting edit is not sent under this one",
        () async {
      await routes.editRoute('r-1', isStarred: true, pushed: false);
      server.session = 'user-b';
      await cycle();
      expect(server.log, isEmpty);
      server.session = _me;
      expect(routes.hasPendingEdit('r-1'), isTrue);
    });
  });

  group('pushing a new route', () {
    test('a star set while it is in the air goes up after it', () async {
      await routes.save(_route('new'));
      server.holdRoutePush = Completer();
      final pushing = cycle();
      await pumpEventQueue();
      while (server.log.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      await routes.editRoute('new', isStarred: true, pushed: false);
      server.holdRoutePush!.complete();
      await pushing;

      expect(server.log, ['insert route new', 'update route new is_starred']);
      expect(server.routes['new']!.isStarred, isTrue);
      expect(routes.pendingEdits, isEmpty);
    });

    test('a sign-out between two pushes stops the second', () async {
      await routes.save(_route('one'));
      await routes.save(_route('two'));
      server.holdRoutePush = Completer();
      final pushing = drainUnsyncedRoutes(server, routes);
      while (server.log.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      server.session = 'user-b';
      server.holdRoutePush!.complete();

      expect(await pushing, isFalse);
      expect(server.log, hasLength(1));
    });

    test('a push whose answer was lost settles on the next one', () async {
      await routes.save(_route('new'));
      server.addRoute(_route('new'));

      await cycle();

      expect(routes.unsyncedRoutes, isEmpty);
      expect(sync.debugBackoffState().failures, 0);
    });

  });

  group('a route whose id another account holds (decisions § 3435)', () {
    final own = restoredCopyId(_me, 'taken');
    const marker = PendingRouteMarker(
        id: 'm1', kind: 'water', label: 'Spring', lat: 10, lng: 20);
    const plan = RoadbookPlan(goalSeconds: 3600, startClockMin: 480);
    late File journal;

    Map<String, Object?> move({required bool copied}) => {
          'moves': [
            {
              'owner': _me,
              'from': 'taken',
              'to': own,
              'copied': copied,
              'done': false,
            }
          ],
        };

    /// The route with everything on the phone that names it: a run not sent, a
    /// run the account has, a race plan, saved tiles, a pin, a marker, a star.
    Future<void> hold() async {
      await routes.saveImported(_route('taken'), const [marker],
          readFor: null);
      await routes.editRoute('taken', isStarred: true, pushed: false);
      await routes.pinOffline('taken');
      await runs.save(_run('unsent', routeId: 'taken'));
      await runs.save(_run('sent', routeId: 'taken'));
      await runs.markManySynced([stored('sent')]);
      server.runs['sent'] = _run('sent');
      await saveRoadbookPlan('taken', plan);
      File('${packDir.path}/taken/1/2/3.png').createSync(recursive: true);
    }

    setUp(() {
      journal = File('${routeDir.path}/moved_route_ids.json');
      server.addRoute(_route('taken', userId: 'user-b'), owner: 'user-b');
    });

    Future<void> expectMoved() async {
      expect(server.log.where((l) => l == 'insert route $own'), hasLength(1),
          reason: 'sent once');
      expect(server.routeOwner[own], _me);
      expect(server.routeOwner['taken'], 'user-b');
      expect(server.markers, {
        own: ['m1']
      });
      expect(server.runs['unsent']!.routeId, own);
      expect(server.runs['sent']!.routeId, own);
      for (var i = 0; i < 2; i++) {
        final held = routes.routes.single;
        expect((held.id, held.name, held.isStarred), (own, 'Loop taken', true));
        expect(routes.isSynced(own), isTrue);
        expect(routes.ownerTag(own), _me);
        expect(routes.isOfflinePinned(own), isTrue);
        expect(routes.offlinePinnedIds, {own});
        expect(routes.openMoves, isEmpty);
        expect(runs.runs.map((r) => r.routeId).toSet(), {own});
        expect(runs.pendingEditIds, isEmpty);
        expect((await loadRoadbookPlan(own))!.goalSeconds, 3600);
        expect(await loadRoadbookPlan('taken'), isNull);
        expect(File('${packDir.path}/$own/1/2/3.png').existsSync(), isTrue);
        expect(Directory('${packDir.path}/taken').existsSync(), isFalse);
        expect(File('${routeDir.path}/taken.json').existsSync(), isFalse);
        await launch();
      }
      server.log.clear();
      await cycle();
      expect(server.log, isEmpty, reason: 'nothing is sent again');
    }

    test('lands under one of the account\'s own, with all that named it',
        () async {
      await hold();
      await cycle();
      expect(sync.debugBackoffState().failures, 0);
      await expectMoved();
    });

    final kills = <String, Future<void> Function()>{
      'before the copy': () async =>
          journal.writeAsString(jsonEncode(move(copied: false))),
      'with the copy written and not noted': () async {
        await journal.writeAsString(jsonEncode(move(copied: false)));
        final file = File('${routeDir.path}/taken.json');
        await File('${routeDir.path}/$own.json').writeAsString(jsonEncode(
            {...jsonDecode(await file.readAsString()) as Map, 'id': own}));
      },
      'before the pin, the markers and the edit': () async {
        final file = File('${routeDir.path}/taken.json');
        await File('${routeDir.path}/$own.json').writeAsString(jsonEncode(
            {...jsonDecode(await file.readAsString()) as Map, 'id': own}));
        await journal.writeAsString(jsonEncode(move(copied: true)));
      },
      'before the runs': () async => routes.giveNewId('taken', _me),
      'between the runs and the plan': () async {
        await routes.giveNewId('taken', _me);
        await runs.followMovedRoute('taken', own, _me);
      },
      'before the old copy goes': () async {
        await routes.giveNewId('taken', _me);
        await runs.followMovedRoute('taken', own, _me);
        await moveRoadbookPlan('taken', own);
        await sync.tilePacks.movePack('taken', own);
      },
      'with the old copy gone and that not noted': () async {
        await routes.giveNewId('taken', _me);
        await runs.followMovedRoute('taken', own, _me);
        await moveRoadbookPlan('taken', own);
        await sync.tilePacks.movePack('taken', own);
        await File('${routeDir.path}/taken.json').delete();
      },
    };
    for (final MapEntry(key: where, value: upTo) in kills.entries) {
      test('a stop $where loses nothing and sends it once', () async {
        await hold();
        await upTo();
        await launch();
        expect(routes.routes, hasLength(1),
            reason: 'one route is shown, whichever copy it is');
        await cycle();
        await expectMoved();
      });
    }

    test('a push whose answer was lost is not made again', () async {
      await hold();
      server.loseAnswerFor = own;
      await cycle();
      expect(routes.isSynced(own), isFalse);
      await launch();
      await cycle();
      expect(server.routes.keys.toSet(), {'taken', own});
      expect(routes.routes.single.id, own);
      expect(routes.isSynced(own), isTrue);
      expect(server.runs['sent']!.routeId, own);
    });

    test('an ordinary failure never changes the id', () async {
      server.routes.clear();
      server.routeOwner.clear();
      server.refusedRoutes.add('taken');
      await hold();
      await cycle();
      expect(routes.routes.single.id, 'taken');
      expect(journal.existsSync(), isFalse);
      server.refusedRoutes.clear();
      await cycle();
      expect(server.routeOwner, {'taken': _me});
      expect(server.runs['unsent']!.routeId, 'taken');
    });

    test('an answer that comes after a sign-out changes nothing', () async {
      await hold();
      server.holdRoutePush = Completer();
      final going = cycle();
      while (server.log.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      server.session = 'user-c';
      server.holdRoutePush!.complete();
      await going;
      expect(journal.existsSync(), isFalse);
      server.session = _me;
      expect(routes.routes.single.id, 'taken');
    });

    test('not during a run, nor by the background task', () async {
      await hold();
      recording = true;
      await cycle();
      expect(routes.routes.single.id, 'taken');
      expect(server.runs['unsent']!.routeId, isNull);
      expect(sync.debugBackoffState().failures, 0);
      await runBackgroundSyncCycle(server, runs, routes);
      expect(routes.routes.single.id, 'taken');
      expect(journal.existsSync(), isFalse);
    });

    /// Nothing went up under the new id, and no run names the other account's.
    void expectHeld() {
      expect(server.log, isNot(contains('insert route $own')));
      expect(server.runs.values.map((r) => r.routeId), everyElement(isNull));
      expect(routes.openMoves, hasLength(1));
    }

    test('does not go up while what named it could not follow', () async {
      await hold();
      final packs = sync.tilePacks;
      sync.tilePacks = _StuckPacks(() async => packDir);
      await cycle();
      expectHeld();
      expect(sync.debugBackoffState().failures, greaterThan(0));
      await cycle();
      expectHeld();
      sync.tilePacks = packs;
      await cycle();
      await expectMoved();
    });

    test('does not go up when a run starts before all has followed', () async {
      await hold();
      sync.tilePacks =
          _StuckPacks(() async => packDir, onMove: () => recording = true);
      await cycle();
      expectHeld();
      await cycle();
      expectHeld();
      await runBackgroundSyncCycle(server, runs, routes);
      expectHeld();
      recording = false;
      sync.tilePacks = OfflineTilePackStore(root: () async => packDir);
      await cycle();
      await expectMoved();
    });

    test('a run pushed from elsewhere never names the other account\'s route',
        () async {
      await hold();
      RouteLinkKeeper(runs, routes).listen();
      await server.saveRunsBatch(runs.unsyncedRuns);
      expect(server.runs['unsent']!.routeId, isNull);
    });

    test('a run on its way up while the route gets its new id is linked to '
        'that', () async {
      await hold();
      final going = stored('unsent');
      await cycle();
      await server.saveRunsBatch([going]);
      expect(server.runs['unsent']!.routeId, isNull);
      await cycle();
      expect(server.runs['unsent']!.routeId, own);
    });

    Future<void> expectNeverNamed() async {
      for (var i = 0; i < 2; i++) {
        await cycle();
        await runBackgroundSyncCycle(server, runs, routes);
        await server.saveRunsBatch([stored('unsent'), stored('sent')]);
        await cycle();
        expect(server.runs.values.map((r) => r.routeId), everyElement(isNull));
        expect(runs.pendingEditIds, isEmpty);
        expect(server.routes.keys, ['taken']);
        await launch();
      }
    }

    test('deleted before it was sent, no run ever names it', () async {
      await hold();
      await runs.queueRouteLink('sent');
      await routes.deleteAsked(['taken'], ownerUserId: _me);
      RouteLinkKeeper(runs, routes).listen();
      await pushPendingRunEdit(server, runs, 'sent');
      expect(server.runs['sent']!.routeId, isNull);
      await expectNeverNamed();
    });

    test('deleted before the runs had followed, no run ever names the old id',
        () async {
      await hold();
      await runs.queueRouteLink('sent');
      await routes.giveNewId('taken', _me);
      await routes.deleteAsked([own], ownerUserId: _me);
      await expectNeverNamed();
    });

    test('deleted after its move, a run still on its way up names neither id',
        () async {
      await hold();
      final going = stored('unsent');
      await cycle();
      await routes.deleteAsked(['taken'], ownerUserId: _me);
      await server.saveRunsBatch([going]);
      expect(server.runs['unsent']!.routeId, isNull);
    });

    test('deleted while its runs follow, it is not sent', () async {
      await hold();
      sync.tilePacks = _HookPacks(() async => packDir,
          () => routes.deleteAsked(['taken'], ownerUserId: _me));
      await cycle();
      expect(server.log, isNot(contains('insert route $own')));
      await cycle();
      expect(server.routes.keys, ['taken']);
      expect(routes.routes, isEmpty);
    });

    test('another account can still link its runs to its own route', () async {
      await hold();
      await routes.deleteAsked(['taken'], ownerUserId: _me);
      server.session = 'user-b';
      await runs.save(_run('theirs', routeId: 'taken'));
      await cycle();
      expect(server.runs['theirs']!.routeId, 'taken');
    });

    test('another account\'s runs on it are left alone', () async {
      await hold();
      server.session = 'user-b';
      await runs.save(_run('theirs', routeId: 'taken'));
      await runs.markManySynced(
          [for (final r in runs.unsyncedRuns) if (r.id == 'theirs') r]);
      server.session = _me;
      await cycle();
      server.session = 'user-b';
      expect(
          runs.summaries.firstWhere((s) => s.id == 'theirs').routeId, 'taken');
      expect(routes.routes, isEmpty);
    });

    test('what still has the old id reaches the route', () async {
      await hold();
      await WatchSentRoutes.record([_watched]);
      final now = restoredCopyId(_me, _watched);
      server.addRoute(_route(_watched), owner: 'user-b');
      await routes.save(_route(_watched));
      await cycle();
      WatchSentRoutes.currentRouteId = routes.currentRouteId;
      addTearDown(() => WatchSentRoutes.currentRouteId = null);
      expect(WatchSentRoutes.accepted(_watched, await WatchSentRoutes.load()),
          now);
      await runs.save(_run('late', routeId: 'taken'));
      expect(stored('late').routeId, own);
      await routes.editRoute('taken', isStarred: false, pushed: false);
      expect(routes.pendingEdits.single.route.id, own);
      await routes.unpinOffline('taken');
      expect(routes.isOfflinePinned(own), isFalse);
      server.session = 'user-b';
      expect(routes.currentRouteId('taken'), 'taken');
    });

    test('the other account\'s own route can still be saved here', () async {
      await hold();
      await cycle();
      await routes.keepOffline(_pulled('taken', userId: 'user-b'));
      expect(routes.routes.map((r) => r.id).toSet(), {own, 'taken'});
      expect(routes.currentRouteId('taken'), 'taken');
      expect(routes.isSynced('taken'), isTrue);
    });

    test('restored from a backup again, it lands on the same row', () async {
      await hold();
      await cycle();
      await routes.save(_route('taken').copyWith(name: 'Restored'));
      await cycle();
      expect(server.routes.keys.toSet(), {'taken', own});
      expect(server.routes[own]!.name, 'Restored');
      expect(routes.routes.single.name, 'Restored');
    });
  });

  group('a delete of a route that was never sent', () {
    test('made while another uploads keeps it from being sent', () async {
      await routes.save(_route('b'));
      await routes.save(_route('a'));
      server.holdRoutePush = Completer();
      final going = cycle();
      while (server.log.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      final other = server.log.single.endsWith(' a') ? 'b' : 'a';
      await routes.deleteAsked([other], ownerUserId: _me);
      server.holdRoutePush!.complete();
      await going;
      expect(server.log, isNot(contains('insert route $other')));
    });

    for (final signedOut in [false, true]) {
      test('does not take one restored since'
          '${signedOut ? ', signed out' : ''}', () async {
        await routes.save(_route('r'));
        await routes.deleteAsked(['r'], ownerUserId: _me);
        if (signedOut) server.session = null;
        await routes.save(_route('r'));
        server.session = _me;
        await launch();
        await cycle();
        await cycle();
        expect(server.routeOwner, {'r': _me});
        expect(routes.routes.single.id, 'r');
        expect(routes.isSynced('r'), isTrue);
        expect(routes.pendingRemoteDeleteIds, isEmpty);
      });
    }

    test('is kept for its account when another saves the same id', () async {
      await routes.save(_route('r'));
      await routes.deleteAsked(['r'], ownerUserId: _me);
      server.session = 'user-b';
      await routes.save(_route('r'));
      expect(routes.pendingRemoteDeletesForUser(_me), {'r'});
    });

    test('is not undone by the server\'s copy coming back', () async {
      await routes.save(_route('r'));
      await routes.deleteAsked(['r'], ownerUserId: _me);
      await routes.saveBatch([_pulled('r')]);
      expect(routes.pendingRemoteDeletesForUser(_me), {'r'});
    });
  });

  group('a route the server already has', () {
    Route row({bool isPublic = false}) => Route(
          id: 'r-1',
          userId: _me,
          name: 'On the web',
          waypoints: _pulled('r-1').waypoints,
          distanceMetres: 1100.004,
          isPublic: isPublic,
          createdAt: DateTime.utc(2026, 11, 1),
        );

    Route archived({bool isPublic = false}) => Route(
          id: 'r-1',
          userId: _me,
          name: 'From the backup',
          description: 'Muddy in winter',
          waypoints: const [
            Waypoint(lat: 11, lng: 21),
            Waypoint(lat: 11.01, lng: 21),
          ],
          distanceMetres: 1100,
          isPublic: isPublic,
          createdAt: DateTime.utc(2026, 11, 1),
        );

    test('takes what a restored backup changes, and a pull keeps it',
        () async {
      server.addRoute(row());
      await routes.saveBatch([row()]);
      await routes.save(archived());

      await cycle();

      expect(server.log,
          ['insert route r-1', 'update route r-1 description,name,waypoints']);
      final saved = server.routes['r-1']!;
      expect(saved.name, 'From the backup');
      expect(saved.waypoints.first.lat, 11);
      await routes.saveBatch([saved]);
      expect(routes.routes.single.name, 'From the backup');
      expect(routes.routes.single.description, 'Muddy in winter');
      expect(routes.unsyncedRoutes, isEmpty);
      expect(routes.pendingEdits, isEmpty);
    });

    test('keeps the restored copy through a relaunch and a pull before the '
        'edit lands', () async {
      server.addRoute(row());
      await routes.save(archived());
      await routes.adoptServerRow(row());

      await launch();
      await routes.saveBatch([row()]);

      expect(routes.routes.single.name, 'From the backup');
      expect(routes.pendingEdits.single.fields,
          {'name', 'description', 'waypoints'});
    });

    test('is never made public by the phone, but can be made private',
        () async {
      server.addRoute(row());
      await routes.save(archived(isPublic: true));
      await cycle();
      expect(server.routes['r-1']!.isPublic, isFalse);
      expect(routes.routes.single.isPublic, isFalse);

      server.addRoute(row(isPublic: true));
      await routes.save(archived());
      await cycle();
      expect(server.routes['r-1']!.isPublic, isFalse);
    });

    test('wins over a copy an older build left in the queue, except for an '
        'edit made since', () async {
      server.addRoute(row());
      File('${routeDir.path}/r-1.json')
          .writeAsStringSync(jsonEncode(archived(isPublic: true).toJson()));
      File('${routeDir.path}/synced_route_ids.json')
          .writeAsStringSync(jsonEncode({'ids': <String>[]}));
      await launch();
      await routes.editRoute('r-1', isStarred: true, pushed: false);

      await cycle();

      expect(server.log, ['insert route r-1', 'update route r-1 is_starred']);
      final route = routes.routes.single;
      expect(route.name, 'On the web');
      expect(route.isPublic, isFalse);
      expect(route.isStarred, isTrue);
    });

    test('stays queued when its row cannot be read', () async {
      server.addRoute(row());
      await routes.save(archived());
      server.failRouteRead = true;

      await cycle();

      expect(routes.unsyncedRoutes.single.name, 'From the backup');
    });

    test('with the same content settles without another write', () async {
      server.addRoute(row());
      await routes.save(row());
      await cycle();
      expect(server.log, ['insert route r-1']);
      expect(routes.unsyncedRoutes, isEmpty);
    });
  });

  group('routes deleted on the server', () {
    Future<void> seed() async {
      for (final id in ['kept', 'deleted', 'pinned']) {
        await routes.saveBatch([_pulled(id)]);
      }
      await routes.pinOffline('pinned');
      await routes.save(_route('offline'));
      await routes.saveBatch([_pulled('bookmark', userId: 'stranger')]);
      server.addRoute(_pulled('kept'));
      server.refusedRoutes.add('offline');
    }

    Set<String> held() => {for (final r in routes.routes) r.id};

    test('go from the phone, and nothing else does', () async {
      await seed();

      await cycle();

      expect(held(), {'kept', 'pinned', 'offline', 'bookmark'});
      expect(routes.wasDeleted('deleted'), isTrue);
      expect(routes.wasDeleted('kept'), isFalse);
      expect(routes.wasDeleted('never-held'), isFalse);
      expect(routes.unsyncedRoutes.single.id, 'offline');
      await launch();
      expect(held(), {'kept', 'pinned', 'offline', 'bookmark'});
    });

    test('a route pushed from here and deleted on the web goes too', () async {
      await routes.save(_route('new'));
      await cycle();
      expect(server.routes.keys, ['new']);
      server.routes.clear();
      server.routeOwner.clear();
      await launch();

      await cycle();

      expect(routes.routes, isEmpty);
      expect(server.routes, isEmpty);
    });

    test('a read that fails changes nothing', () async {
      await seed();
      server.failOwnedRead = true;
      final before = held();
      await cycle();
      expect(held(), before);
    });

    test('a session that changes during the read changes nothing', () async {
      await seed();
      final before = held();
      server.duringOwnedRead = () async => server.session = 'user-b';
      await reconcileServerRoutes(server, routes);
      server.session = _me;
      expect(held(), before);
    });

    test('a route saved or edited during the read is left alone', () async {
      await routes.saveBatch([_pulled('edited')]);
      server.duringOwnedRead = () async {
        await routes.saveBatch([_pulled('arrived')]);
        await routes.editRoute('edited', isStarred: true, pushed: false);
      };
      await reconcileServerRoutes(server, routes);
      expect(held(), {'edited', 'arrived'});
    });

    test("another account's routes are not judged by this account's list",
        () async {
      await routes.saveBatch([_pulled('theirs')]);
      server.session = 'user-b';
      await reconcileServerRoutes(server, routes);
      server.session = null;
      await reconcileServerRoutes(server, routes);
      server.session = _me;
      expect(held(), {'theirs'});
    });
  });

  group('keepOffline', () {
    test('leaves a route not pushed yet in the queue', () async {
      await routes.save(_route('new'));
      await routes.keepOffline(_route('new'));
      expect(routes.isOfflinePinned('new'), isTrue);
      expect(routes.unsyncedRoutes.single.id, 'new');
    });

    test('does not put back what the page opened with', () async {
      await routes.saveBatch([_pulled('r-1')]);
      final opened = routes.routes.single;
      await routes.editRoute('r-1',
          isStarred: true, isPublic: true, pushed: true);

      await routes.keepOffline(opened);

      expect(routes.routes.single.isStarred, isTrue);
      expect(routes.routes.single.isPublic, isTrue);
      expect(routes.unsyncedRoutes, isEmpty);
    });

    test('gives a line to a copy an older build stored without one', () async {
      final theirs = _pulled('theirs', userId: 'stranger');
      await routes.saveBatch([theirs.copyWith(waypoints: const [])]);
      await routes.keepOffline(theirs);
      expect(routes.routes.single.waypoints, hasLength(2));
    });

    test("stores someone else's route as one the server has", () async {
      await routes.keepOffline(_pulled('theirs', userId: 'stranger'));
      expect(routes.routes.single.id, 'theirs');
      expect(routes.unsyncedRoutes, isEmpty);
      await cycle();
      expect(routes.routes.single.id, 'theirs');
    });
  });
}
