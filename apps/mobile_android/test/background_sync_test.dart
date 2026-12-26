import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/background_sync.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/run_notice_log.dart';

class _FakeApiClient extends ApiClient {
  String? fakeUserId = 'user-1';
  bool throwOnSaveBatch = false;
  final List<List<String>> savedBatchIds = [];
  Set<String> saveBatchFailedIds = const <String>{};

  /// Runs the push classifies as permanently refused — parked, not queued.
  Map<String, RunPushBlockReason> saveBatchBlockedIds =
      const <String, RunPushBlockReason>{};
  int saveBatchCallCount = 0;

  final List<String> deletedIds = [];
  final Set<String> deleteFailFor = {};

  final List<String> savedRouteIds = [];
  final Set<String> routeSaveFailFor = {};
  final List<String> deletedRouteIds = [];
  final Set<String> routeDeleteFailFor = {};

  @override
  String? get userId => fakeUserId;

  final List<String> attachedSeries = [];

  @override
  Future<bool> fetchHealthDataConsented() async => true;

  @override
  Future<HrSeriesAttach> attachImportedHrSeries({
    required String runId,
    required Uint8List gzippedBytes,
  }) async {
    attachedSeries.add(runId);
    return HrSeriesAttach.stored;
  }

  final List<List<Object>> waterTaps = [];

  @override
  Future<int> adjustWaterIntake(String day, int deltaMl, String id) async {
    waterTaps.add([day, deltaMl, id]);
    return 0;
  }

  final Map<String, String> alreadyStored = {};
  Set<String> holdsMore = const {};
  Set<String> inTrash = const {};

  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async {
    saveBatchCallCount++;
    if (throwOnSaveBatch) throw Exception('boom');
    savedBatchIds.add(runs.map((r) => r.id).toList());
    return RunPushOutcome(
        retryable: saveBatchFailedIds,
        blocked: saveBatchBlockedIds,
        alreadyStored: alreadyStored,
        holdsMore: holdsMore,
        inTrash: inTrash);
  }

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteRunById(String runId, {bool Function()? stillWanted}) async {
    if (deleteFailFor.contains(runId)) throw Exception('rls denied $runId');
    deletedIds.add(runId);
  }

  @override
  Future<void> saveRoute(Route route) async {
    if (routeSaveFailFor.contains(route.id)) {
      throw Exception('route push denied ${route.id}');
    }
    savedRouteIds.add(route.id);
  }

  @override
  Future<void> deleteRoute(String routeId) async {
    if (routeDeleteFailFor.contains(routeId)) {
      throw Exception('rls denied $routeId');
    }
    deletedRouteIds.add(routeId);
  }
}

Route _route(String id) => Route(
      id: id,
      userId: 'test-user',
      name: 'Park loop',
      waypoints: const [
        Waypoint(lat: 47.37, lng: 8.54),
        Waypoint(lat: 47.371, lng: 8.541),
      ],
      distanceMetres: 5000,
      isPublic: false,
      isStarred: false,
    );

