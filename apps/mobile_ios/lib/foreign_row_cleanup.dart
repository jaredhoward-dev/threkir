import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';

import 'local_route_store.dart';
import 'local_run_store.dart';
import 'preferences.dart';

/// Which of the caller's sent rows are someone else's and leave the device,
/// decided from what the server says the caller owns (decisions § 1938).
///
/// Before § 1937 mobile `getRoutes` / `getRuns` leaned on RLS alone, so a club
/// member's device stored other members' club routes and a coach's device
/// stored athletes' runs, both stamped with the active account's owner tag.
/// Nothing on the row tells them apart locally, so the server decides: a
/// synced row goes when [ownedIds] lacks it and [keepIds] (the caller's
/// bookmarks and offline pins) does too. It has reached the server, so if it
/// were the caller's the owned walk would hold it.
///
/// Only synced rows are asked about. Nothing unsent is ever deleted by a
/// cleanup, whoever the server says holds its id (§ 3415, § 3421).
///
/// A null [ownedIds] is a read that did not complete, and plans nothing: with
/// no owned set every row would read as foreign.
Set<String> foreignRowIds({
  required String userId,
  required Set<String> syncedIds,
  required Set<String>? ownedIds,
  Set<String> keepIds = const <String>{},
}) {
  if (userId.isEmpty || ownedIds == null) return const {};
  return syncedIds.difference(ownedIds).difference(keepIds);
}

/// Runs [foreignRowIds] against the device's run and route stores once per
/// signed-in account, then records that it did.
///
/// Only runs and routes with nothing left to send are looked at.
///
/// An auxiliary effect of the sync cycle: every failure is caught and logged
/// here, nothing is marked done until both stores reconciled, and a failed
/// attempt is retried on the next launch rather than on every sync trigger.
class ForeignRowCleanup {
  ForeignRowCleanup({
    required this.preferences,
    required this.runStore,
    this.routeStore,
  });

  final Preferences preferences;
  final LocalRunStore runStore;
  final LocalRouteStore? routeStore;

  final Set<String> _attempted = <String>{};

  /// True once the reconcile has completed for the signed-in account, now or
  /// on an earlier launch. Every reconcile and marker failure is caught here;
  /// only reading the marker from an uninitialised [preferences] throws.
  Future<bool> runOnce(ApiClient api) async {
    final userId = api.userId;
    if (userId == null || userId.isEmpty) return false;
    if (preferences.foreignRowCleanupDone(userId)) return true;
    if (!_attempted.add(userId)) return false;

    var ok = true;
    try {
      await _reconcileRuns(api, userId);
    } catch (e) {
      ok = false;
      debugPrint('ForeignRowCleanup: run store reconcile failed: $e');
    }
    final routes = routeStore;
    if (routes != null) {
      try {
        await _reconcileRoutes(api, routes, userId);
      } catch (e) {
        ok = false;
        debugPrint('ForeignRowCleanup: route store reconcile failed: $e');
      }
    }
    if (!ok) return false;
    try {
      await preferences.markForeignRowCleanupDone(userId);
    } catch (e) {
      debugPrint('ForeignRowCleanup: marker write failed: $e');
      return false;
    }
    return true;
  }

  // The sync state is snapshotted BEFORE the owned walk: a row synced by then
  // is on the server for the whole walk, so an owned one is in the set. A row
  // that syncs during the walk is not a candidate at all.
  //
  // A run or an edit still to be sent is not one either, whoever the server
  // says holds its id: an activity an older build imported has the same id in
  // every account, and a coach can read the athlete's row (decisions § 3415).
  // Nor is one whose heart rate waits here: this is the only copy of it.
  Future<void> _reconcileRuns(ApiClient api, String userId) async {
    var heartRate = runStore.waitingHeartRateIds;
    bool sent(String id) =>
        runStore.isSynced(id) &&
        runStore.pendingEdit(id) == null &&
        !heartRate.contains(id);
    final synced = {
      for (final s in runStore.summaries)
        if (sent(s.id)) s.id,
    };
    if (synced.isEmpty) return;
    final owned = await api.fetchOwnedRunIds();
    _requireSameSession(api, userId);
    final foreign =
        foreignRowIds(userId: userId, syncedIds: synced, ownedIds: owned);
    // Asked again: a row edited since the snapshot is unsent work.
    heartRate = runStore.waitingHeartRateIds;
    final drop = foreign.where(sent).toSet();
    if (drop.isEmpty) return;
    debugPrint('ForeignRowCleanup: dropping ${drop.length} foreign runs');
    await runStore.deleteMany(drop);
  }

  Future<void> _reconcileRoutes(
    ApiClient api,
    LocalRouteStore routes,
    String userId,
  ) async {
    // The caller's own route is not foreign however absent it is: a route an
    // older build called synced may exist only here. What its absence means is
    // `reconcileServerRoutes`' question.
    // Nor one only presumed sent, which this phone may hold the one copy of
    // (decisions § 3438).
    bool sent(String id) =>
        routes.isSynced(id) &&
        !routes.syncedOnlyPresumed(id) &&
        !routes.hasPendingEdit(id) &&
        routes.pendingMarkersFor(id).isEmpty;
    final others = {
      for (final r in routes.routes)
        if (r.userId.isNotEmpty && r.userId != userId) r.id,
    };
    if (others.isEmpty) return;
    if (!routes.syncedListRead) {
      throw StateError('which routes were sent could not be read');
    }
    final synced = others.where(sent).toSet();
    if (synced.isEmpty) return;
    final owned = await api.fetchOwnedRouteIds();
    final saved = await api.fetchSavedRouteIds();
    _requireSameSession(api, userId);
    final foreign = foreignRowIds(
      userId: userId,
      syncedIds: synced,
      ownedIds: owned,
      keepIds: {...saved, ...routes.offlinePinnedIds},
    );
    // Asked again: a route starred or pinned since the snapshot stays.
    final drop = {
      for (final id in foreign)
        if (sent(id) && !routes.isOfflinePinned(id)) id,
    };
    if (drop.isEmpty) return;
    debugPrint('ForeignRowCleanup: dropping ${drop.length} foreign routes');
    await routes.deleteMany(drop);
  }

  static void _requireSameSession(ApiClient api, String userId) {
    if (api.userId != userId) {
      throw StateError('the session changed during the reconcile');
    }
  }
}
