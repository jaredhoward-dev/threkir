import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:workmanager/workmanager.dart';

import 'account_erasure_markers.dart';
import 'backend_timeout.dart';
import 'firebase_push_messaging.dart' show FirebasePushMessaging, initFirebaseForPush;
import 'foreign_row_cleanup.dart';
import 'import_queue_drain.dart';
import 'local_route_store.dart';
import 'local_run_store.dart';
import 'preferences.dart';
import 'push_token_debt.dart';
import 'sent_maps_store.dart';
import 'server_route_reconcile.dart';
import 'sync_service.dart'
    show
        RouteLinkKeeper,
        drainPendingDeletes,
        drainPendingRouteDeletes,
        drainUnsyncedRoutes,
        filterRunsForCurrentUser,
        pushPendingRouteEdits,
        pushPendingRouteMarkers,
        pushPendingRunEdits;
import 'water_days.dart' show sendWaitingWater;

const backgroundSyncTaskName = 'com.threkir.backgroundSync';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      // Before the session is looked at: it is owed by one that has ended.
      if (await PushTokenDebt.owed(fromDisk: true)) {
        await initFirebaseForPush();
        await PushTokenDebt.settleInBackground(
            FirebasePushMessaging().deleteToken);
      }
      await dotenv.load(fileName: '.env.development');

      final supabaseUrl = dotenv.env['SUPABASE_URL'];
      final anonKey = dotenv.env['SUPABASE_ANON_KEY'];
      if (supabaseUrl == null ||
          supabaseUrl.isEmpty ||
          anonKey == null ||
          anonKey.isEmpty) {
        return true;
      }

      // The app is erasing a deleted account's data, or was killed doing so
      // and finishes at its next start. Nothing here may be read until then.
      final erasures = await AccountErasureMarkers.open();
      if (erasures.any) return true;

      await ApiClient.initialize(url: supabaseUrl, anonKey: anonKey);
      ApiClient.sentMaps = const SentMapsStore();
      final api = ApiClient();
      if (api.userId == null) return true;

      final store = LocalRunStore();
      await store.init();
      final routeStore = LocalRouteStore();
      await routeStore.init();
      final prefs = Preferences();
      await prefs.init();
      await runBackgroundSyncCycle(
        api,
        store,
        routeStore,
        foreignRowCleanup: ForeignRowCleanup(
          preferences: prefs,
          runStore: store,
          routeStore: routeStore,
        ),
        stopped: () => erasures.any,
      );
    } catch (e) {
      debugPrint('Background sync error: $e');
    }
    return true;
  });
}

