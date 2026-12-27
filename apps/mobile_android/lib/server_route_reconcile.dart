import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';

import 'local_route_store.dart';

/// What the server's list of the caller's routes says about the copies held
/// here.
@immutable
class ServerRoutePlan {
  const ServerRoutePlan({
    this.drop = const <String>{},
    this.push = const <String>{},
  });

  /// Deleted on the server: remove from the device.
  final Set<String> drop;

  /// Never reached the server, whatever an older build recorded: push.
  final Set<String> push;
}

/// Sort [held], the caller's own routes marked synced here, against
/// [ownedIds], everything the server says they own.
///
/// A route the server lacks was deleted elsewhere only if it is known to have
/// been there ([LocalRouteStore.isServerCopy]). Without that, the mark came
/// from an older build's "Save for offline", which called a route synced to
/// stop its upload, and the phone may hold the only copy: it is pushed. So is
/// one of [presumedIds], called synced because the list could not be read: a
/// route deleted elsewhere may come back that way, and an unsent one is not
/// lost (decisions § 3438).
/// [pinnedIds] are never dropped, because the runner asked to keep them here.
///
/// A null [ownedIds] is a read that did not finish, and plans nothing.
ServerRoutePlan planServerRoutes({
  required Iterable<Route> held,
  required Set<String>? ownedIds,
  Set<String> pinnedIds = const <String>{},
  Set<String> presumedIds = const <String>{},
}) {
  if (ownedIds == null) return const ServerRoutePlan();
  final drop = <String>{};
  final push = <String>{};
  for (final route in held) {
    if (ownedIds.contains(route.id)) continue;
    if (!LocalRouteStore.isServerCopy(route) ||
        presumedIds.contains(route.id)) {
      push.add(route.id);
    } else if (!pinnedIds.contains(route.id)) {
      drop.add(route.id);
    }
  }
  return ServerRoutePlan(drop: drop, push: push);
}

/// Learn which of the signed-in account's routes the server no longer has,
/// and drop them from [routes]. A deleted one then answers true to
/// [LocalRouteStore.wasDeleted].
///
/// Only a route this account saved, marked synced, with nothing waiting to be
/// pushed, is a candidate. They are listed before the read, so a route pushed
/// while it runs is not one, and checked again after it. Throws when the read
/// fails, having changed nothing.
Future<void> reconcileServerRoutes(
  ApiClient api,
  LocalRouteStore routes,
) async {
  final userId = api.userId;
  if (userId == null || userId.isEmpty) return;

  bool settled(Route r) =>
      routes.isSynced(r.id) &&
      !routes.hasPendingEdit(r.id) &&
      routes.pendingMarkersFor(r.id).isEmpty &&
      !routes.pendingRemoteDeleteIds.contains(r.id);
  bool mine(Route r) {
    final tag = routes.ownerTag(r.id);
    return r.userId == userId
        ? tag.isEmpty || tag == userId
        : r.userId.isEmpty && tag == userId;
  }

  final held = [
    for (final r in routes.routes)
      if (settled(r) && mine(r)) r,
  ];
  if (held.isEmpty) return;
  final owned = await api.fetchOwnedRouteIds();
  if (api.userId != userId) return;
  final now = [
    for (final r in held)
      if (settled(r)) r,
  ];
  final presumed = {
    for (final r in now)
      if (routes.syncedOnlyPresumed(r.id)) r.id,
  };
  final plan = planServerRoutes(
    held: now,
    ownedIds: owned,
    pinnedIds: routes.offlinePinnedIds,
    presumedIds: presumed,
  );
  final confirmed = presumed.intersection(owned);
  if (confirmed.isNotEmpty) await routes.confirmPresumed(confirmed);
  if (plan.drop.isNotEmpty) {
    debugPrint('Routes: ${plan.drop.length} deleted on the server');
    await routes.deleteMany(plan.drop);
  }
  if (plan.push.isNotEmpty) {
    debugPrint('Routes: ${plan.push.length} never reached the server, queued');
    await routes.markNeverPushed(plan.push);
  }
}
