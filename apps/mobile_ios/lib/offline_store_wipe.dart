import 'dart:io';

import 'package:core_models/core_models.dart' show MetadataKeys;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_erasure_markers.dart';
import 'gym_compose_draft.dart';
import 'in_progress_recovery.dart'
    show keepPartialFor, keepSetAsideRecordings;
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

/// Put away what a sign-out finds of an unfinished recording: the checkpoint
/// of one the app was killed in, and the hand-off of one whose screen was torn
/// down ([orphanedRecording]). Each is saved as a finished run of the account
/// it was started under, so nobody else is offered it and that account has it
/// when they sign in again (decisions § 3476).
///
/// A checkpoint that names nobody goes to [departing], who would have been
/// asked to resume it; with [writtenBy], only if it is no newer. With neither
/// it is left as it is. So is that of a run being recorded now ([recording]):
/// it names its owner, and the recorder writes it again anyway.
///
/// Throws, with the checkpoint left, when it could not be saved.
Future<void> keepInProgressRecording(
  LocalRunStore store, {
  required String? departing,
  bool recording = false,
  DateTime? writtenBy,
}) async {
  final orphan = orphanedRecording.value;
  orphanedRecording.value = null;
  if (orphan != null) {
    final owner = recordingOwner(orphan) ?? departing;
    if (owner != null) await keepPartialFor(store, orphan, owner);
  }
  if (departing != null) {
    await keepSetAsideRecordings(store, departing: departing);
  }
  if (recording) return;
  final partial = await store.loadInProgress();
  if (partial == null) return;
  var owner = recordingOwner(partial);
  if (owner == null) {
    final savedAt = DateTime.tryParse(
        '${partial.metadata?[MetadataKeys.inProgressSavedAt]}');
    if (writtenBy == null || savedAt == null || !savedAt.isAfter(writtenBy)) {
      owner = departing;
    }
  }
  if (owner == null) return;
  await keepPartialFor(store, partial, owner);
  await store.clearInProgress();
}

/// Drop the crash-recovery snapshot of a run in progress, and the hand-off of
/// a torn-down run screen ([orphanedRecording]): the account they were started
/// under, [userId], has been deleted. Those that name nobody go with it, being
/// what that account would have been asked to resume; another account's stay.
/// A sign-out keeps them instead ([keepInProgressRecording]).
Future<void> wipeInProgressRecording(LocalRunStore store,
    {String? userId}) async {
  final orphan = orphanedRecording.value;
  final startedBy = orphan == null ? null : recordingOwner(orphan);
  if (startedBy == null || startedBy == userId) {
    orphanedRecording.value = null;
  }
  try {
    await store.eraseCheckpointOf(userId ?? '', orNobodys: true);
  } catch (e) {
    debugPrint('In-progress recording wipe failed: $e');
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
  LocalRunStore? runStore,
}) async {
  final cut = markers.signOutUnfinished;
  // A client that failed to start looks the same as a sign-out.
  if (cut == null || !clientStarted) return;
  if (runStore != null) {
    try {
      await keepInProgressRecording(runStore,
          departing: cut.userId, writtenBy: cut.at);
    } catch (e) {
      debugPrint('Sign-out: the run in progress was not put away: $e');
    }
  }
  // The app may have been closed before the push bridge heard of it.
  await PushTokenDebt.owe();
  await wipeMapPositions();
  await wipeListFilters();
  if (cut.userId case final userId?) {
    await const SessionResumeStore().clear(userId);
  }
  if (signedIn == null) {
    await clearPendingRaceResults(departing: cut.userId);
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
/// An account's erasure calls it whoever is signed in: losing where a map last
/// stood costs them nothing. False when they could not be removed.
Future<bool> wipeMapPositions() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kLastBrowseFixKey);
    await prefs.remove(kExploreViewKey);
    return true;
  } catch (e) {
    debugPrint('Map position wipe failed: $e');
    return false;
  }
}

/// Forget what was kept beside routes with no owner named: the ids a watch
/// run may be linked to, and the race plans (goal and start time). Each goes
/// on its own, so one failing leaves the other. The parameters are test seams.
///
/// The ids go first and nothing is awaited before them: the signed-out
/// listener calls this and then re-pushes the routes still visible to the
/// watch, whose ids must be recorded behind the clear. A push from before it
/// records nothing (decisions § 3540).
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
