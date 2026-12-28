import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide Route;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'backend_timeout.dart';
import 'deleted_items.dart';
import 'foreign_row_cleanup.dart';
import 'import_queue_drain.dart';
import 'local_route_store.dart';
import 'local_run_store.dart';
import 'offline_tile_pack.dart';
import 'run_deletion.dart' show runDeleteInUse, sendRunDelete;
import 'run_notice_log.dart';
import 'screens/roadbook_screen.dart' show moveRoadbookPlan;
import 'server_route_reconcile.dart';
import 'social_service.dart';
import 'watch_ingest_queue.dart';
import 'water_days.dart';

/// Pushes unsynced runs to the backend whenever:
///
/// 1. Connectivity changes from offline to online (e.g. wifi reconnects)
/// 2. The app comes back to the foreground
/// 3. The user is signed in and there are unsynced runs
/// 4. A run is saved or edited on this device (an added past run, an import)
///
/// Sync attempts are best-effort. [syncing] is true while a cycle is pushing,
/// so a pending-changes banner can say "Syncing…" instead of reporting a
/// failure for a run whose upload is still in flight.
///
/// After a failure the service enters an exponential backoff window (60 s,
/// 2 min, 4 min, … capped at 30 min) so a flaky upstream doesn't see N×
/// the request volume on every connectivity flap. The 'manual' reason
/// bypasses backoff so a user-initiated retry from the Runs screen always
/// fires. A successful cycle resets the counter.
class SyncService with WidgetsBindingObserver {
  final ApiClient? apiClient;
  final LocalRunStore runStore;

  /// Optional — when provided, the sync cycle also drains unsynced
  /// routes (created offline / while signed out via the in-app route
  /// builder). When null, route drain is a no-op so older callers
  /// that don't wire a route store don't blow up.
  final LocalRouteStore? routeStore;

  /// Optional — when provided, a successful run push fires an opportunistic
  /// challenge-completion recompute for the just-synced runs (the offline-first
  /// mobile analogue of web's on-save fan-out). When null, the daily cron sweep
  /// remains the only completion path.
  final SocialService? socialService;

  /// Optional — when provided, every cycle that gets past the auth and
  /// backoff gates also drains the Apple Watch ingest queue, so a watch run
  /// whose upload failed offline is retried when connectivity returns rather
  /// than on the next sign-in (decisions § 1801).
  final WatchIngestQueue? watchQueue;

  /// Optional — when provided, the first cycle with a session reconciles the
  /// local stores against the caller's owned rows, once per account
  /// (decisions § 1938). Runs before the drains so a foreign row's refused
  /// push is gone before this cycle would send it.
  final ForeignRowCleanup? foreignRowCleanup;

  /// Optional — when provided, every trigger but a run saved here also sends
  /// the water taps still waiting on this phone (decisions § 3121).
  final WaterDays? waterDays;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _syncing = false;

  DateTime? _lastFailureAt;
  int _consecutiveFailures = 0;

  static const Duration _baseBackoff = Duration(seconds: 60);
  static const Duration _maxBackoff = Duration(minutes: 30);

  /// Reasons that bypass the in-backoff guard in [_trySync].
  ///
  /// - `manual` — explicit user tap on the runs-screen "Sync all" button.
  /// - `signin` — a fresh auth session is a strong signal that any
  ///   prior auth-rejection backoff is stale (the session that produced
  ///   the 401 is gone). Without this, a user who signs out, the queue
  ///   piles up, they sign back in, the next automatic trigger is
  ///   silently skipped for 30 min because the backoff window from the
  ///   signed-out cycle is still ticking — and their freshly-recorded
  ///   offline run sits unsynced until the user backgrounds + foregrounds
  ///   the app or manually taps "Sync all".
  ///
  /// - `local-save` — the runner just saved or edited a run on this device.
  ///   One cycle per deliberate save is cheap, and without it an added past
  ///   run waited out the backoff window under a "hasn't synced" banner.
  static const _backoffBypassReasons = <String>{
    'manual',
    'signin',
    'local-save',
  };

  /// True while a cycle is doing work. Listenable so the pending-changes
  /// banner can tell an upload in flight from one that failed.
  final ValueNotifier<bool> syncing = ValueNotifier(false);

  late final RouteLinkKeeper _routeLinks =
      RouteLinkKeeper(runStore, routeStore);

  /// True while a run is being recorded.
  final bool Function()? recording;

  @visibleForTesting
  OfflineTilePackStore tilePacks = OfflineTilePackStore.shared;

  int _localQueue = 0;

