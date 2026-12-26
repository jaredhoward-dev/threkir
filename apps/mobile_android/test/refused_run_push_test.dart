import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/background_sync.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/sync_service.dart';

/// A server that refuses the rows in [bad] over their own values.
class _Server extends ApiClient {
  final Set<String> bad = {};
  String reason = '23514 runs_distance_m_check';
  final List<Set<String>> batches = [];
  final Set<String> landed = {};
  Future<void> Function()? during;

  @override
  String? get userId => 'user-a';

  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async {
    final ids = {for (final r in runs) r.id};
    batches.add(ids);
    await during?.call();
    landed.addAll(ids.difference(bad));
    final refused = ids.intersection(bad);
    return RunPushOutcome(
      retryable: refused,
      refused: {for (final id in refused) id: reason},
    );
  }
}

Run _run(String id) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      source: RunSource.app,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Directory routeDir;
  late _Server server;
  late LocalRunStore runs;
  late SyncService sync;
  late DateTime now;

  Future<void> launch() async {
    runs = LocalRunStore()
      ..currentUserIdProvider = (() => server.userId)
      ..clock = () => now;
    await runs.init(overrideDirectory: dir);
    sync = SyncService(apiClient: server, runStore: runs);
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('refused_runs_');
    routeDir = Directory.systemTemp.createTempSync('refused_routes_');
    server = _Server()..bad.add('bad');
    now = DateTime.utc(2026, 12, 16, 12);
    await launch();
    await runs.save(_run('bad'));
    await runs.save(_run('good'));
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
    routeDir.deleteSync(recursive: true);
  });

  test('a refused run is not sent again every cycle, and stays unsynced',
      () async {
    for (var i = 0; i < 10; i++) {
      await sync.debugTrySync('foreground');
    }

    expect(server.batches, [
      {'bad', 'good'},
    ]);
    expect(runs.unsyncedRuns.map((r) => r.id), ['bad']);
    expect(runs.unsyncedCount, 1);
    expect(runs.blockedRuns, isEmpty);
    expect(sync.debugBackoffState().failures, 0,
        reason: 'one refused run must not slow every other sync down');
  });

  test('it waits an hour, then twice as long each time, up to a day',
      () async {
    await sync.debugTrySync('foreground');
    final gaps = <int>[];
    for (var sent = 0; sent < 7; sent++) {
      var hours = 0;
      final before = server.batches.length;
      while (server.batches.length == before) {
        now = now.add(const Duration(hours: 1));
        hours++;
        await sync.debugTrySync('foreground');
      }
      gaps.add(hours);
    }
    expect(gaps, [1, 2, 4, 8, 16, 24, 24]);
  });

  test('the wait survives a relaunch and holds in the background', () async {
    await sync.debugTrySync('foreground');
    await launch();
    final routes = LocalRouteStore();
    await routes.init(overrideDirectory: routeDir);

    await sync.debugTrySync('startup');
    await runBackgroundSyncCycle(server, runs, routes);

    expect(server.batches, hasLength(1));
    expect(runs.unsyncedRuns.single.id, 'bad');
  });

  test('a sync asked for by hand tries it at once', () async {
    await sync.debugTrySync('foreground');
    server.bad.clear();

    await sync.debugTrySync('manual');

    expect(server.landed, contains('bad'));
    expect(runs.unsyncedCount, 0);
    final sidecar = File('${dir.path}/blocked_runs.json');
    expect(sidecar.existsSync(), isFalse, reason: 'landing forgets the refusal');
  });

  test('asking by hand again and again does not push the next try back',
      () async {
    await sync.debugTrySync('foreground');
    for (var i = 0; i < 6; i++) {
      now = now.add(const Duration(seconds: 10));
      await sync.debugTrySync('manual');
    }
    final before = server.batches.length;
    now = now.add(const Duration(hours: 1));

    await sync.debugTrySync('foreground');

    expect(server.batches, hasLength(before + 1));
  });

  test('one edited while it was being refused goes up at the next sync',
      () async {
    server.during = () async {
      server.during = null;
      await runs.update(Run(
        id: 'bad',
        startedAt: DateTime.utc(2026, 12, 1, 8),
        duration: const Duration(minutes: 20),
        distanceMetres: 4000,
        source: RunSource.app,
      ));
    };
    await sync.debugTrySync('foreground');
    server.bad.clear();

    await sync.debugTrySync('foreground');

    expect(server.landed, contains('bad'));
  });

  test('refused runs are offered last', () async {
    await sync.debugTrySync('foreground');
    await runs.save(_run('later'));
    expect(runs.unsyncedRuns.map((r) => r.id), ['later', 'bad']);
    await runs.save(_run('latest'));
    expect(runs.unsyncedRuns.last.id, 'bad');
  });

  test('an edit to it is a different row, and goes up at once', () async {
    await sync.debugTrySync('foreground');
    server.bad.clear();
    await runs.update(Run(
      id: 'bad',
      startedAt: DateTime.utc(2026, 12, 1, 8),
      duration: const Duration(minutes: 20),
      distanceMetres: 4000,
      source: RunSource.app,
    ));

    await sync.debugTrySync('foreground');

    expect(server.landed, contains('bad'));
  });

  test('a new reason starts the wait again', () async {
    await sync.debugTrySync('foreground');
    now = now.add(const Duration(hours: 1));
    await sync.debugTrySync('foreground');
    server.reason = '42501';
    now = now.add(const Duration(hours: 2));
    await sync.debugTrySync('foreground');
    expect(server.batches, hasLength(3));
    now = now.add(const Duration(hours: 1));
    await sync.debugTrySync('foreground');
    expect(server.batches, hasLength(4));
  });

  test('a clock moved back, or a damaged entry, never holds a run for good',
      () async {
    await sync.debugTrySync('foreground');
    now = now.subtract(const Duration(days: 400));
    expect(runs.pushableRuns.single.id, 'bad');

    File('${dir.path}/blocked_runs.json').writeAsStringSync(jsonEncode({
      'blocked': <String, String>{},
      'refused': {
        'bad': {'reason': 'x', 'times': 1, 'until': 'never'},
      },
    }));
    await launch();
    expect(runs.pushableRuns.single.id, 'bad');
  });

  test('a refused run and a parked one share the file without losing either',
      () async {
    await sync.debugTrySync('foreground');
    await runs.save(_run('big'));
    await runs.markBlocked({'big': RunPushBlockReason.trackTooLarge});
    await launch();
    expect(runs.blockedRuns.keys, ['big']);
    expect(runs.pushableRuns, isEmpty);
    expect(runs.unsyncedRuns.map((r) => r.id), ['bad']);
  });
}
