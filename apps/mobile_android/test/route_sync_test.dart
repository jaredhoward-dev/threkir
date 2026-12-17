import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/background_sync.dart';
import '../lib/legacy_route_id.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/server_route_reconcile.dart';
import '../lib/sync_service.dart';

const _me = 'user-a';
const _legacy = '1760000000123';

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
      throw const PostgrestException(message: 'duplicate key', code: '23505');
    }
    addRoute(route, owner: session!);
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
      final dead = run.routeId != null && !routes.containsKey(run.routeId);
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

  Future<void> launch() async {
    routes = LocalRouteStore()..currentUserIdProvider = () => server.session;
    await routes.init(overrideDirectory: routeDir);
    runs = LocalRunStore()..currentUserIdProvider = () => server.session;
    await runs.init(overrideDirectory: runDir);
    sync = SyncService(apiClient: server, runStore: runs, routeStore: routes);
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('route_sync_');
    routeDir = Directory('${root.path}/routes')..createSync();
    runDir = Directory('${root.path}/runs')..createSync();
    server = _Server();
    await launch();
  });

  tearDown(() async {
    ApiClient.onRunRouteLinkDropped = null;
    await routes.debugWritesSettled();
    await runs.debugWritesSettled();
    root.deleteSync(recursive: true);
  });

  Future<void> cycle() => sync.debugTrySync('manual');

  Run stored(String id) => runs.runs.firstWhere((r) => r.id == id);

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
