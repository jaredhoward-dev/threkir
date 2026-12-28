import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show Route;
import 'package:flutter/foundation.dart';

import 'backend_timeout.dart';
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

/// Who the server shows [routeId] under, or null when it shows no such route.
Future<String?> _routeHolder(ApiClient api, String routeId) async {
  final found = await api.fetchRouteById(routeId).timeout(kBackendLoadTimeout);
  return found.route == null ? null : found.ownerId;
}

/// Asked for [userId] before a delete of [route], which names another owner and
/// is only presumed sent. True when the server shows it under that owner, so the
/// delete can be sent like any other; false when it does not, and only the
/// copy here can go. Throws when the server gave no answer: neither is known.
Future<bool> confirmHeldByNamedOwner(
  ApiClient api,
  LocalRouteStore routes,
  Route route, {
  required String userId,
}) async {
  void sameSession() {
    if (api.userId != userId) throw StateError('the session changed');
  }

  sameSession();
  final holder = await _routeHolder(api, route.id);
  sameSession();
  if (holder == null || holder != route.userId) return false;
  await routes.confirmPresumed([route.id]);
  return true;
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
    final done = preferences.foreignRowCleanupDone(userId);
    // A list lost after the cleanup leaves routes to settle all the same.
    if (done && !(routeStore?.hasPresumedToSettle ?? false)) return true;
    if (!_attempted.add(userId)) return false;

    var ok = true;
    try {
      if (!done) await _reconcileRuns(api, userId);
    } catch (e) {
      ok = false;
      debugPrint('ForeignRowCleanup: run store reconcile failed: $e');
    }
    final routes = routeStore;
    if (routes != null) {
      try {
        await _reconcileRoutes(api, routes, userId, onlyPresumed: done);
      } catch (e) {
        ok = false;
        debugPrint('ForeignRowCleanup: route store reconcile failed: $e');
      }
    }
    if (!ok) return false;
    if (done) return true;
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
    String userId, {
    required bool onlyPresumed,
  }) async {
    // The caller's own route is not foreign however absent it is: a route an
    // older build called synced may exist only here. What its absence means is
    // `reconcileServerRoutes`' question.
    // Nor one only presumed sent, which this phone may hold the one copy of
    // (decisions § 3438): `_settlePresumed` looks at those. Nor one saved on
    // this phone, which may differ from the server's.
    bool sent(String id) =>
        routes.isSynced(id) &&
        !routes.syncedOnlyPresumed(id) &&
        !routes.savedHere(id) &&
        !routes.hasPendingEdit(id) &&
        routes.pendingMarkersFor(id).isEmpty;
    final others = {
      for (final r in routes.routes)
        if (r.userId.isNotEmpty && r.userId != userId) r.id,
    };
    if (others.isEmpty && !routes.hasPresumedToSettle) return;
    final synced = onlyPresumed ? <String>{} : others.where(sent).toSet();
    if (synced.isEmpty && !routes.hasPresumedToSettle) return;
    final owned = await api.fetchOwnedRouteIds();
    final saved = await api.fetchSavedRouteIds();
    _requireSameSession(api, userId);
    final foreign = foreignRowIds(
      userId: userId,
      syncedIds: synced,
      ownedIds: owned,
      keepIds: {...saved, ...routes.offlinePinnedIds},
    );
    Future<void> dropForeign(Set<String> ids) async {
      // Asked again: a route starred or pinned since the snapshot stays.
      final drop = {
        for (final id in ids)
          if (sent(id) && !routes.isOfflinePinned(id)) id,
      };
      if (drop.isEmpty) return;
      debugPrint('ForeignRowCleanup: dropping ${drop.length} foreign routes');
      await routes.deleteMany(drop);
    }

    await dropForeign(foreign);
    final theirs =
        await _settlePresumed(api, routes, userId, owned: owned, saved: saved);
    // Now known to be sent, they are judged as the others were: once this is
    // marked done, nothing looks at them again.
    if (!onlyPresumed) await dropForeign(theirs);
    final left = routes.presumedForeignIds.length;
    if (left > 0) throw StateError('$left routes may be unsent');
  }

  /// Find out what the routes only presumed sent are, and never delete one: this
  /// phone may hold the only copy. One the server has under the owner the copy
  /// names was sent. One built here and held for this account, which the server
  /// does not have like that, was not, or it would name them, so it is queued. A
  /// copy that came from the server is not: it can be another person's, pulled
  /// after they saved it on this phone. Of any other nothing is known: it stays,
  /// the runner is asked ([LocalRouteStore.unplacedRoutes]), and so is the
  /// server at the next launch. The same goes for one that names nobody.
  ///
  /// Returns the ones the server has under another owner, whom they name.
  Future<Set<String>> _settlePresumed(
    ApiClient api,
    LocalRouteStore routes,
    String userId, {
    required Set<String> owned,
    required Set<String> saved,
  }) async {
    // First, so a later read that fails cannot hide what is already known.
    await routes.confirmPresumed({
      ...routes.presumedForeignIds,
      for (final r in routes.presumedNobodys) r.id,
    }.intersection({...owned, ...saved}));
    final sent = <String>{};
    final theirs = <String>{};
    final unsent = <String>{};
    final unplaced = <String>{};
    for (final route in [
      ...routes.presumedForeign,
      ...routes.presumedNobodys,
    ]) {
      final id = route.id;
      final String? holder;
      try {
        holder = await _routeHolder(api, id);
      } on TimeoutException {
        debugPrint('ForeignRowCleanup: the route read stalled');
        break;
      } catch (e) {
        debugPrint('ForeignRowCleanup: a route read failed: $e');
        continue;
      }
      _requireSameSession(api, userId);
      if (holder != null && holder == route.userId) {
        sent.add(id);
        theirs.add(id);
      } else if (holder == userId) {
        sent.add(id);
      } else if (routes.savedHere(id) &&
          routes.ownerTag(id) == userId &&
          !LocalRouteStore.isServerCopy(route) &&
          !routes.isOfflinePinned(id)) {
        unsent.add(id);
      } else {
        unplaced.add(id);
      }
    }
    _requireSameSession(api, userId);
    await routes.confirmPresumed(sent);
    await routes.markNeverPushed(
        unsent.where(routes.syncedOnlyPresumed).toList());
    routes.noteUnplaced(userId, unplaced);
    return theirs;
  }

  static void _requireSameSession(ApiClient api, String userId) {
    if (api.userId != userId) {
      throw StateError('the session changed during the reconcile');
    }
  }
}