/// Drain the local queues to the cloud from the WorkManager callback:
/// unsynced routes and route edits, unsynced runs and run edits, and the
/// pending deletes of both — the same queues, in the same order, that the
/// foreground [SyncService] drains every cycle. Extracted from [callbackDispatcher]
/// so it can be unit-tested without the WorkManager + dotenv + Supabase
/// bootstrap.
///
/// The delete + route drains reuse the shared [drainPendingDeletes] /
/// [drainUnsyncedRoutes] / [drainPendingRouteDeletes] free functions so
/// the background path can't drift from the foreground one. Each queue
/// is wrapped in its own try/catch (layered resilience) so a failure
/// draining one queue doesn't abort the others.
///
/// **Always** routes the run queue through [filterRunsForCurrentUser]
/// so the background path honours the same owner-tag guard the
/// foreground [SyncService] does. Without this, on a shared device,
/// User A's unsynced runs would get pushed under User B's account the
/// next time WorkManager fires while B is signed in — every row would
/// land under the wrong user and RLS would silently accept them (the
/// row embeds the caller's `user_id`, not the run's tagged owner).
///
/// [foreignRowCleanup] runs first, as it does at the head of a foreground
/// cycle: until it has, a club route or athlete run an older build stored as
/// owned is pushed here and refused on every wake (decisions § 1938).
///
/// [stopped] is asked before each step: true ends the cycle, because the app
/// has started erasing a deleted account from this phone (decisions § 3177).
Future<void> runBackgroundSyncCycle(
  ApiClient api,
  LocalRunStore store,
  LocalRouteStore routeStore, {
  ForeignRowCleanup? foreignRowCleanup,
  bool Function()? stopped,
}) async {
  bool stop() => stopped?.call() ?? false;
  if (stop()) return;
  if (foreignRowCleanup != null) {
    try {
      await foreignRowCleanup.runOnce(api);
    } catch (e) {
      debugPrint('Background sync foreign-row reconcile failed: $e');
    }
  }
  if (stop()) return;
  try {
    await reconcileServerRoutes(api, routeStore).timeout(kBackendLoadTimeout);
  } catch (e) {
    debugPrint('Background sync route reconcile failed: $e');
  }
  if (stop()) return;
  // Routes before runs: a run's route link is a foreign key.
  final routeLinks = RouteLinkKeeper(store, routeStore)..listen();
  try {
    await drainUnsyncedRoutes(api, routeStore);
  } catch (e) {
    debugPrint('Background sync route drain failed: $e');
  }
  if (stop()) return;
  try {
    await pushPendingRouteEdits(api, routeStore);
  } catch (e) {
    debugPrint('Background sync route edit push failed: $e');
  }
  if (stop()) return;
  try {
    await pushPendingRouteMarkers(api, routeStore);
  } catch (e) {
    debugPrint('Background sync route marker push failed: $e');
  }
  await store.syncDeletes();
  await takeUpImports(api, store);
  final allUnsynced = store.pushableRuns;
  final unsyncedForOwner = filterRunsForCurrentUser(allUnsynced, api.userId);
  final skippedForeignOwner = allUnsynced.length - unsyncedForOwner.length;
  if (skippedForeignOwner > 0) {
    debugPrint(
      'Background sync: skipping $skippedForeignOwner runs owned by a '
      'different user (signed in as ${api.userId})',
    );
  }
  // Never push a run that's queued for deletion, even if it was never
  // synced — otherwise the push recreates the row the user just asked
  // to delete before the drain below removes it. See issue #675.
  final pendingDeleteIds = store.pendingRemoteDeletesForUser(api.userId);
  final unsynced = unsyncedForOwner
      .where((r) => !pendingDeleteIds.contains(r.id))
      .toList();
  if (stop()) return;
  final userId = api.userId;
  if (unsynced.isNotEmpty && userId != null) {
    try {
      final outcome = await api.saveRunsBatch(unsynced);
      // Park before marking: a run left in neither set drains again next cycle,
      // which is the right default, but a blocked one re-sends bytes the bucket
      // has already refused (decisions § 1070).
      if (outcome.blocked.isNotEmpty) await store.markBlocked(outcome.blocked);
      await store.noteRefused(outcome.refused, sent: unsynced);
      final stored = outcome.alreadyStored;
      await store.yieldToStored(stored,
          owner: userId,
          holdsMore: outcome.holdsMore,
          addsHeartRate: outcome.addsHeartRate,
          inTrash: outcome.inTrash,
          readStored: api.getRunsByIds);
      store.noteLeftOut(unsynced, outcome.inTrash, owner: userId);
      final failed = outcome.failedIds;
      final landed = [
        for (final r in unsynced)
          if (!failed.contains(r.id) && !stored.containsKey(r.id)) r,
      ];
      await store.markManySynced(landed);
      debugPrint(
        'Background sync: pushed ${landed.length} '
        '(${outcome.retryable.length} deferred, '
        '${outcome.blocked.length} parked)',
      );
    } catch (e) {
      debugPrint('Background sync batch failed: $e');
    }
  }
  await routeLinks.kept;
  if (stop()) return;
  try {
    await pushPendingRunEdits(api, store, routeStore: routeStore);
  } catch (e) {
    debugPrint('Background sync edit push failed: $e');
  }
  if (stop()) return;
  try {
    await drainPendingDeletes(api, store);
  } catch (e) {
    debugPrint('Background sync delete drain failed: $e');
  }
  if (stop()) return;
  try {
    await sendWaitingWater(api);
  } catch (e) {
    debugPrint('Background sync water send failed: $e');
  }
  if (stop()) return;
  // After the runner's own runs. Android ends the task at ten minutes; the
  // next wake carries on with what is left.
  if (store.queuedImportCount > 0 || store.hasImportedHeartRate) {
    final until = DateTime.now().add(const Duration(minutes: 7));
    try {
      await drainImportQueue(api, store,
          takeUp: false,
          stop: () => stop() || DateTime.now().isAfter(until));
    } catch (e) {
      debugPrint('Background sync import queue drain failed: $e');
    }
  }
  if (stop()) return;
  try {
    await drainPendingRouteDeletes(api, routeStore);
  } catch (e) {
    debugPrint('Background sync route delete drain failed: $e');
  }
}

/// Arm the background drain. Neither platform promises the task ever runs —
/// the foreground [SyncService] stays the primary drain and this is purely
/// opportunistic.
///
/// iOS and Android take different task types because iOS gates each type on
/// a matching `UIBackgroundModes` entry. A BGAppRefreshTask (what
/// `registerPeriodicTask` submits on iOS) needs the `fetch` capability and
/// gets ~30 s; draining a weekend of unsynced runs means uploading several
/// gzipped GPS tracks, which overruns that and ignores the network
/// constraint BGAppRefreshTaskRequest has no field for. A BGProcessingTask
/// gets minutes, honours [Constraints.networkType] via
/// `requiresNetworkConnectivity`, and runs while the device is idle — which
/// is what a fully deferrable queue drain wants. It is also the capability
/// the app already declares, so this needs no extra `UIBackgroundModes`
/// entry. iOS delivers it at most once per submission, so it is re-armed on
/// each launch; Android's periodic job re-fires on its own.
void registerBackgroundSync() {
  Workmanager().initialize(callbackDispatcher);
  final registered = Platform.isIOS
      ? Workmanager().registerProcessingTask(
          backgroundSyncTaskName,
          backgroundSyncTaskName,
          constraints: Constraints(networkType: NetworkType.connected),
        )
      : Workmanager().registerPeriodicTask(
          backgroundSyncTaskName,
          backgroundSyncTaskName,
          constraints: Constraints(networkType: NetworkType.connected),
          frequency: const Duration(hours: 1),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
  registered.catchError((Object e) {
    debugPrint('Background sync registration failed: $e');
  });
}