Run _runForOwner(String id, String? ownerUserId) => Run(
      id: id,
      startedAt: DateTime(2026, 4, 10, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      track: const [],
      source: RunSource.app,
      metadata: ownerUserId == null
          ? null
          : {'created_by_user_id': ownerUserId},
    );

Run _untaggedRun(String id) => Run(
      id: id,
      startedAt: DateTime(2026, 4, 10, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      track: const [],
      source: RunSource.app,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory routeTempDir;
  late LocalRunStore store;
  late LocalRouteStore routeStore;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('background_sync_test_');
    store = LocalRunStore();
    await store.init(overrideDirectory: tempDir);
    routeTempDir =
        Directory.systemTemp.createTempSync('background_sync_route_test_');
    routeStore = LocalRouteStore();
    await routeStore.init(overrideDirectory: routeTempDir);
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    if (routeTempDir.existsSync()) routeTempDir.deleteSync(recursive: true);
  });

  test('sends an imported heart rate still waiting, with no run left to upload',
      () async {
    await store.saveImportedRuns([_untaggedRun('belt-1')], heartRate: {
      'belt-1': Uint8List.fromList([1, 2, 3]),
    });
    await store.settleImports(['belt-1']);
    expect(store.queuedImportCount, 0);
    final api = _FakeApiClient();
    await runBackgroundSyncCycle(api, store, routeStore);
    expect(api.saveBatchCallCount, 0);
    expect(api.attachedSeries, ['belt-1']);
    expect(store.hasImportedHeartRate, isFalse);
  });

  test('gives way to the server\'s copy of a run the push found there, and '
      'hands it the waiting heart rate', () async {
    await store.keepImportedHeartRate(
        'late-import', Uint8List.fromList([1, 2, 3]));
    await store.save(_untaggedRun('late-import'));
    await store.save(_untaggedRun('own'));
    final api = _FakeApiClient()..alreadyStored['late-import'] = 'server-id';
    await runBackgroundSyncCycle(api, store, routeStore);
    expect(store.hasRun('late-import'), isFalse);
    expect(store.isSynced('own'), isTrue);
    expect(store.unsyncedCount, 0);
    expect(api.attachedSeries, ['server-id']);
  });

  test('writes down which runs were left out because they are deleted, not '
      'the parked ones', () async {
    await store.save(_untaggedRun('dropped'));
    await store.save(_untaggedRun('richer'));
    await store.save(_untaggedRun('elsewhere'));
    final api = _FakeApiClient()
      ..alreadyStored.addAll(
          {'dropped': 'dropped', 'richer': 'richer', 'elsewhere': 'server-id'})
      ..holdsMore = {'richer'}
      ..inTrash = {'dropped', 'richer'};
    await runBackgroundSyncCycle(api, store, routeStore);
    expect(store.hasRun('richer'), isTrue);
    expect(store.noticesOf(RunNotice.leftOut, 'user-1'), {'dropped'});
    expect(store.noticesOf(RunNotice.leftOutOfStrava, 'user-1'), isEmpty);
  });

  test('keeps a copy that holds more than the server\'s, unsent', () async {
    await store.save(_untaggedRun('late-import'));
    final api = _FakeApiClient()
      ..alreadyStored['late-import'] = 'server-id'
      ..holdsMore = {'late-import'};
    await runBackgroundSyncCycle(api, store, routeStore);
    expect(store.hasRun('late-import'), isTrue);
    expect(store.isSynced('late-import'), isFalse);
    expect(store.blockedReason('late-import'),
        RunPushBlockReason.alreadyInAccount);
    expect(store.unsyncedCount, 0);
  });

  // ────────────────────────────────────────────────────────────────
  // The headline guarantee. Background sync runs in its OWN process
  // (WorkManager spawns a fresh isolate, re-init Supabase from
  // dotenv) — without the owner-tag filter, on a shared device where
  // User A records a run, signs out, and User B signs in, the next
  // WorkManager fire would push A's run under B's account. The
  // foreground SyncService applies this filter via
  // `filterRunsForCurrentUser`; the background path must too.
  test('sends the signed-in account\'s waiting water and leaves the queue to '
      'the app', () async {
    String tap(String id) => '[{"id":"$id","day":"2026-12-21","delta_ml":250,'
        '"at":"${DateTime.now().toUtc().toIso8601String()}"}]';
    final mine = tap('a');
    SharedPreferences.setMockInitialValues({
      'water_queue_user-1': mine,
      'water_queue_user-2': tap('b'),
    });
    final api = _FakeApiClient();
    await runBackgroundSyncCycle(api, store, routeStore);
    expect(api.waterTaps, [
      ['2026-12-21', 250, 'a']
    ]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('water_queue_user-1'), mine);

    await prefs.setInt('water_ml_user-1_2026-12-1', 500);
    api.waterTaps.clear();
    await runBackgroundSyncCycle(api, store, routeStore);
    expect(api.waterTaps, isEmpty,
        reason: 'the counts still to be moved must reach the account first');
  });

  group('runBackgroundSyncCycle — owner-tag filter', () {
    test('signed in as user-b, store has runs owned by user-a → batch '
        'push is NOT called', () async {
      await store.save(_runForOwner('r-a-1', 'user-a'));
      await store.save(_runForOwner('r-a-2', 'user-a'));

      final api = _FakeApiClient()..fakeUserId = 'user-b';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.saveBatchCallCount, 0,
          reason: 'background sync must NOT push user-a runs under '
              'user-b\'s session — the WorkManager path runs in its own '
              'process and must apply the same owner-tag guard as the '
              'foreground SyncService.');
      expect(store.unsyncedCount, 2,
          reason: 'foreign runs stay in the queue for their rightful '
              'owner to sync when they sign back in');
    });

    test('signed in as user-a, mix of user-a + user-b runs → only '
        'user-a runs are pushed', () async {
      await store.save(_runForOwner('r-a-1', 'user-a'));
      await store.save(_runForOwner('r-b-1', 'user-b'));
      await store.save(_runForOwner('r-a-2', 'user-a'));

      final api = _FakeApiClient()..fakeUserId = 'user-a';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.saveBatchCallCount, 1);
      expect(api.savedBatchIds.single.toSet(), {'r-a-1', 'r-a-2'});
      expect(store.unsyncedRuns.map((r) => r.id).toSet(), {'r-b-1'},
          reason: 'user-b\'s run remains unsynced after a user-a '
              'background drain');
    });

    test('untagged runs (legacy / saved-while-signed-out) adopt to '
        'the current user', () async {
      await store.save(_untaggedRun('legacy-1'));
      await store.save(_untaggedRun('legacy-2'));

      final api = _FakeApiClient()..fakeUserId = 'user-fresh';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.saveBatchCallCount, 1);
      expect(api.savedBatchIds.single.toSet(),
          {'legacy-1', 'legacy-2'},
          reason: 'untagged runs adopt to whichever user is signed in — '
              'matches the foreground SyncService contract');
    });
  });

  group('runBackgroundSyncCycle — partial track-upload failures', () {
    test('a corrupted track stays unsynced; the rest of the batch '
        'is marked synced', () async {
      await store.save(_runForOwner('r-good', 'user-a'));
      await store.save(_runForOwner('r-bad', 'user-a'));

      final api = _FakeApiClient()
        ..fakeUserId = 'user-a'
        ..saveBatchFailedIds = {'r-bad'};

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(store.unsyncedRuns.map((r) => r.id).toSet(), {'r-bad'},
          reason: 'r-good must be marked synced; r-bad retries next '
              'cycle when its track upload might succeed');
    });
  });

  group('runBackgroundSyncCycle — a permanently refused push', () {
    test('is parked, so the next background cycle does not re-send it',
        () async {
      // The WorkManager cycle fires on its own schedule with nobody watching,
      // which is exactly where a forever-retry costs the most (decisions
      // § 1070).
      await store.save(_runForOwner('r-good', 'user-a'));
      await store.save(_runForOwner('r-big', 'user-a'));

      final api = _FakeApiClient()
        ..fakeUserId = 'user-a'
        ..saveBatchBlockedIds = {'r-big': RunPushBlockReason.trackTooLarge};

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(store.blockedReason('r-big'), RunPushBlockReason.trackTooLarge);
      expect(store.unsyncedRuns, isEmpty);

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.saveBatchCallCount, 1,
          reason: 'nothing drainable is left, so no second push happens');
    });
  });

  group('runBackgroundSyncCycle — never-synced + queued for delete '
      '(issue #675)', () {
    test('a run deleted offline before its first push is never uploaded',
        () async {
      await store.save(_runForOwner('r-never-synced', 'user-a'));
      await store.markPendingRemoteDelete('r-never-synced',
          ownerUserId: 'user-a');

      final api = _FakeApiClient()..fakeUserId = 'user-a';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.saveBatchCallCount, 0,
          reason: 'the background cycle must never push a run that is '
              'already queued for deletion, even if it was never synced');
      expect(api.deletedIds, ['r-never-synced']);
      expect(store.runs, isEmpty);
      expect(store.pendingRemoteDeleteIds, isEmpty);
    });
  });

  group('runBackgroundSyncCycle — guard clauses', () {
    test('empty queue is a no-op (no API call)', () async {
      final api = _FakeApiClient()..fakeUserId = 'user-a';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.saveBatchCallCount, 0);
    });

    test('a thrown saveRunsBatch is swallowed so the WorkManager '
        'task does not retry endlessly', () async {
      // Reason: WorkManager re-runs a task that throws — and re-runs
      // it again on the next firing too. A swallowed error here
      // means we get one shot per scheduled fire, which is the
      // intended cadence.
      await store.save(_runForOwner('r-1', 'user-a'));
      final api = _FakeApiClient()
        ..fakeUserId = 'user-a'
        ..throwOnSaveBatch = true;

      // Must NOT throw out of the helper.
      await runBackgroundSyncCycle(api, store, routeStore);

      // Run stays unsynced, ready for the next cycle.
      expect(store.unsyncedCount, 1);
    });
  });

  // ────────────────────────────────────────────────────────────────
  // Issue #385: the WorkManager cycle used to push unsynced runs ONLY,
  // silently skipping the pending-remote-delete and unsynced-route
  // queues the foreground SyncService drains every cycle. So an offline
  // delete or an offline-built route never made progress while the app
  // was backgrounded. The cycle now drains all three.
  group('runBackgroundSyncCycle — drains deletes + routes (issue #385)', () {
    test('a pending remote-delete AND an unsynced route both drain', () async {
      await store.markPendingRemoteDelete('r-deleted');
      await routeStore.save(_route('route-offline'));
      expect(routeStore.unsyncedRoutes.map((r) => r.id), ['route-offline']);

      final api = _FakeApiClient()..fakeUserId = 'user-a';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.deletedIds, ['r-deleted'],
          reason: 'the pending remote-delete queue must drain in the '
              'background, not only on a foreground trigger');
      expect(store.pendingRemoteDeleteIds, isEmpty);
      expect(api.savedRouteIds, ['route-offline'],
          reason: 'the offline-built route must upload in the background');
      expect(routeStore.unsyncedRoutes, isEmpty);
    });

    test('a failing delete queue does not abort the route drain '
        '(layered resilience)', () async {
      await store.markPendingRemoteDelete('r-bad');
      await routeStore.save(_route('route-ok'));

      final api = _FakeApiClient()
        ..fakeUserId = 'user-a'
        ..deleteFailFor.add('r-bad');

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(store.pendingRemoteDeleteIds, {'r-bad'},
          reason: 'the failed delete stays queued for the next cycle');
      expect(api.savedRouteIds, ['route-ok'],
          reason: 'a failure draining one queue must not abort the others');
      expect(routeStore.unsyncedRoutes, isEmpty);
    });

    test('a failing route push leaves the route queued but still drains '
        'the delete queue', () async {
      await store.markPendingRemoteDelete('r-gone');
      await routeStore.save(_route('route-bad'));

      final api = _FakeApiClient()
        ..fakeUserId = 'user-a'
        ..routeSaveFailFor.add('route-bad');

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.deletedIds, ['r-gone']);
      expect(routeStore.unsyncedRoutes.map((r) => r.id), ['route-bad'],
          reason: 'a failed route push stays unsynced for the next cycle');
    });
  });

  // Issue #674: LocalRouteStore previously had no delete-retry queue at
  // all, so a route whose remote delete failed was abandoned locally
  // forever with no code path to ever retry it. The background cycle
  // now drains this queue too, mirroring the run pending-delete drain.
  group('runBackgroundSyncCycle — pending route-delete drain (issue #674)',
      () {
    test('a pending remote route-delete drains in the background', () async {
      await routeStore.save(_route('route-1'), markSynced: true);
      await routeStore.markPendingRemoteDelete('route-1',
          ownerUserId: 'user-a');

      final api = _FakeApiClient()..fakeUserId = 'user-a';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.deletedRouteIds, ['route-1']);
      expect(routeStore.routes, isEmpty);
      expect(routeStore.pendingRemoteDeleteIds, isEmpty);
    });

    test('a failing route-delete stays queued without aborting the rest '
        'of the cycle', () async {
      await routeStore.save(_route('route-bad'), markSynced: true);
      await routeStore.markPendingRemoteDelete('route-bad',
          ownerUserId: 'user-a');
      await store.save(_runForOwner('r-ok', 'user-a'));

      final api = _FakeApiClient()
        ..fakeUserId = 'user-a'
        ..routeDeleteFailFor.add('route-bad');

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(routeStore.pendingRemoteDeleteIds, {'route-bad'},
          reason: 'the failed route delete stays queued for the next cycle');
      expect(api.savedBatchIds.single, ['r-ok'],
          reason: 'a failure draining the route-delete queue must not '
              'abort the run push');
    });

    test('a never-synced route queued for delete is never uploaded '
        '(routes counterpart of issue #675)', () async {
      await routeStore.save(_route('route-never-synced'));
      await routeStore.markPendingRemoteDelete('route-never-synced',
          ownerUserId: 'user-a');

      final api = _FakeApiClient()..fakeUserId = 'user-a';

      await runBackgroundSyncCycle(api, store, routeStore);

      expect(api.savedRouteIds, isEmpty,
          reason: 'the background cycle must never push a route that is '
              'already queued for deletion, even if it was never synced');
      expect(api.deletedRouteIds, ['route-never-synced']);
      expect(routeStore.routes, isEmpty);
      expect(routeStore.pendingRemoteDeleteIds, isEmpty);
    });
  });
}
