import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/legacy_route_id.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/offline_tile_pack.dart';

const _old = '1760000000123';
const _old2 = '1760000000456';
const _modern = '33333333-3333-4333-8333-333333333333';
final _new = canonicalRouteId(_old);
final _new2 = canonicalRouteId(_old2);

Route _route(String id, {String name = 'Imported loop'}) => Route(
      id: id,
      name: name,
      waypoints: const [
        Waypoint(lat: 10.0, lng: 20.0, elevationMetres: 5),
        Waypoint(lat: 10.01, lng: 20.01),
      ],
      distanceMetres: 1500,
    );

Run _run(String id, {String? routeId = _old}) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      track: const [Waypoint(lat: 10.0, lng: 20.0)],
      routeId: routeId,
      source: RunSource.app,
    );

void main() {
  late Directory root;
  late Directory routeDir;
  late Directory runDir;
  late Directory packs;

  setUp(() {
    root = Directory.systemTemp.createTempSync('legacy_route_id_');
    routeDir = Directory('${root.path}/routes')..createSync();
    runDir = Directory('${root.path}/runs')..createSync();
    packs = Directory('${root.path}/offline_packs')..createSync();
  });

  tearDown(() => root.deleteSync(recursive: true));

  void write(String name, Object json) =>
      File('${routeDir.path}/$name').writeAsStringSync(jsonEncode(json));

  Object? read(String name) =>
      jsonDecode(File('${routeDir.path}/$name').readAsStringSync());

  Future<LocalRouteStore> launch({
    String? user,
    Future<void> Function(String, String)? renamePack,
  }) async {
    final store = LocalRouteStore()..currentUserIdProvider = () => user;
    await store.init(
      overrideDirectory: routeDir,
      renamePack: renamePack ??
          (a, b) => OfflineTilePackStore.renamePack(a, b, root: packs),
    );
    return store;
  }

  Set<String> routeFiles() => {
        for (final f in routeDir.listSync().whereType<File>())
          if (!f.path.contains('route_ids') &&
              !f.path.contains('route_owner') &&
              !f.path.contains('route_visibility') &&
              !f.path.contains('route_deletes'))
            f.uri.pathSegments.last,
      };

  test('the id is a uuid, the same on every launch, and distinct per import',
      () {
    expect(_new, matches(RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')));
    expect(canonicalRouteId(_old), _new);
    expect(_new2, isNot(_new));
    expect(canonicalRouteId(_modern), _modern);
    expect(canonicalRouteId(_new), _new);
  });

  test('a route and everything that names it move to the uuid once',
      () async {
    write('$_old.json', _route(_old).toJson());
    write('$_modern.json', _route(_modern, name: 'Drawn').toJson());
    // "Save for offline" recorded the import as synced.
    write('synced_route_ids.json', {
      'ids': [_old, _modern],
    });
    write('offline_pinned_route_ids.json', {
      'ids': [_old],
    });
    write('route_owner_tags.json', {
      'tags': {_old: 'user-a', _modern: 'user-a'},
    });
    write('pending_remote_route_deletes.json', {
      'deletes': {_old2: 'user-a'},
    });
    File('${packs.path}/$_old/14/1/2.png').createSync(recursive: true);

    for (var i = 0; i < 2; i++) {
      final store = await launch(user: 'user-a');

      expect(store.routes.map((r) => r.id).toSet(), {_new, _modern});
      final route = store.routes.firstWhere((r) => r.id == _new);
      expect(route.name, 'Imported loop');
      expect(route.waypoints.first.elevationMetres, 5);
      expect(route.distanceMetres, 1500);
      expect(store.unsyncedRoutes.map((r) => r.id), [_new]);
      expect(store.offlinePinnedIds, {_new});
      expect(store.pendingRemoteDeletesForUser('user-a'), {_new2});
      expect(routeFiles(), {'$_new.json', '$_modern.json'});
      expect(File('${packs.path}/$_new/14/1/2.png').existsSync(), isTrue);
      expect(Directory('${packs.path}/$_old').existsSync(), isFalse);
    }
    expect((read('route_owner_tags.json') as Map)['tags'],
        {_new: 'user-a', _modern: 'user-a'});
    expect((read('synced_route_ids.json') as Map)['ids'], [_modern]);
  });

  test('a launch killed after the copy finishes on the next one, keeping the '
      'copy', () async {
    write('$_old.json', _route(_old).toJson());
    write('$_new.json', _route(_new, name: 'Renamed since').toJson());
    write('synced_route_ids.json', {'ids': <String>[]});

    final store = await launch();

    expect(store.routes.single.name, 'Renamed since');
    expect(store.unsyncedRoutes.single.id, _new);
    expect(routeFiles(), {'$_new.json'});
  });

  for (final (label, sidecar) in [
    ('absent', null),
    ('unreadable', '{"ids": [tr'),
  ]) {
    test('with the synced sidecar $label, an import still counts as never '
        'pushed', () async {
      write('$_old.json', _route(_old).toJson());
      write('$_modern.json', _route(_modern).toJson());
      if (sidecar != null) {
        File('${routeDir.path}/synced_route_ids.json')
            .writeAsStringSync(sidecar);
      }

      for (var i = 0; i < 2; i++) {
        final store = await launch();
        expect(store.unsyncedRoutes.map((r) => r.id), [_new]);
        expect(store.isSynced(_modern), isTrue);
      }
    });
  }

  test('a route that cannot be copied is held from its old file, and the next '
      'launch finishes', () async {
    write('$_old.json', _route(_old).toJson());
    write('$_old2.json', _route(_old2, name: 'Other').toJson());
    final blocker = Directory('${routeDir.path}/$_new.json')..createSync();

    final store = await launch();

    expect(store.routes.map((r) => r.id).toSet(), {_new, _new2});
    expect(store.unsyncedRoutes, hasLength(2));
    expect(File('${routeDir.path}/$_old.json').existsSync(), isTrue);

    blocker.deleteSync();
    final next = await launch();
    expect(next.routes.map((r) => r.id).toSet(), {_new, _new2});
    expect(routeFiles(), {'$_new.json', '$_new2.json'});
  });

  test('deleting a route still held from its old file deletes that file',
      () async {
    write('$_old.json', _route(_old).toJson());
    final blocker = Directory('${routeDir.path}/$_new.json')..createSync();
    final store = await launch();
    blocker.deleteSync();

    await store.delete(_new);

    expect((await launch()).routes, isEmpty);
  });

  test('a corrupt import is left on disk and does not stop the others',
      () async {
    File('${routeDir.path}/$_old.json').writeAsStringSync('{"id": ');
    write('$_old2.json', _route(_old2).toJson());

    final store = await launch();

    expect(store.routes.map((r) => r.id), [_new2]);
    expect(File('${routeDir.path}/$_old.json').existsSync(), isTrue);
  });

  test('a tile pack that cannot be moved does not stop the route', () async {
    write('$_old.json', _route(_old).toJson());
    Future<void> broken(String a, String b) async => throw StateError('disk');

    await launch(renamePack: broken);

    final store = await launch();
    expect(store.routes.single.id, _new);
    expect(routeFiles(), {'$_new.json'});
  });

  test('a route deleted before its old file could be retired stays deleted',
      () async {
    write('$_old.json', _route(_old).toJson());
    Future<void> broken(String a, String b) async => throw StateError('disk');
    final store = await launch(renamePack: broken);

    await store.delete(_new);

    expect((await launch()).routes, isEmpty);
  });

  test("another account's import moves, and stays hidden and theirs",
      () async {
    write('$_old.json', _route(_old).toJson());
    write('route_owner_tags.json', {
      'tags': {_old: 'user-a'},
    });

    for (final user in ['user-b', null]) {
      final store = await launch(user: user);
      expect(store.routes, isEmpty);
      expect(store.unsyncedRoutes, isEmpty);
    }
    final theirs = await launch(user: 'user-a');
    expect(theirs.unsyncedRoutes.single.id, _new);
  });

  test('a backup that names the old id restores under the new one', () async {
    final store = await launch();
    await store.save(_route(_old));
    expect(store.routes.single.id, _new);
    expect(routeFiles(), {'$_new.json'});
  });

  group('runs', () {
    Future<LocalRunStore> launchRuns() async {
      final store = LocalRunStore();
      await store.init(overrideDirectory: runDir);
      return store;
    }

    void writeRun(Run run) => File('${runDir.path}/${run.id}.json')
        .writeAsStringSync(jsonEncode({'run': run.toJson(), 'synced': false}));

    test('a stuck run is held under the uuid, with its track, on every launch',
        () async {
      writeRun(_run('stuck'));
      writeRun(_run('modern', routeId: _modern));
      writeRun(_run('free', routeId: null));
      File('${runDir.path}/index.json').writeAsStringSync(jsonEncode({
        'summaries': [
          for (final (id, route) in [
            ('stuck', _old),
            ('modern', _modern),
            ('free', null),
          ])
            RunSummary.fromRun(_run(id, routeId: route), synced: false)
                .toIndexJson(),
        ],
      }));

      for (var i = 0; i < 2; i++) {
        final store = await launchRuns();
        expect(store.unsyncedCount, 3);
        final byId = {for (final r in store.unsyncedRuns) r.id: r};
        expect(byId['stuck']!.routeId, _new);
        expect(byId['stuck']!.track, hasLength(1));
        expect(byId['modern']!.routeId, _modern);
        expect(byId['free']!.routeId, isNull);
        expect(
            store.summaries.firstWhere((s) => s.id == 'stuck').routeId, _new);
        // The second launch rebuilds the index from the files.
        File('${runDir.path}/index.json').deleteSync();
      }
    });

    test('a recording left open by a crash resumes on the uuid', () async {
      final before = await launchRuns();
      await before.saveInProgress(_run('open'));

      final partial = await (await launchRuns()).loadInProgress();

      expect(partial!.id, 'open');
      expect(partial.routeId, _new);
      expect(partial.track, hasLength(1));
    });

    test('saving a run stores the uuid', () async {
      final store = await launchRuns();
      final stored = await store.save(_run('restored'));
      expect(stored.routeId, _new);
    });
  });
}
