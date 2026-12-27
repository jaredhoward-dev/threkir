import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_erasure_markers.dart';
import 'gym_compose_draft.dart';
import 'last_browse_fix.dart';
import 'local_crossings_store.dart';
import 'local_run_store.dart';
import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'local_routine_store.dart';
import 'map_view_memory.dart';
import 'offline_sync_store.dart';
import 'orphaned_recording.dart';
import 'parkrun_barcode_cache.dart';
import 'push_token_debt.dart';
import 'race_controller.dart' show clearPendingRaceResults;
import 'screens/roadbook_screen.dart' show forgetRoadbookPlans;
import 'session_resume_store.dart';
import 'watch_sent_routes.dart';

/// Fresh instances of every SCREEN-OWNED [OfflineSyncStore] type, for the
/// sign-out wipe. These stores are constructed per-screen rather than
/// injected from main, so the auth listener has no live instance to
/// clear — but all instances of a type share one on-disk directory, so a
/// throwaway instance can wipe it. The app-singleton stores (gear, gym,
/// food) are cleared directly in main.dart; a new OfflineSyncStore
/// subclass must land in one list or the other, enforced by the
/// offline-store guard in architecture_guards_test.dart.
List<OfflineSyncStore> buildScreenOwnedOfflineStores() => [
      LocalRoutineStore(),
      LocalMealTemplateStore(),
      LocalRecipeStore(),
      LocalCrossingsStore(),
    ];

/// Init-then-clear each store, isolating per-store failures so one
/// undeletable directory can't strand the rest (the crossings store can
/// carry bibs + WEIGH_IN_GATE medical fields — it must not survive a
/// failure in an unrelated store's wipe). [dirFor] is a test seam
/// standing in for the app documents directory.
///
/// The unfinished gym form goes with them, through the instance the composer
/// writes with, so the wipe lands after a write already in flight.
Future<void> wipeScreenOwnedOfflineStores({
  Directory Function(String storeSubdir)? dirFor,
  GymComposeDraftStore? gymDrafts,
}) async {
  try {
    final drafts = gymDrafts ?? GymComposeDraftStore.shared;
    await drafts.init(
        overrideDirectory: dirFor?.call(GymComposeDraftStore.subdir));
    await drafts.clear();
  } catch (e) {
    debugPrint('Gym form wipe on signedOut failed: $e');
  }
  for (final store in buildScreenOwnedOfflineStores()) {
    try {
      await store.init(overrideDirectory: dirFor?.call(store.storeSubdir));
      await store.clear();
    } catch (e) {
      debugPrint('Offline store wipe on signedOut failed '
          '(${store.debugLabel}): $e');
    }
  }
}

/// Drop the crash-recovery snapshot of a run in progress.
///
/// The one artifact the per-row wipe above cannot reach, and the only file in
/// the run store that carries no owner tag. Recovery runs at COLD START,
/// after `currentUserIdProvider` is wired, and stamps whatever it finds with
/// whoever is signed in at that moment (§67). So a partial left behind by A —
/// app force-killed mid-run, A signs out, B signs in, next cold start — is
/// promoted into B's list as B's own run and pushed to B's account, GPS trace
/// and all. Sign-out is the boundary where nothing of the prior user may
/// survive, and this file was the exemption.
///
/// Clearing it costs at most the tail of a recording that was live at
/// sign-out: the run screen re-writes the snapshot on its next incremental
/// tick, and `_stop` saves from memory rather than from this file.
///
/// The in-memory hand-off of a run whose screen was torn down mid-run
/// ([orphanedRecording]) is the same snapshot by another route, and goes with
/// it.
Future<void> wipeInProgressRecording(LocalRunStore store) async {
  orphanedRecording.value = null;
  try {
    await store.clearInProgress();
  } catch (e) {
    debugPrint('In-progress recording wipe on signedOut failed: $e');
  }
}

/// What the Routes and Runs lists were last filtered and searched by. A
/// search is usually a street or a place near home.
const String kRoutesFiltersKey = 'routes_filters_v1';
const String kRunsFiltersKey = 'runs_filters_v1';

Future<void> wipeListFilters() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kRoutesFiltersKey);
    await prefs.remove(kRunsFiltersKey);
  } catch (e) {
    debugPrint('List filter wipe on signedOut failed: $e');
  }
}

/// Finish a sign-out the app was closed in (decisions § 3421). The stores
/// that carry no owner were swept by file time before they loaded
/// ([AccountErasureMarkers.sweepAtLaunch]); this empties what is in the
/// preferences and outside the app.
///
/// [settings] has no file time to go by, so it runs only while nobody is
/// signed in: with somebody, what is there may be theirs. Done once, whatever
/// fails, or a later start would empty the next account's.
Future<void> finishSignOut({
  required AccountErasureMarkers markers,
  required bool clientStarted,
  required String? signedIn,
  required Map<String, Future<void> Function(String userId)> settings,
}) async {
  final cut = markers.signOutUnfinished;
  // A client that failed to start looks the same as a sign-out.
  if (cut == null || !clientStarted) return;
  // The app may have been closed before the push bridge heard of it.
  await PushTokenDebt.owe();
  await wipeMapPositions();
  await wipeListFilters();
  if (cut.userId case final userId?) {
    await const SessionResumeStore().clear(userId);
  }
  if (signedIn == null) {
    await clearPendingRaceResults();
    await const ParkrunBarcodeCache().clear();
    await wipeRouteLeftovers();
    for (final MapEntry(key: name, value: body) in settings.entries) {
      try {
        await body(cut.userId ?? '');
      } catch (e) {
        debugPrint('Sign-out: $name not emptied: $e');
      }
    }
  }
  markers.clearSignOut();
}

/// Forget where the maps last stood: on a shared phone that is usually the
/// departing runner's home, and the next account's Explore would open on it.
Future<void> wipeMapPositions() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kLastBrowseFixKey);
    await prefs.remove(kExploreViewKey);
  } catch (e) {
    debugPrint('Map position wipe on signedOut failed: $e');
  }
}

/// Forget what was kept beside routes with no owner named: the ids a watch
/// run may be linked to, and the race plans (goal and start time). Each goes
/// on its own, so one failing leaves the other. The parameters are test seams.
///
/// The ids go first and nothing is awaited before them: the signed-out
/// listener has just re-pushed the routes still visible to the watch, and
/// that push records its ids when the watch side answers. A clear queued
/// behind the plans could land after it and unlink the routes on the wrist.
Future<void> wipeRouteLeftovers({
  Future<void> Function() watchSentRoutes = WatchSentRoutes.clear,
  Future<void> Function() roadbookPlans = forgetRoadbookPlans,
}) async {
  try {
    await watchSentRoutes();
  } catch (e) {
    debugPrint('Watch sent-route wipe on signedOut failed: $e');
  }
  try {
    await roadbookPlans();
  } catch (e) {
    debugPrint('Race plan wipe on signedOut failed: $e');
  }
}