  SyncService({
    required this.apiClient,
    required this.runStore,
    this.routeStore,
    this.socialService,
    this.watchQueue,
    this.foreignRowCleanup,
    this.waterDays,
    this.recording,
  });

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _connectivitySub = Connectivity().onConnectivityChanged.listen(
      _onConnectivity,
    );
    _localQueue = _localQueueSize();
    runStore.addListener(_onRunStoreChanged);
    runStore.deletesWaiting.addListener(_onDeletesWaiting);
    _routeLinks.listen();
    // Offline no cycle gets far enough to say them, and no banner can show
    // before the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => _sayNotices());
    _fireSync('startup');
  }

  int _localQueueSize() =>
      runStore.unsyncedCount + runStore.pendingEditIds.length;

  /// Pushes a run the moment it lands in the queue. Only growth triggers a
  /// cycle: the cycle's own `markManySynced` shrinks the queue and notifies
  /// too, and must not start another one.
  void _onRunStoreChanged() {
    final size = _localQueueSize();
    final grew = size > _localQueue;
    _localQueue = size;
    if (grew) _fireSync('local-save');
  }

  void _onDeletesWaiting() => _fireSync('local-save');

  /// The cycle a fire-and-forget trigger started, until it finishes.
  ///
  /// [start] and [didChangeAppLifecycleState] cannot await a cycle — an
  /// observer callback returns `void` — but discarding the future left
  /// NOTHING able to know when one had finished, and a cycle outlives the
  /// call that started it by however long its store writes take. Holding it
  /// is what lets a caller (today, a test whose teardown deletes the store
  /// directory the cycle is still writing into) wait for the real thing
  /// rather than for a proxy that happens to be fast enough.
  Future<void>? _inFlight;

  @visibleForTesting
  Future<void>? get debugInFlightSync => _inFlight;

  void _fireSync(String reason) {
    final running = _inFlight;
    final fired = _trySync(reason);
    // A trigger that lands mid-cycle is dropped by [_trySync] and returns at
    // once, so on its own it would replace the cycle still running with a
    // future that says nothing is.
    final Future<void> cycle =
        running == null ? fired : Future.wait<void>([running, fired]);
    _inFlight = cycle;
    cycle.whenComplete(() {
      if (identical(_inFlight, cycle)) _inFlight = null;
    });
  }

  /// Public entry point for callers that need to drive a sync from a
  /// known event (auth state change, post-import save, recovery
  /// promotion). [reason] is a short tag used for log lines and to
  /// decide whether to bypass the backoff window (see
  /// [_backoffBypassReasons]).
  Future<void> triggerSync(String reason) => _trySync(reason);

  void stop() {
    WidgetsBinding.instance.removeObserver(this);
    runStore.removeListener(_onRunStoreChanged);
    runStore.deletesWaiting.removeListener(_onDeletesWaiting);
    _connectivitySub?.cancel();
    _routeLinks.stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sayNotices();
      _fireSync('foreground');
    }
  }

  Future<void> _onConnectivity(List<ConnectivityResult> results) async {
    final online = results.any(
      (r) =>
          r == ConnectivityResult.wifi ||
          r == ConnectivityResult.mobile ||
          r == ConnectivityResult.ethernet,
    );
    if (online) await _trySync('connectivity');
  }

  /// Test-only: drives the same code path the connectivity / lifecycle
  /// observers do. Lets unit tests exercise the sync loop without the
  /// `WidgetsBindingObserver` subscription.
  @visibleForTesting
  Future<void> debugTrySync(String reason) => _trySync(reason);

  /// Test-only: drives the connectivity branch directly without the
  /// `Connectivity().onConnectivityChanged` stream subscription.
  /// Production calls land here via [_onConnectivity].
  ///
  /// Returns the cycle's future so a caller can await it. A test that
  /// fires this and then pumps the event queue is racing real disk I/O
  /// inside the cycle: while it is still in flight [_trySync]'s
  /// reentrancy guard silently drops the next trigger, so a second
  /// event asserts against one push instead of two.
  @visibleForTesting
  Future<void> debugOnConnectivity(List<ConnectivityResult> results) =>
      _onConnectivity(results);

  /// Test-only: read the current backoff state for assertions.
  @visibleForTesting
  ({int failures, DateTime? lastFailureAt, Duration backoff})
  debugBackoffState() => (
    failures: _consecutiveFailures,
    lastFailureAt: _lastFailureAt,
    backoff: _currentBackoff(),
  );

  /// Test-only: zero the backoff window without touching anything else.
  @visibleForTesting
  void debugClearBackoff() {
    _lastFailureAt = null;
    _consecutiveFailures = 0;
  }

  Duration _currentBackoff() {
    if (_consecutiveFailures == 0) return Duration.zero;
    final shift = _consecutiveFailures - 1;
    // Cap the shift before it overflows 32-bit ints (1 << 30 ≈ 1.1 G secs);
    // the _maxBackoff clamp below would catch it anyway, but the explicit
    // ceiling keeps the math obvious.
    final cappedShift = shift.clamp(0, 20);
    final secs = _baseBackoff.inSeconds * (1 << cappedShift);
    return Duration(seconds: secs.clamp(0, _maxBackoff.inSeconds).toInt());
  }

  bool _isInBackoff() {
    final last = _lastFailureAt;
    if (last == null || _consecutiveFailures == 0) return false;
    return DateTime.now().isBefore(last.add(_currentBackoff()));
  }

  void _onCycleSuccess() {
    _lastFailureAt = null;
    _consecutiveFailures = 0;
  }

  void _onCycleFailure() {
    _consecutiveFailures += 1;
    _lastFailureAt = DateTime.now();
    debugPrint(
      'SyncService: backoff active for ${_currentBackoff().inSeconds}s '
      '(failure #$_consecutiveFailures)',
    );
  }

  Future<void> _trySync(String reason) async {
    // Ahead of the gates: a run that keeps failing must not hold the water,
    // which sends one tap at a time and never throws.
    if (reason != 'local-save') unawaited(waterDays?.send());
    if (_syncing) return;
    if (!_backoffBypassReasons.contains(reason) && _isInBackoff()) {
      debugPrint('SyncService: in backoff, skipping ($reason)');
      return;
    }
    final api = apiClient;
    if (api == null || api.userId == null) return;
    syncing.value = true;
    try {
      await _runCycle(api, reason);
    } finally {
      syncing.value = false;
    }
    _sayNotices();
  }

  /// Has the app say what a sync did while it was closed, or just now. Set by
  /// `wireStoreNotices`; the background task has nobody to say it to, so there
  /// the notices wait on disk (decisions § 3402).
  static Future<void> Function(LocalRunStore store, String owner)? sayNotices;

  void _sayNotices() {
    final owner = apiClient?.userId;
    if (owner == null) return;
    unawaited(sayNotices?.call(runStore, owner).catchError(
        (Object e) => debugPrint('SyncService: notices not said: $e')));
  }

  /// How often a cycle asks which of the runner's routes the server still
  /// has. The read is ids only, but a cycle runs on every foreground.
  static const _routeReconcileInterval = Duration(minutes: 15);

  (String, DateTime)? _routesReconciled;

  bool _routeReconcileDue(String userId, String reason) {
    final last = _routesReconciled;
    return last == null ||
        last.$1 != userId ||
        reason == 'manual' ||
        DateTime.now().difference(last.$2) >= _routeReconcileInterval;
  }

  /// Whatever names a route by the id it had before
  /// [LocalRouteStore.giveNewId] is changed to the new one, and only then does
  /// the old copy go. Each step can be repeated, so one that fails, or that the
  /// app is closed in, is done again by the next cycle. Not during a run, whose
  /// map reads the route's saved tiles.
  Future<void> _finishRouteMoves(LocalRouteStore routes) async {
    for (final (:owner, :from, :to) in routes.openMoves) {
      if (recording?.call() ?? false) return;
      try {
        await runStore.followMovedRoute(from, to, owner);
        await moveRoadbookPlan(from, to);
        await tilePacks.movePack(from, to);
        await routes.finishMove(from, owner);
      } catch (e) {
        debugPrint('SyncService: move of route $from waits: $e');
      }
    }
  }

  Future<void> _runCycle(ApiClient api, String reason) async {
    // Unawaited and outside `_syncing`: the queue serialises its own drains,
    // and a stalled watch upload must not hold the run-store cycle behind it.
    final queue = watchQueue;
    if (queue != null && queue.pendingCount > 0) {
      queue.drain(api).catchError((Object e) {
        debugPrint('SyncService: watch ingest drain failed: $e');
      });
    }
    // The same for a bulk import's runs: thousands of them can take an hour,
    // and a run just finished must not wait behind them.
    if (runStore.queuedImportCount > 0 || runStore.hasImportedHeartRate) {
      unawaited(drainImportQueue(api, runStore).then<void>((_) => _sayNotices(),
          onError: (Object e) =>
              debugPrint('SyncService: import queue drain failed: $e')));
    }
    final cleanup = foreignRowCleanup;
    if (cleanup != null) {
      // Held under `_syncing` so a trigger landing mid-reconcile cannot start
      // a drain against rows the reconcile is about to delete.
      _syncing = true;
      try {
        await cleanup.runOnce(api);
      } catch (e) {
        debugPrint('SyncService: foreign-row cleanup failed: $e');
      } finally {
        _syncing = false;
      }
    }
    final store = routeStore;
    final userId = api.userId;
    if (store != null && userId != null && _routeReconcileDue(userId, reason)) {
      // Before the drains: a route an older build wrongly called synced is
      // queued here, and has to land before the runs that followed it.
      _syncing = true;
      try {
        await reconcileServerRoutes(api, store).timeout(kBackendLoadTimeout);
        _routesReconciled = (userId, DateTime.now());
      } catch (e) {
        debugPrint('SyncService: route reconcile failed: $e');
      } finally {
        _syncing = false;
      }
    }
    // Before the queue is read: a run the background task deleted while the
    // app was asleep must not go up from the copy still in memory.
    _syncing = true;
    try {
      if (store != null) await _finishRouteMoves(store);
      await runStore.syncDeletes();
      await takeUpImports(api, runStore);
    } finally {
      _syncing = false;
    }
    // Asking for a sync by hand tries a refused run too; a cycle waits.
    final allUnsynced =
        reason == 'manual' ? runStore.unsyncedRuns : runStore.pushableRuns;
    // Owner-tag filter: skip runs whose `metadata.created_by_user_id`
    // names a different user. Without this, on a shared device where
    // User A records a run, signs out, and User B signs in, User B's
    // sync would try to push A's runs under B's account — RLS would
    // reject every row, the queue would never drain, and B's "X
    // unsynced" badge would be stuck forever. Runs without the tag
    // (legacy, or saved when no provider was wired) adopt to the
    // current user. See `docs/architecture/decisions.md § 67`.
    final unsyncedForOwner = filterRunsForCurrentUser(allUnsynced, api.userId);
    final skippedForeignOwner = allUnsynced.length - unsyncedForOwner.length;
    if (skippedForeignOwner > 0) {
      debugPrint(
        'SyncService: skipping $skippedForeignOwner runs owned by a '
        'different user (signed in as ${api.userId})',
      );
    }
    // Use the per-user view for the early-bail check so a cycle isn't
    // wasted when the only queued deletes are owned by a different
    // user. Without this, on a shared device with User A's queued
    // deletes in the store + User B signed in, every sync trigger
    // would walk into _drainPendingDeletes just to no-op.
    final pendingDeleteIds = runStore.pendingRemoteDeletesForUser(api.userId);
    final hasPendingDeletes = pendingDeleteIds.isNotEmpty;
    // A run queued for deletion is never pushed, even if it was never
    // synced. Without this, a run deleted offline before its first
    // push (never-synced + queued for pending-delete in the same
    // window) gets its full track uploaded — recreating the row the
    // user just asked to delete — and only THEN removed by the delete
    // drain below. If the delete step fails right after (partial-cycle
    // failure), the recreated row is left on the server until a later
    // cycle's drain catches up. See issue #675.
    var unsynced = unsyncedForOwner
        .where((r) => !pendingDeleteIds.contains(r.id))
        .toList();
    final unsyncedRoutes = routeStore?.unsyncedRoutes ?? const [];
    final hasPendingRouteDeletes =
        routeStore?.pendingRemoteDeletesForUser(api.userId).isNotEmpty ?? false;
    final hasPendingRouteEdits = store?.pendingEdits.isNotEmpty ?? false;
    if (unsynced.isEmpty &&
        runStore.pendingEditIds.isEmpty &&
        !hasPendingDeletes &&
        unsyncedRoutes.isEmpty &&
        !hasPendingRouteEdits &&
        (store?.pushableMarkers.isEmpty ?? true) &&
        !hasPendingRouteDeletes)
      return;

    _syncing = true;
    var anyFailure = false;
    try {
      _routeLinks.listen();
      // Routes first: `runs.route_id` is a foreign key, so a run lands without
      // its link while the route it followed is still only on this device.
      if (store != null && unsyncedRoutes.isNotEmpty) {
        var moved = false;
        final ok = await drainUnsyncedRoutes(api, store, reason: reason,
            onIdTaken: (route, owner) async {
          if (recording?.call() ?? false) return null;
          final own = await store.giveNewId(route.id, owner);
          if (own == null) return null;
          moved = true;
          await _finishRouteMoves(store);
          return _moving(store).contains(own.id) ? null : own;
        });
        if (!ok) anyFailure = true;
        // One that could not be finished is tried again soon, not only on the
        // next trigger. A run under way holds it back on purpose.
        if (_moving(store).isNotEmpty && !(recording?.call() ?? false)) {
          anyFailure = true;
        }
        if (moved) {
          final now = {for (final r in runStore.unsyncedRuns) r.id: r};
          unsynced = unsynced.map((r) => now[r.id] ?? r).toList();
        }
      }
      if (store != null && store.pendingEdits.isNotEmpty) {
        final ok = await pushPendingRouteEdits(api, store, reason: reason);
        if (!ok) anyFailure = true;
      }
      if (store != null && store.pushableMarkers.isNotEmpty) {
        final ok = await pushPendingRouteMarkers(api, store, reason: reason);
        if (!ok) anyFailure = true;
      }
      // A watch run may have been waiting for one of these routes.
      if (queue != null && unsyncedRoutes.isNotEmpty && queue.pendingCount > 0) {
        queue.drain(api).catchError((Object e) {
          debugPrint('SyncService: watch ingest drain failed: $e');
        });
      }
      if (unsynced.isNotEmpty && userId != null) {
        debugPrint('SyncService: pushing ${unsynced.length} runs ($reason)');
        try {
          final outcome = await api.saveRunsBatch(unsynced);
          // Mark only the runs whose track upload succeeded — the
          // failed-track set comes back from saveRunsBatch so a single
          // corrupted run no longer blocks the rest of the queue.
          // (The full batch-throw path stays for catastrophic
          // failures like an auth error — we land in the catch below.)
          // A blocked run is parked rather than left queued: retrying it is
          // re-sending a payload the server has already refused, and the
          // residency invariant would hold its track for the whole session
          // to do it (decisions § 1070).
          if (outcome.blocked.isNotEmpty) {
            await runStore.markBlocked(outcome.blocked);
          }
          await runStore.noteRefused(outcome.refused, sent: unsynced);
          // The account has these from another source. Its copy is the one to
          // keep, unless the one here holds more; then the runner is asked.
          final stored = outcome.alreadyStored;
          await runStore.yieldToStored(stored,
              owner: userId,
              holdsMore: outcome.holdsMore,
              addsHeartRate: outcome.addsHeartRate,
              inTrash: outcome.inTrash,
              readStored: api.getRunsByIds);
          runStore.noteLeftOut(unsynced, outcome.inTrash, owner: userId);
          final failed = outcome.failedIds;
          final succeeded = unsynced
              .where((r) => !failed.contains(r.id) && !stored.containsKey(r.id))
              .toList();
          await runStore.markManySynced(succeeded);
          debugPrint(
            'SyncService: pushed ${succeeded.length} '
            '(${outcome.retryable.length} deferred, '
            '${outcome.blocked.length} parked)',
          );
          // A parked run is not a failure to retry — scheduling a backoff
          // retry for it would be the same forever-loop one layer up. A
          // refused one waits on its own clock, not the whole queue's.
          if (outcome.retryable.any((id) => !outcome.refused.containsKey(id))) {
            anyFailure = true;
          }
          if (succeeded.isNotEmpty) {
            await socialService?.recomputeChallengesForRuns(
              succeeded.map((r) => r.startedAt),
            );
          }
        } catch (e) {
          debugPrint('SyncService: batch push failed ($reason): $e');
          anyFailure = true;
        }
      }
      await _routeLinks.kept;
      if (runStore.pendingEditIds.isNotEmpty) {
        final ok = await pushPendingRunEdits(api, runStore,
            routeStore: store, reason: reason);
        if (!ok) anyFailure = true;
      }
      if (hasPendingDeletes) {
        final ok = await drainPendingDeletes(api, runStore, reason: reason);
        if (!ok) anyFailure = true;
      }
      if (store != null && hasPendingRouteDeletes) {
        final ok = await drainPendingRouteDeletes(api, store, reason: reason);
        if (!ok) anyFailure = true;
      }
    } finally {
      _syncing = false;
      if (anyFailure) {
        _onCycleFailure();
      } else {
        _onCycleSuccess();
      }
    }
  }
}

