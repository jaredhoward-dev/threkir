import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/offline_tile_pack.dart';
import '../lib/row_file.dart';
import '../lib/run_notice_log.dart';

/// Ids that name another file than their own, on either separator.
const _escaping = ['../other/r1', r'..\other\r1', '/r1', '..', '.', '', 'a\u0000b'];

void main() {
  late Directory root;
  late File other;

  setUp(() {
    root = Directory.systemTemp.createTempSync('row_file_');
    addTearDown(() => root.deleteSync(recursive: true));
    other = File('${root.path}/other/r1.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('not yours');
  });

  Directory folder(String name) =>
      Directory('${root.path}/$name')..createSync(recursive: true);

  /// Everything on disk outside [name], with its text.
  Map<String, String> outside(String name) => {
        for (final f in root.listSync(recursive: true).whereType<File>())
          if (!f.path.startsWith('${root.path}/$name/'))
            f.path: f.readAsStringSync(),
      };

  test('an id is a row id when it can only name its own file', () {
    for (final id in _escaping) {
      expect(isRowId(id), isFalse, reason: id);
    }
    for (final id in ['r1', '2026-06-05T07:00:00.000', 'strava:12', 'a..b', '~x']) {
      expect(isRowId(id), isTrue, reason: id);
    }
  });

  cm.Run run(String id) => cm.Run(
        id: id,
        startedAt: DateTime.utc(2026, 6, 5, 7),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        track: const [],
        source: cm.RunSource.app,
      );

  cm.Route route(String id) => cm.Route(
        id: id,
        name: 'Loop',
        waypoints: const [
          cm.Waypoint(lat: 1, lng: 1),
          cm.Waypoint(lat: 1.01, lng: 1),
        ],
        distanceMetres: 1000,
        elevationGainMetres: 0,
      );

  test('the run store refuses an id that is not its own to write', () async {
    final store = LocalRunStore();
    await store.init(overrideDirectory: folder('runs'));
    await store.save(run('mine'));
    final before = outside('runs');
    for (final id in [..._escaping, 'index', 'synced_ids', 'Pending_Edits']) {
      await expectLater(store.save(run(id)), throwsA(isA<UnusableRowId>()),
          reason: id);
      await store.delete(id);
      await store.deleteMany([id]);
      expect(await store.readImportedHeartRate(id), isNull);
    }
    expect(outside('runs'), before);

    final again = LocalRunStore();
    await again.init(overrideDirectory: folder('runs'));
    expect(again.runs.map((r) => r.id), ['mine']);
  });

  test('the route store refuses an id that is not its own to write', () async {
    final store = LocalRouteStore();
    await store.init(overrideDirectory: folder('routes'));
    await store.save(route('mine'));
    final before = outside('routes');
    for (final id in [..._escaping, 'synced_route_ids', 'route_owner_tags']) {
      await expectLater(store.save(route(id)), throwsA(isA<UnusableRowId>()),
          reason: id);
      await store.delete(id);
      await store.deleteMany([id]);
    }
    expect(outside('routes'), before);

    final again = LocalRouteStore();
    await again.init(overrideDirectory: folder('routes'));
    expect(again.routes.map((r) => r.id), ['mine']);
  });

  // Straight at the store, with no caller in front of it to check first.
  test('the gym and food stores refuse one too', () async {
    final gym = LocalGymStore();
    await gym.init(overrideDirectory: folder('gym'));
    final food = LocalFoodStore();
    await food.init(overrideDirectory: folder('food'));
    for (final id in [..._escaping, 'index']) {
      final record = {
        'row': {
          'id': id,
          'started_at': '2026-06-05T07:00:00Z',
          'item_name': 'Banana',
        },
        'sets': const <Object>[],
        'sync_state': 'synced',
        'last_modified_at': '2026-06-05T07:00:00Z',
      };
      expect(await gym.restoreFromBackup([record], mark: gym.accountMark()), 0, reason: id);
      expect(await food.restoreFromBackup([record], mark: food.accountMark()), 0, reason: id);
    }
    expect(gym.workouts, isEmpty);
    expect(food.rows, isEmpty);
    expect(other.readAsStringSync(), 'not yours');
    expect(File('${root.path}/r1.json').existsSync(), isFalse);
  });

  test('a saved map is never deleted or moved outside the packs', () async {
    final packs = folder('packs');
    final store = OfflineTilePackStore(
        root: () async => packs, fetcher: (_) async => throw StateError('none'));
    for (final id in _escaping) {
      await store.deletePack(id);
      await OfflineTilePackStore.renamePack(id, 'new', root: packs);
      await OfflineTilePackStore.renamePack('../other', id, root: packs);
    }
    await store.deletePack('../other');
    expect(other.readAsStringSync(), 'not yours');
    expect(packs.existsSync(), isTrue);
  });

  test('a notice is not written for one', () {
    final log = RunNoticeLog(folder('notices'));
    log.add(RunNotice.back, _escaping, 'a');
    log.remove(RunNotice.back, _escaping, 'a');
    expect(log.dir.listSync(), isEmpty);
    expect(other.readAsStringSync(), 'not yours');
  });
}
