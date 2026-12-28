import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../lib/legacy_route_id.dart';
import '../lib/local_route_store.dart';
import '../lib/offline_tile_pack.dart';
import '../lib/tile_pack.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this._root);
  final Directory _root;

  @override
  Future<String?> getApplicationCachePath() async => '${_root.path}/cache';

  @override
  Future<String?> getApplicationDocumentsPath() async => '${_root.path}/docs';
}

const _url = 'https://tiles.example/light/{z}/{x}/{y}.png?key=k1';
const List<TilePoint> _line = [
  (lat: 51.50, lng: -0.13),
  (lat: 51.51, lng: -0.11),
];

Route _route(String id, {double lat = 51.5}) => Route(
      id: id,
      userId: '',
      name: id,
      waypoints: [
        Waypoint(lat: lat, lng: -0.13),
        Waypoint(lat: lat + 0.01, lng: -0.11),
      ],
      distanceMetres: 1800,
      createdAt: DateTime.utc(2026),
    );

void main() {
  late Directory tmp;
  late Directory packs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('offline_pack_test');
    packs = Directory('${tmp.path}/packs')..createSync();
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Uint8List fakeTile() => Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);

  /// A store over [packs] whose network is [answer], and the addresses it was
  /// asked for.
  (OfflineTilePackStore, List<String>) storeWith(
      FutureOr<Uint8List?> Function(int call) answer) {
    final asked = <String>[];
    final store = OfflineTilePackStore(
      root: () async => packs,
      fetcher: (url) async {
        asked.add(url);
        return answer(asked.length);
      },
    );
    return (store, asked);
  }

  (OfflineTilePackStore, List<String>) working() =>
      storeWith((_) => fakeTile());

  File tile(String routeId, TileCoord t) =>
      File('${packs.path}/$routeId/${t.z}/${t.x}/${t.y}.png');

  test('writes one file per tile and settles ready', () async {
    final (store, asked) = working();
    final expected = tilesForRoute(_line);

    await store.downloadPack('r1', _line, _url);

    final p = store.progressFor('r1');
    expect(p.status, OfflinePackStatus.ready);
    expect((p.done, p.total), (expected.length, expected.length));
    expect(asked, hasLength(expected.length));
    expect(expected.every((t) => tile('r1', t).existsSync()), isTrue);
    expect(
        packs.listSync(recursive: true).where((f) => f.path.endsWith('.tmp')),
        isEmpty);
  });

  test('a failing tile is isolated; the pack completes partially', () async {
    final (store, _) = storeWith((call) => call == 1 ? null : fakeTile());

    await store.downloadPack('r2', _line, _url);

    final p = store.progressFor('r2');
    expect(p.status, OfflinePackStatus.partial);
    expect(p.done, p.total - 1);
  });

  test('a thrown fetch is caught and counted as a miss', () async {
    final (store, _) = storeWith((_) => throw Exception('boom'));

    await store.downloadPack('r3', _line, _url);

    final p = store.progressFor('r3');
    expect(p.status, OfflinePackStatus.partial);
    expect(p.done, 0);
  });

  test('a retry only fetches the gaps, and a whole pack fetches nothing',
      () async {
    final (first, _) = storeWith((call) => call == 1 ? null : fakeTile());
    await first.downloadPack('r4', _line, _url);

    final (store, asked) = working();
    await store.downloadPack('r4', _line, _url);
    expect(store.progressFor('r4').status, OfflinePackStatus.ready);
    expect(asked, hasLength(1));

    final seen = <OfflinePackStatus>[];
    store.addListener(() => seen.add(store.progressFor('r4').status));
    await store.downloadPack('r4', _line, _url);
    expect(asked, hasLength(1));
    expect(seen, everyElement(OfflinePackStatus.ready));
  });

  test('a disk that cannot be written to is a map not saved, not silence',
      () async {
    File('${packs.path}/r13').writeAsStringSync('in the way');
    final (store, _) = working();

    await store.downloadPack('r13', _line, _url);

    final p = store.progressFor('r13');
    expect((p.status, p.done), (OfflinePackStatus.partial, 0));
  });

  test('no signal ends the attempt instead of asking for every tile',
      () async {
    final List<TilePoint> long = [(lat: 51.5, lng: -0.5), (lat: 51.5, lng: 0)];
    final (store, asked) = storeWith((_) => null);

    await store.downloadPack('r5', long, _url);

    expect(asked.length, lessThan(tilesForRoute(long).length ~/ 2));
    expect(store.progressFor('r5').status, OfflinePackStatus.partial);
  });

  test('the count cap is enforced (status tooLarge, no download)', () async {
    final (store, asked) = working();

    await store.downloadPack(
        'r6', [(lat: -60, lng: -90), (lat: 60, lng: 70)], _url);

    expect(store.progressFor('r6').status, OfflinePackStatus.tooLarge);
    expect(asked, isEmpty);
  });

  test("OpenStreetMap's own tiles are never stored", () async {
    final (store, asked) = working();

    await store.downloadPack(
        'r7', _line, 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');

    expect(store.progressFor('r7').status, OfflinePackStatus.absent);
    expect(asked, isEmpty);
  });

  test('deletePack removes the pack directory, in a later session too',
      () async {
    await working().$1.downloadPack('r8', _line, _url);
    expect(Directory('${packs.path}/r8').existsSync(), isTrue);

    final (store, _) = working();
    await store.deletePack('r8');

    expect(Directory('${packs.path}/r8').existsSync(), isFalse);
    expect(store.progressFor('r8').status, OfflinePackStatus.absent);
  });

  group('while a download is running', () {
    late Completer<void> proceed;
    late OfflineTilePackStore store;
    late Future<void> download;

    setUp(() async {
      final started = Completer<void>();
      proceed = Completer<void>();
      store = storeWith((_) async {
        if (!started.isCompleted) started.complete();
        await proceed.future;
        return fakeTile();
      }).$1;
      download = store.downloadPack('r9', _line, _url);
      await started.future;
      expect(store.progressFor('r9').status, OfflinePackStatus.downloading);
    });

    test('deletePack removes the pack and leaves no stale state', () async {
      final delete = store.deletePack('r9');
      proceed.complete();
      await Future.wait([download, delete]);

      expect(Directory('${packs.path}/r9').existsSync(), isFalse);
      expect(store.progressFor('r9').status, OfflinePackStatus.absent);
    });

    test('moving the pack to a new route id keeps its tiles, and the rest is '
        'fetched there', () async {
      final move = store.movePack('r9', 'r9-new');
      proceed.complete();
      await Future.wait([download, move]);

      expect(Directory('${packs.path}/r9').existsSync(), isFalse);
      expect(store.progressFor('r9').status, OfflinePackStatus.absent);
      expect(store.progressFor('r9-new').status, OfflinePackStatus.partial);
      expect(tilesForRoute(_line).any((t) => tile('r9-new', t).existsSync()),
          isTrue);
      await store.downloadPack('r9-new', _line, _url);
      expect(store.progressFor('r9-new').status, OfflinePackStatus.ready);
    });

    test('saving again straight after removing downloads it all', () async {
      final delete = store.deletePack('r9');
      final again = store.downloadPack('r9', _line, _url);
      proceed.complete();
      await Future.wait([download, delete, again]);

      expect(store.progressFor('r9').status, OfflinePackStatus.ready);
      expect(tilesForRoute(_line).every((t) => tile('r9', t).existsSync()),
          isTrue);
    });
  });

  test('the rest of a pack is fetched in the style it was started in',
      () async {
    await storeWith((call) => call == 1 ? null : fakeTile())
        .$1
        .downloadPack('r10', _line, _url);
    expect(File('${packs.path}/r10/pack.json').readAsStringSync(),
        isNot(contains('k1')),
        reason: 'the map key is not written to disk');

    final (store, asked) = working();
    await store.downloadPack('r10', _line,
        'https://tiles.example/dark/{z}/{x}/{y}.png?key=k2');
    expect(asked.single, startsWith('https://tiles.example/light/'));
    expect(asked.single, endsWith('?key=k2'));

    tile('r10', tilesForRoute(_line).first).deleteSync();
    await store.downloadPack(
        'r10', _line, 'https://other.example/{z}/{x}/{y}.png');
    expect(asked.last, startsWith('https://other.example/'));
  });

  test("packs an older build left in the cache move to the app's documents",
      () async {
    PathProviderPlatform.instance = _FakePathProvider(tmp);
    final old = File('${tmp.path}/cache/offline_packs/r11/16/1/2.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(fakeTile());

    final roots = await Future.wait(
        [OfflineTilePackStore.packsRoot(), OfflineTilePackStore.packsRoot()]);

    expect(roots.map((r) => r.path).toSet(),
        {'${tmp.path}/docs/offline_packs'});
    expect(File('${roots.first.path}/r11/16/1/2.png').readAsBytesSync(),
        fakeTile());
    expect(old.existsSync(), isFalse);
  });

  group('at launch', () {
    const a = 'a1b2c3d4-0000-4000-8000-00000000000a';
    const b = 'a1b2c3d4-0000-4000-8000-00000000000b';
    late Directory routeDir;

    setUp(() async {
      routeDir = Directory('${tmp.path}/routes')..createSync();
      final routes = LocalRouteStore();
      await routes.init(overrideDirectory: routeDir);
      await routes.keepOffline(_route(a));
      await routes.keepOffline(_route(b, lat: 52));
      for (final route in routes.routes) {
        // Every tile but the first, as a download cut short leaves it.
        await storeWith((call) => call == 1 ? null : fakeTile())
            .$1
            .downloadPack(
                route.id,
                [for (final w in route.waypoints) (lat: w.lat, lng: w.lng)],
                _url);
      }
    });

    Future<LocalRouteStore> loadRoutes() async {
      final routes = LocalRouteStore();
      await routes.init(overrideDirectory: routeDir);
      return routes;
    }

    bool onDisk(String id) => Directory('${packs.path}/$id').existsSync();

    test('an interrupted pack is known as partial, not ready', () async {
      final (store, asked) = working();

      await store.reconcile(await loadRoutes(),
          tileUrlTemplate: _url, stopWhen: () => true);

      final p = store.progressFor(a);
      expect(p.status, OfflinePackStatus.partial);
      expect(p.done, p.total - 1);
      expect(asked, isEmpty, reason: 'a recording stops any fetching');
    });

    test('interrupted packs are finished', () async {
      final (store, asked) = working();

      await store.reconcile(await loadRoutes(), tileUrlTemplate: _url);

      expect(store.progressFor(a).status, OfflinePackStatus.ready);
      expect(store.progressFor(b).status, OfflinePackStatus.ready);
      expect(asked, hasLength(2), reason: 'only the gaps');
    });

    test('a recording that starts part way stops the fetching', () async {
      Directory('${packs.path}/$a').deleteSync(recursive: true);
      Directory('${packs.path}/$b').deleteSync(recursive: true);
      var recording = false;
      final (store, asked) = storeWith((call) {
        if (call == 3) recording = true;
        return fakeTile();
      });

      await store.reconcile(await loadRoutes(),
          tileUrlTemplate: _url, stopWhen: () => recording);

      expect(asked.length, lessThan(8));
      expect([a, b].map((id) => store.progressFor(id).status).toSet(),
          {OfflinePackStatus.partial, OfflinePackStatus.absent});
    });

    test('no signal on one pack leaves the rest for the next launch',
        () async {
      Directory('${packs.path}/$a').deleteSync(recursive: true);
      Directory('${packs.path}/$b').deleteSync(recursive: true);
      final (store, asked) = storeWith((_) => null);

      await store.reconcile(await loadRoutes(), tileUrlTemplate: _url);

      expect(asked.length, lessThan(12));
      expect([a, b].map((id) => store.progressFor(id).status),
          contains(OfflinePackStatus.absent));
    });

    test("an unpinned route's pack is deleted and not fetched again",
        () async {
      await (await loadRoutes()).unpinOffline(a);
      final (store, asked) = working();

      await store.reconcile(await loadRoutes(), tileUrlTemplate: _url);

      expect(onDisk(a), isFalse);
      expect(onDisk(b), isTrue);
      expect(asked, hasLength(1));
      expect(store.progressFor(a).status, OfflinePackStatus.absent);
    });

    test('a route unpinned while packs are being finished is left alone',
        () async {
      final routes = await loadRoutes();
      final second = routes.offlinePinnedRoutes.last.id;
      late final OfflineTilePackStore store;
      final (s, _) = storeWith((_) async {
        await routes.unpinOffline(second);
        await store.deletePack(second);
        return fakeTile();
      });
      store = s;

      await store.reconcile(routes, tileUrlTemplate: _url);

      expect(onDisk(second), isFalse);
    });

    test('pins that cannot be read delete nothing', () async {
      File('${routeDir.path}/offline_pinned_route_ids.json')
          .writeAsStringSync('{"ids": [');
      final (store, _) = working();

      await store.reconcile(await loadRoutes(), tileUrlTemplate: _url);

      expect((onDisk(a), onDisk(b)), (true, true));
    });

    test('a route store that never loaded deletes nothing', () async {
      final (store, asked) = working();

      await store.reconcile(LocalRouteStore(), tileUrlTemplate: _url);

      expect((onDisk(a), onDisk(b)), (true, true));
      expect(asked, isEmpty);
    });

    test('a pinned route whose file will not load keeps its pack', () async {
      File('${routeDir.path}/$a.json').writeAsStringSync('{');
      final (store, _) = working();

      await store.reconcile(await loadRoutes(), tileUrlTemplate: _url);

      expect(onDisk(a), isTrue);
    });

    test("signed out, or as someone else, another account's packs stay",
        () async {
      final mine = LocalRouteStore()..currentUserIdProvider = () => 'u1';
      await mine.init(overrideDirectory: routeDir);
      await mine.tagRoutesOwner([a, b], 'u1');
      for (final who in [null, 'u2']) {
        final routes = await loadRoutes()
          ..currentUserIdProvider = () => who;
        final (store, asked) = working();

        await store.reconcile(routes, tileUrlTemplate: _url);

        expect((onDisk(a), onDisk(b)), (true, true), reason: '$who');
        expect(asked, isEmpty, reason: '$who');
      }
    });

    test('a pack still under a clock-time id survives', () async {
      const old = '1765000000000';
      final routes = await loadRoutes();
      await routes.keepOffline(_route(canonicalRouteId(old), lat: 53));
      Directory('${packs.path}/$old/16/1').createSync(recursive: true);
      File('${packs.path}/$old/16/1/2.png').writeAsBytesSync(fakeTile());
      final (store, _) = working();

      await store.reconcile(routes,
          tileUrlTemplate: _url, stopWhen: () => true);

      expect(onDisk(old), isTrue);
    });
  });

  test('a manifest that cannot be read is written again', () async {
    final (store, _) = working();
    await store.downloadPack('r12', _line, _url);
    final manifest = File('${packs.path}/r12/pack.json')
      ..writeAsStringSync('{"tiles": ["x"]}');

    await store.downloadPack('r12', _line, _url);

    expect(store.progressFor('r12').status, OfflinePackStatus.ready);
    expect((jsonDecode(manifest.readAsStringSync()) as Map)['tiles'],
        hasLength(tilesForRoute(_line).length));
  });
}