/// Retry remote-side deletes that failed on first attempt (e.g. the
/// user batch-deleted runs while offline). Each id is attempted
/// independently so one persistent failure (e.g. an RLS rejection
/// on a malformed id) doesn't poison the rest of the queue. On
/// success the local copy is also removed — runs_screen kept it
/// around precisely so the local list stayed consistent with the
/// cloud, and now that the cloud row is gone the local row should
/// follow.
///
/// Only deletes owned by the currently-signed-in user are attempted
/// — entries owned by a different user stay in the queue for their
/// rightful owner to drain on their next sync (the parallel of the
/// run owner-tag guard). Untagged entries (legacy / queued-while-
/// signed-out) adopt to the current user.
///
/// Returns `true` iff every pending id was drained without error.
///
/// Shared free function so the foreground [SyncService] and the
/// WorkManager `background_sync.dart#runBackgroundSyncCycle` drain
/// the same queue the same way and can't drift.
Future<bool> drainPendingDeletes(
  ApiClient api,
  LocalRunStore runStore, {
  String reason = 'background',
}) async {
  final ids = runStore.pendingRemoteDeletesForUser(api.userId).toList();
  if (ids.isEmpty) return true;
  debugPrint('Sync: retrying ${ids.length} pending remote deletes ($reason)');
  var ok = 0;
  var failed = 0;
  for (final id in ids) {
    try {
      if (await sendRunDelete(api, runStore, id)) ok++;
    } catch (e) {
      debugPrint('Sync: retry delete failed for $id: $e');
      if (e is DeleteNotKept || runDeleteInUse(e)) {
        // Asking again would get the same answer: the run comes back instead.
        // Written down first, so a stop in between tells the runner too.
        if (api.userId case final owner?) {
          runStore.addNotice(
              e is DeleteNotKept ? RunNotice.back : RunNotice.inUse,
              [id],
              owner);
        }
        await runStore.clearPendingRemoteDelete(id);
        continue;
      }
      failed++;
    }
  }
  debugPrint('Sync: drained $ok / ${ids.length} pending deletes');
  return failed == 0;
}

/// Push every pending field edit to a synced run of the signed-in runner's
/// (decisions § 2147), skipping a run queued for remote deletion. Returns
/// `true` iff every edit landed, or only waits for its route to. Shared by the foreground [SyncService] and
/// the WorkManager cycle for the same reason [drainPendingDeletes] is.
Future<bool> pushPendingRunEdits(
  ApiClient api,
  LocalRunStore runStore, {
  LocalRouteStore? routeStore,
  String reason = 'background',
}) async {
  final deleting = runStore.pendingRemoteDeletesForUser(api.userId);
  final ids = runStore.pendingEditIds
      .where((id) => !deleting.contains(id))
      .toList();
  if (ids.isEmpty) return true;
  debugPrint('Sync: pushing ${ids.length} pending run edits ($reason)');
  var settled = true;
  for (final id in ids) {
    if (await pushPendingRunEdit(api, runStore, id, routeStore: routeStore)) {
      continue;
    }
    // A link waiting on its route is not a failure of its own: what keeps the
    // route here says whether to try again soon.
    final left = runStore.pendingEdit(id)?.fields ?? const {};
    final route = (await runStore.runById(id))?.routeId;
    if (left.length == 1 &&
        left.contains(RunEditField.routeId) &&
        route != null &&
        (routeStore?.awaitsPush(route) ?? false)) {
      continue;
    }
    settled = false;
  }
  return settled;
}

Set<String> _moving(LocalRouteStore routes) =>
    {for (final move in routes.openMoves) move.to};

/// Push [runId]'s pending field edit as a compare-and-swap on the server
/// `updated_at` it was made on, so no device clock decides which edit wins
/// (decisions § 2147). A swap that finds the row moved reads it again,
/// re-bases the edit onto it — the server's changes to other fields kept,
/// this edit's fields laid on top, since it is the later arrival — and tries
/// once more. A row the server no longer has is parked with its edit, and the
/// runner says whether to keep it
/// ([LocalRunStore.parkDeletedElsewhere], decisions § 3160).
///
/// A link to a route the server does not have yet waits on its own while
/// [routeStore] still has to push that route: the edit's other fields go up
/// without it. It is dropped once the route can no longer land.
///
/// Returns `true` when nothing is left pending for the run. Never throws: a
/// failure leaves the edit pending for the next sync (layered resilience).
Future<bool> pushPendingRunEdit(
  ApiClient api,
  LocalRunStore runStore,
  String runId, {
  LocalRouteStore? routeStore,
}) =>
    _pushRunEdit(api, runStore, runStore.currentRunId(runId), routeStore,
        holdLink: false);

Future<bool> _pushRunEdit(
  ApiClient api,
  LocalRunStore runStore,
  String runId,
  LocalRouteStore? routeStore, {
  required bool holdLink,
}) async {
  final initial = runStore.pendingEdit(runId);
  if (initial == null) return true;
  const link = {RunEditField.routeId};
  try {
    var reread = initial.baseUpdatedAt == null;
    for (var attempt = 0; attempt < 2; attempt++) {
      final local = await runStore.runById(runId);
      if (local == null ||
          filterRunsForCurrentUser([local], api.userId).isEmpty) {
        return true;
      }
      if (reread) {
        final rows = await api.getRunsByIds([runId]);
        if (rows.isEmpty) {
          await runStore.parkDeletedElsewhere(runId);
          return true;
        }
        await runStore.rebasePendingEdit(rows.first);
      }
      final edit = runStore.pendingEdit(runId);
      if (edit == null) return true;
      final rebased = await runStore.runById(runId);
      if (rebased == null) return true;
      final routeId = rebased.routeId;
      if (routeId != null &&
          edit.fields.contains(RunEditField.routeId) &&
          (routeStore?.deletedUnsent(routeId) ?? false)) {
        await runStore.dropPendingRouteLink(runId);
        return await _pushRunEdit(api, runStore, runId, routeStore,
            holdLink: holdLink);
      }
      final waits = holdLink ||
          routeId != null &&
              ((routeStore?.awaitsPush(routeId) ?? false) ||
                  ApiClient.leavesOffRunRoute(routeId));
      final held = waits ? edit.fields.intersection(link) : const <String>{};
      final fields = edit.fields.difference(held);
      if (fields.isEmpty) return false;
      final landed = await api.updateRunFieldsIfUnchanged(
        rebased,
        fields: fields,
        baseUpdatedAt: edit.baseUpdatedAt,
      );
      if (landed != null) {
        await runStore.adoptPushedEdit(landed, edit, held: held);
        if (held.isNotEmpty) return false;
        if (runStore.pendingEdit(runId) == null) return true;
        // Edited again while the swap was in flight: the newer edit is
        // already re-based onto the row that came back.
        reread = false;
      } else {
        reread = true;
      }
    }
    debugPrint('Sync: edit to $runId still pending after a re-based retry');
    return false;
  } catch (e) {
    final edit = runStore.pendingEdit(runId);
    final routeId = (await runStore.runById(runId))?.routeId;
    if (!holdLink &&
        edit != null &&
        edit.fields.contains(RunEditField.routeId) &&
        ApiClient.isDeadRunRouteLink(e, routeId)) {
      // Without the route store nothing says whether the route can still
      // land, so the link waits for a sync cycle to decide.
      final canLand = routeStore?.awaitsPush(routeId!) ?? true;
      if (!canLand) await runStore.dropPendingRouteLink(runId);
      return _pushRunEdit(api, runStore, runId, routeStore, holdLink: canLand);
    }
    debugPrint('Sync: pushing the edit to $runId failed: $e');
    return false;
  }
}

/// Gives a run its route link back when [ApiClient] had to land it without one
/// because the route it followed is still waiting in [routeStore]. The link is
/// queued as an edit, which [pushPendingRunEdits] sends after the route.
class RouteLinkKeeper {
  RouteLinkKeeper(this.runStore, this.routeStore);

  final LocalRunStore runStore;
  final LocalRouteStore? routeStore;

  Future<void> _kept = Future<void>.value();

  /// Completes once every link dropped so far is queued. A cycle awaits it
  /// before it ends: the WorkManager isolate is torn down the moment its
  /// cycle returns, and a link not on disk by then is lost.
  Future<void> get kept => _kept;

  void listen() {
    ApiClient.onRunRouteLinkDropped = _onDropped;
    ApiClient.runRouteLinkWaits = _waits;
    WatchIngestQueue.routeCanLand = _canLand;
  }

  /// Routes a link was left off for. The route can land, or get a new id, while
  /// the run is being sent, so by then it may no longer look unsent.
  final Set<String> _waited = {};

  /// A run saved before its route got a new id can still be on its way up
  /// naming the old one, which is another account's. One whose route was
  /// deleted unsent goes without the link for good.
  bool _waits(String routeId) {
    final routes = routeStore;
    if (routes == null) return false;
    try {
      if (routes.deletedUnsent(routeId)) return true;
      if (!routes.holdsUnsent(routeId) &&
          routes.currentRouteId(routeId) == routeId) {
        return false;
      }
    } catch (e) {
      debugPrint('Sync: could not tell whether route $routeId waits: $e');
    }
    _waited.add(routeId);
    return true;
  }

  void stop() {
    if (ApiClient.onRunRouteLinkDropped == _onDropped) {
      ApiClient.onRunRouteLinkDropped = null;
      ApiClient.runRouteLinkWaits = null;
      WatchIngestQueue.routeCanLand = null;
    }
  }

  Future<bool> _canLand(String routeId) async {
    final routes = routeStore;
    if (routes == null) return true;
    if (routes.deletedUnsent(routeId)) return false;
    return routes.holdsUnsent(routeId) ||
        await routes.requeueUnlessOnServer(routeId);
  }

  void _onDropped(String runId, String routeId) {
    WatchIngestQueue.noteRouteLeftOff(runId, routeId);
    final before = _kept;
    _kept = () async {
      await before;
      await _keep(runId, routeId);
    }();
  }

  Future<void> _keep(String runId, String routeId) async {
    try {
      final routes = routeStore;
      if (routes == null) return;
      if (routes.deletedUnsent(routeId)) return;
      if (!_waited.contains(routeId) &&
          !await routes.requeueUnlessOnServer(routeId)) {
        return;
      }
      await runStore.queueRouteLink(runId);
    } catch (e) {
      debugPrint('Sync: could not queue the route link of $runId: $e');
    }
  }
}

/// Longest one route push may take. Runs go up after the routes, so a stalled
/// connection must not hold them.
const Duration kRoutePushTimeout = Duration(seconds: 30);

/// Push edits to routes the server already holds, each as an update of only
/// the columns it changed. An edit to a route the caller no longer has there
/// is dropped: there is nothing to apply it to. Returns `true` iff nothing
/// was left pending by a failure.
Future<bool> pushPendingRouteEdits(
  ApiClient api,
  LocalRouteStore routeStore, {
  String reason = 'background',
}) async {
  final userId = api.userId;
  final deleting = routeStore.pendingRemoteDeletesForUser(userId);
  var settled = true;
  for (final edit in routeStore.pendingEdits) {
    final id = edit.route.id;
    if (deleting.contains(id)) continue;
    try {
      final landed = await api
          .updateRouteFields(edit.route, edit.fields)
          .timeout(kRoutePushTimeout);
      // Another account's session matches none of these rows, which says
      // nothing about them.
      if (api.userId != userId) return false;
      if (landed) {
        await routeStore.settleEdit(edit.route, edit.fields);
      } else {
        debugPrint('Sync: route $id is gone or not ours; dropping its edit');
        await routeStore.dropPendingEdit(id);
      }
    } catch (e) {
      debugPrint('Sync: route edit push failed for $id ($reason): $e');
      settled = false;
    }
  }
  return settled;
}

/// Give the server the course markers an imported file carried, once their
/// route is there. A route it refuses markers for (deleted since, or no longer
/// the caller's) lets them go: there is nothing to pin them to. Returns `true`
/// iff nothing was left pending by a failure.
Future<bool> pushPendingRouteMarkers(
  ApiClient api,
  LocalRouteStore routeStore, {
  String reason = 'background',
}) async {
  final userId = api.userId;
  final deleting = routeStore.pendingRemoteDeletesForUser(userId);
  var settled = true;
  for (final MapEntry(key: id, value: markers)
      in routeStore.pushableMarkers.entries) {
    if (deleting.contains(id)) continue;
    try {
      await api.addRouteMarkers(id, [
        for (final m in markers)
          (
            id: m.id,
            kind: m.kind,
            label: m.label,
            lat: m.lat,
            lng: m.lng,
            meta: m.meta,
          ),
      ]).timeout(kRoutePushTimeout);
      if (api.userId != userId) return false;
      await routeStore.settleMarkers(id);
    } on PostgrestException catch (e) {
      debugPrint('Sync: markers of route $id refused ($reason): $e');
      if (api.userId == userId && const {'42501', '23503'}.contains(e.code)) {
        await routeStore.settleMarkers(id);
      } else {
        settled = false;
      }
    } catch (e) {
      debugPrint('Sync: marker push failed for route $id ($reason): $e');
      settled = false;
    }
  }
  return settled;
}

/// Push routes the user created offline (signed-out, network down,
/// Supabase init failed at app launch) to the cloud. Each route is
/// attempted independently so one bad row (e.g. RLS rejection on a
/// stale club_id) doesn't poison the rest of the queue. Successful
/// pushes are marked synced (and owner-tagged, §67); failures stay
/// unsynced for the next cycle. A route the server already has under this
/// account counts as pushed, with what the phone's copy changes left pending
/// as an edit ([LocalRouteStore.adoptServerRow]). A push
/// that times out ends the drain, so the runs behind it get their turn.
///
/// A route whose id another account holds can never land under it. [onIdTaken]
/// gives it one of [owner]'s own and returns the copy to send in its place
/// (decisions § 3435). Without it, or when it returns null, the route stays
/// here unsent, which is not an error. The WorkManager task passes none: the
/// app may be asleep with the old id in memory.
///
/// Returns `true` iff every route was drained without error.
///
/// Shared free function so the foreground [SyncService] and the
/// WorkManager `background_sync.dart#runBackgroundSyncCycle` drain
/// the same queue the same way and can't drift.
Future<bool> drainUnsyncedRoutes(
  ApiClient api,
  LocalRouteStore routeStore, {
  String reason = 'background',
  Future<Route?> Function(Route route, String owner)? onIdTaken,
}) async {
  // A route queued for deletion is never pushed, even if it was never
  // synced — the routes counterpart of issue #675's run-side guard.
  // Filtered here (inside the shared drain) rather than at each call
  // site so the foreground and background paths can't drift.
  await routeStore.cancelDeletesOfSavedAgain(api.userId);
  final pendingDeleteIds = routeStore.pendingRemoteDeletesForUser(api.userId);
  // One given a new id waits until all that named the old one has followed:
  // sent before that, a stop would leave runs naming another account's route.
  final moving = _moving(routeStore);
  final unsyncedRoutes = routeStore.unsyncedRoutes
      .where((r) => !pendingDeleteIds.contains(r.id) && !moving.contains(r.id))
      .toList();
  if (unsyncedRoutes.isEmpty) return true;
  debugPrint(
    'Sync: pushing ${unsyncedRoutes.length} unsynced routes ($reason)',
  );
  var ok = 0;
  var failed = 0;
  final pushed = <Route>[];
  final succeededIds = <String>[];
  final userId = api.userId;
  final queue = [...unsyncedRoutes];
  final own = <String>{};
  for (var i = 0; i < queue.length; i++) {
    final route = queue[i];
    // The insert is made as whoever is signed in when it is sent.
    if (api.userId != userId) {
      failed++;
      break;
    }
    // Deleted while the ones before it were sent, or while its runs followed.
    if (!routeStore.holdsUnsent(route.id) ||
        routeStore.pendingRemoteDeletesForUser(userId).contains(route.id)) {
      continue;
    }
    try {
      final sent = routeStore.copyToPush(route);
      await api.saveRoute(sent).timeout(kRoutePushTimeout);
      if (!identical(sent, route)) await routeStore.keepPrivateCopy(route.id);
      pushed.add(sent);
      succeededIds.add(route.id);
      ok++;
    } on RouteAlreadySavedException {
      if (await _adoptServerRoute(api, routeStore, route.id, userId)) {
        succeededIds.add(route.id);
        ok++;
      } else {
        failed++;
      }
    } on RouteIdTakenException {
      // Another account's row has this id, so trying again cannot help and
      // must not hold back the runs behind it.
      debugPrint('Sync: route ${route.id} is another account\'s');
      if (onIdTaken == null ||
          userId == null ||
          api.userId != userId ||
          own.contains(route.id)) {
        continue;
      }
      try {
        final copy = await onIdTaken(route, userId);
        if (copy == null) continue;
        own.add(copy.id);
        queue.insert(i + 1, copy);
      } catch (e) {
        debugPrint('Sync: route ${route.id} was given no new id: $e');
        failed++;
      }
    } on TimeoutException {
      debugPrint('Sync: route push timed out for ${route.id}');
      failed++;
      break;
    } catch (e) {
      debugPrint('Sync: route push failed for ${route.id}: $e');
      failed++;
    }
  }
  if (succeededIds.isNotEmpty) {
    await routeStore.markRoutesPushed(pushed, userId);
    // Adoption stamp (§67 semantics, issue #229): an untagged
    // (signed-out-built) route that just landed in this account now
    // belongs to it — tag it so it stops rendering for other accounts.
    if (userId != null && userId.isNotEmpty) {
      await routeStore.tagRoutesOwner(succeededIds, userId);
    }
  }
  debugPrint('Sync: drained $ok / ${unsyncedRoutes.length} unsynced routes');
  return failed == 0;
}

/// Settle a route the server already has under this account against its row
/// there. False, leaving the route queued, when that row could not be read.
Future<bool> _adoptServerRoute(
  ApiClient api,
  LocalRouteStore routeStore,
  String routeId,
  String? userId,
) async {
  try {
    final held = await api.fetchRouteById(routeId).timeout(kRoutePushTimeout);
    final row = held.route;
    if (row == null || held.ownerId != userId || api.userId != userId) {
      return false;
    }
    await routeStore.adoptServerRow(row);
    return true;
  } catch (e) {
    debugPrint('Sync: could not read the saved row of route $routeId: $e');
    return false;
  }
}

/// Retry remote-side route deletes that failed on first attempt (e.g.
/// the user batch-deleted routes while offline). Each id is attempted
/// independently so one persistent failure doesn't poison the rest of
/// the queue. On success the local copy is also removed — the routes
/// screen kept it around precisely so the local list stayed consistent
/// with the cloud, and now that the cloud row is gone the local row
/// should follow. Mirrors [drainPendingDeletes] for runs.
///
/// Only deletes owned by the currently-signed-in user are attempted —
/// entries owned by a different user stay in the queue for their
/// rightful owner to drain on their next sync. Untagged entries
/// (legacy / queued-while-signed-out) adopt to the current user.
///
/// Returns `true` iff every pending id was drained without error.
///
/// Shared free function so the foreground [SyncService] and the
/// WorkManager `background_sync.dart#runBackgroundSyncCycle` drain
/// the same queue the same way and can't drift.
Future<bool> drainPendingRouteDeletes(
  ApiClient api,
  LocalRouteStore routeStore, {
  String reason = 'background',
}) async {
  final ids = routeStore.pendingRemoteDeletesForUser(api.userId).toList();
  if (ids.isEmpty) return true;
  debugPrint(
    'Sync: retrying ${ids.length} pending remote route deletes ($reason)',
  );
  var ok = 0;
  var failed = 0;
  final userId = api.userId;
  // The other account on this phone can hold a route of its own under the id.
  Future<void> deleteCopy(String id) async {
    final tag = routeStore.ownerTag(id);
    if (tag.isEmpty || tag == userId) await routeStore.delete(id);
  }

  for (final id in ids) {
    try {
      if (routeStore.deletesOwnRowOnly(id)) {
        // A synced copy here is then somebody else's, pulled since.
        final deleted = await api.deleteOwnRoute(id);
        if (deleted || !routeStore.isSynced(id)) await deleteCopy(id);
      } else {
        await api.deleteRoute(id);
        await deleteCopy(id);
      }
      await routeStore.clearPendingRemoteDelete(id);
      ok++;
    } on RouteDeleteRefusedException {
      // The server refuses this session's delete outright, so a retry can
      // never succeed: drop it from the queue and keep the local copy.
      debugPrint(
        'Sync: route delete refused for $id; dropping it from the queue',
      );
      await routeStore.clearPendingRemoteDelete(id);
      failed++;
    } catch (e) {
      debugPrint('Sync: retry route delete failed for $id: $e');
      failed++;
    }
  }
  debugPrint('Sync: drained $ok / ${ids.length} pending route deletes');
  return failed == 0;
}

/// Filter [runs] to those the currently-signed-in [userId] can push.
/// Used by both [SyncService._trySync] (foreground sync) and
/// `background_sync.dart#callbackDispatcher` (WorkManager periodic
/// sync) to avoid pushing User A's runs under User B's account on a
/// shared device.
///
/// A run is pushable when:
///
///  * `metadata.created_by_user_id` is **null** or absent — the run
///    was either saved before owner-tagging shipped (legacy) or
///    saved while signed-out. The first signed-in user adopts it.
///  * `metadata.created_by_user_id` **equals** [userId] — the run
///    belongs to this user, push it.
///
/// A run with a `created_by_user_id` that names a different user is
/// dropped from the push set — its rightful owner will see it on
/// the queue when they sign back in. See `docs/architecture/decisions.md § 67`.
///
/// Pure helper — no state, no I/O. Public so background_sync (which
/// runs in its own process and can't reach a SyncService instance)
/// can apply the same guard.
List<Run> filterRunsForCurrentUser(List<Run> runs, String? userId) {
  if (userId == null) return const [];
  return runs.where((r) {
    final owner = r.metadata?['created_by_user_id'];
    if (owner is! String || owner.isEmpty) return true;
    return owner == userId;
  }).toList();
}
