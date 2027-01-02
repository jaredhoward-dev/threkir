import 'dart:async';
import 'dart:convert';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'local_route_store.dart';
import 'route_simplify.dart' show simplifyToBudget;
import 'watch_route_visibility.dart';

/// Why the watch does not have the phone's current starred routes.
enum WearRoutesPushFault {
  /// The list is over [WearRoutesBridge.kMaxPushBytes] even with every line
  /// thinned to two points. Nothing was sent.
  tooLarge,

  /// The Wearable Data Layer refused the item.
  refused,
}

/// A `/saved_routes` payload fitted to the size one push may carry.
class WearRoutesPayload {
  const WearRoutesPayload({
    required this.routes,
    required this.json,
    required this.pointsPerRoute,
    required this.fits,
  });

  final List<Map<String, Object>> routes;

  /// [routes] as the text the channel sends.
  final String json;

  /// The most points any one route carries in [routes].
  final int pointsPerRoute;

  /// False when [json] is over the budget even at two points a route.
  final bool fits;
}

/// Pushes the user's starred routes to the paired Wear OS watch whenever
/// the local route store changes. Mirrors `WearAuthBridge` — same pattern,
/// different path. Without this, the watch picker is online-only at
/// run-start time: it fetches starred routes via Supabase every time the
/// pre-run screen opens, and a watch out of network range falls back to
/// whatever was cached the last time it had connectivity. With this bridge,
/// the phone forwards the freshly-starred set over the Wearable Data Layer
/// the moment the user stars on the phone — the watch's local cache is
/// always at most one phone-DataLayer hop behind.
///
/// Only **starred** routes are pushed — the same filter the watch picker
/// applies server-side (`is_starred=eq.true`). Offline-pinned routes that
/// aren't starred stay phone-only; pin gates "kept on this phone", star
/// gates "shown on the watch".
class WearRoutesBridge {
  /// One instance per process, for the reason `AppleWatchRouteBridge` is
  /// one: `main.dart` reaches `attach` from startup and from the sign-out
  /// nudge, and a second instance would add a second `LocalRouteStore`
  /// listener rather than replace the first, pushing every route edit to
  /// the watch twice for the life of the app.
  factory WearRoutesBridge() => _instance;

  WearRoutesBridge._();

  static final WearRoutesBridge _instance = WearRoutesBridge._();

  static const _channel = MethodChannel('run_app/wear_routes');

  /// The watch's own cap, not a second one. `LocalRouteStore.MAX_ROUTES`
  /// in `apps/watch_wear` bounds what the watch PERSISTS — its Preferences
  /// DataStore rewrites the whole backing file on every save, and its
  /// 1.4-inch picker cannot usefully scroll further — so anything this
  /// pushes beyond that number is dropped on arrival. It used to be 50
  /// against the watch's 30, which is not headroom: `RunViewModel` puts
  /// the whole push into the live picker while `save()` truncates, so the
  /// last 20 were visible until the watch app was next killed and then
  /// gone. Both files claimed the other's number and neither was reading
  /// it; `scripts/check_shared_constants.mjs` reads both now, so lifting
  /// the cap is one deliberate change on two rails (decisions.md § 787).
  ///
  /// Routes beyond the cap are left out of the push; `LocalRouteStore`
  /// still holds the full set on the phone.
  @visibleForTesting
  static const kMaxRoutesPerPush = 30;

  /// Bytes of `routes_json` one push may carry. The Wearable Data Layer
  /// refuses a DataItem over about 100 KB, and it refuses the whole item, so
  /// one imported route with thousands of points used to keep every starred
  /// route off the watch. Must match `WearRoutesBridge.MAX_ROUTES_JSON_BYTES`
  /// on the native side, which refuses a longer text before the put.
  @visibleForTesting
  static const kMaxPushBytes = 80000;

  /// Points a route carries when the list has room for it: the Apple Watch
  /// armed route's cap. A denser line is thinned to it whatever the size.
  @visibleForTesting
  static const kMaxPointsPerRoute = 512;

  /// Why the last push did not reach the Data Layer, null once one has.
  /// A screen that lists the routes on the watch reads this.
  final ValueNotifier<WearRoutesPushFault?> fault = ValueNotifier(null);

  /// How long the bridge waits after a [LocalRouteStore] notification
  /// before actually firing the push. Coalesces rapid bursts — when
  /// the user stars 10 routes in a row, this turns 10 individual
  /// pushes into 1. The diff cache catches identical re-payloads
  /// inside the window too.
  ///
  /// 250 ms is empirical: fast enough to feel real-time on the
  /// watch (a star tap → routes update in a quarter-second feels
  /// instant), slow enough to coalesce a tap storm or a bulk
  /// import landing routes one at a time.
  ///
  /// Set to zero for tests that need immediate-fire semantics.
  @visibleForTesting
  static Duration kPushDebounceWindow = const Duration(milliseconds: 250);

  LocalRouteStore? _store;
  VoidCallback? _listener;

  /// Pending debounced push. Cancelled on each new notification so
  /// the timer restarts; cancelled on [detach] so an in-flight push
  /// doesn't fire after the bridge stops.
  Timer? _pendingPush;

  /// Last encoded `routes_json` payload that the channel actually
  /// shipped. Used by the diff gate in [_push]: if the next
  /// computed payload matches byte-for-byte, the push is skipped.
  ///
  /// Why this matters: `LocalRouteStore.save()` fires for any
  /// route mutation — toggling `is_public`, adding a tag, editing
  /// description, etc. None of those change the watch-visible
  /// subset (starred id + name + distance + waypoints). Without
  /// the diff, every such edit shipped an identical-bytes push +
  /// woke the watch's DataClient listener for nothing. The cache
  /// turns those into local-only operations.
  ///
  /// Reset on [detach] so a re-attach pushes once for the new
  /// subscriber's benefit even if the subset is the same as
  /// before the detach.
  String? _lastPushedRoutesJson;

  /// The account the last push named. The same list under another account is a
  /// new push: the watch takes only the list of the account signed in on it.
  String? _lastPushedOwner;

  /// Subscribe to the local route store and push the starred subset on
  /// every change. Idempotent — a second `attach` (e.g. after a hot
  /// restart) replaces the prior subscription rather than leaking it.
  ///
  /// The first push fires IMMEDIATELY (no debounce) so a freshly
  /// attached watch picker sees the current state without a
  /// quarter-second delay. Subsequent pushes go through the
  /// debounce window — see [kPushDebounceWindow].
  void attach(LocalRouteStore store) {
    detach();
    _store = store;
    _listener = () => _scheduleDebouncedPush(store);
    store.addListener(_listener!);
    _push(store);
  }

  void detach() {
    final s = _store;
    final l = _listener;
    if (s != null && l != null) s.removeListener(l);
    _store = null;
    _listener = null;
    // Cancel any pending debounced push so the bridge stops firing
    // immediately. Without this, a detach + immediate re-attach
    // could double-push (the old debounce fires AFTER the new
    // attach's initial push lands).
    _pendingPush?.cancel();
    _pendingPush = null;
    // Drop the diff cache so a fresh `attach` always pushes once,
    // even when the new subscription's starred set happens to
    // match what the previous one shipped. The bridge has no idea
    // whether the watch's view is still in sync after the detach
    // (e.g., a process restart could've happened on either side).
    _lastPushedRoutesJson = null;
    _lastPushedOwner = null;
    fault.value = null;
  }

  /// Cancel any pending debounced push and schedule a fresh one
  /// [kPushDebounceWindow] from now. Each new notification restarts
  /// the timer, so rapid bursts (10 saves in 100 ms) coalesce into
  /// one push. When the window is `Duration.zero` (tests / future
  /// configuration), fires inline.
  void _scheduleDebouncedPush(LocalRouteStore store) {
    _pendingPush?.cancel();
    if (kPushDebounceWindow == Duration.zero) {
      // Test-only path — fires synchronously.
      _push(store);
      return;
    }
    _pendingPush = Timer(kPushDebounceWindow, () {
      _pendingPush = null;
      _push(store);
    });
  }

  Future<void> _push(LocalRouteStore store) async {
    final selected = pickRoutesForWatchPush(
      routesVisibleToWatch(store.routes, store.currentUserIdProvider),
      maxRoutes: kMaxRoutesPerPush,
    );
    final fitted = fitRoutesForWatch(selected);
    if (!fitted.fits) {
      _report(
        WearRoutesPushFault.tooLarge,
        StateError(
          'starred routes are ${utf8.encode(fitted.json).length} bytes at '
          'two points a route, over $kMaxPushBytes',
        ),
      );
      return;
    }
    final routesJson = fitted.json;
    final viewerId = store.currentUserIdProvider?.call();
    final owner = viewerId == null || viewerId.isEmpty ? null : viewerId;

    // Diff gate: skip when the payload is byte-equivalent to the
    // last one we shipped. `LocalRouteStore.save` notifies on
    // every route mutation; this drops the spurious wake-ups
    // (e.g. editing a route's description fires the listener but
    // doesn't change the starred subset). The watch's stale-push
    // gate would discard the redundant DataItem anyway, but
    // skipping at source saves the DataLayer hop + a watch CPU
    // wake. See [_lastPushedRoutesJson] for the lifecycle.
    if (routesJson == _lastPushedRoutesJson && owner == _lastPushedOwner) {
      return;
    }

    try {
      await _channel.invokeMethod<void>('push', {
        'routes_json': routesJson,
        // Stamped so the watch can decide whether a freshly-received
        // push is newer than its current cache without comparing the
        // payload byte-for-byte. Wearable DataLayer dedups identical
        // DataMaps server-side, but the timestamp lets the watch
        // ignore stale pushes that arrive out of order — see
        // `RoutesBridge.events` on the watch side.
        'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
        'user_id': ?owner,
      });
      // Only mark sent on success — a swallowed exception means the
      // channel never delivered the payload; the next save attempt
      // should fire again so the watch has a chance to catch up.
      _lastPushedRoutesJson = routesJson;
      _lastPushedOwner = owner;
      fault.value = null;
    } on PlatformException catch (e) {
      // The phone is unaffected; the watch keeps the list it had. A phone
      // without Google Play services lands here on every push, so only a
      // refusal over size, which is this code's to prevent, is reported.
      if (e.code == 'too_large') {
        _report(WearRoutesPushFault.tooLarge, e);
      } else {
        fault.value = WearRoutesPushFault.refused;
        debugPrint('Wear routes push refused: ${e.code} ${e.message}');
      }
    } on MissingPluginException {
      // Not running on Android, or the native plugin hasn't registered
      // yet. iOS doesn't yet have a paired Wear OS watch surface.
    }
  }

  /// Filter the local route set to the subset the watch picker
  /// surfaces — starred-only — and cap at [maxRoutes]. Power users
  /// with hundreds of starred routes would otherwise overflow the
  /// Wearable DataLayer's ~100 KB per-DataItem ceiling and the
  /// entire push would silently fail. The cap keeps the per-push
  /// payload bounded; routes beyond the cap stay on the phone and
  /// the watch sees the most-recent [maxRoutes].
  ///
  /// Ordering: `LocalRouteStore.routes` is newest-first by insertion
  /// (see `save()` / `saveBatch()` which both `insert(0, route)`),
  /// so taking the first [maxRoutes] starred entries keeps the most
  /// recently-touched routes on the watch — same intent as the
  /// watch picker's `order=updated_at.desc` server query.
  @visibleForTesting
  static List<Route> pickRoutesForWatchPush(
    List<Route> routes, {
    int maxRoutes = kMaxRoutesPerPush,
  }) {
    final starred = routes.where((r) => r.isStarred).toList(growable: false);
    if (starred.length <= maxRoutes) return starred;
    return starred.sublist(0, maxRoutes);
  }

  void _report(WearRoutesPushFault why, Object error) {
    fault.value = why;
    FlutterError.reportError(FlutterErrorDetails(
      exception: error,
      library: 'wear routes bridge',
      context: ErrorDescription('sending starred routes to the watch'),
      silent: true,
    ));
  }

  /// [routes] as a payload of at most [maxBytes]: every line is thinned to
  /// [kMaxPointsPerRoute] and, while the text is still too long, all of them
  /// to a smaller shared count, so a detailed route gives up detail instead
  /// of costing the watch the whole list. Routes under the count keep every
  /// point. Thinning keeps both ends and the sharpest corners
  /// ([simplifyToBudget]).
  @visibleForTesting
  static WearRoutesPayload fitRoutesForWatch(
    List<Route> routes, {
    int maxBytes = kMaxPushBytes,
  }) {
    var cap = kMaxPointsPerRoute;
    while (true) {
      final encoded = encodeRoutesForWatch(routes, maxPointsPerRoute: cap);
      final json = jsonEncode(encoded);
      final bytes = utf8.encode(json).length;
      if (bytes <= maxBytes || cap <= 2) {
        return WearRoutesPayload(
          routes: encoded,
          json: json,
          pointsPerRoute: cap,
          fits: bytes <= maxBytes,
        );
      }
      final scaled = (cap * maxBytes / bytes).floor();
      cap = scaled.clamp(2, cap - 1);
    }
  }

  /// Convert a list of [Route]s into the JSON payload shape the
  /// watch parser (`parseRoutesJson` in `RoutesBridge.kt`) reads.
  /// Schema: `[{id, name, distance_m, waypoints:[{lat, lng}]}]`.
  /// Kept narrow — the watch picker only needs enough to render a
  /// row and feed `RouteMath` during recording; everything else
  /// (elevation, surface, tags) stays on the phone.
  ///
  /// A line over [maxPointsPerRoute] is thinned to it. A route with a
  /// coordinate that is not a number is left out: `jsonEncode` refuses it,
  /// which would cost the watch every other route too.
  @visibleForTesting
  static List<Map<String, Object>> encodeRoutesForWatch(
    List<Route> routes, {
    int maxPointsPerRoute = kMaxPointsPerRoute,
  }) {
    return [
      for (final r in routes)
        if (r.distanceMetres.isFinite &&
            r.waypoints.every((w) => w.lat.isFinite && w.lng.isFinite))
          {
            'id': r.id,
            'name': r.name,
            'distance_m': r.distanceMetres,
            'waypoints': [
              for (final w in simplifyToBudget(
                r.waypoints,
                maxPoints: maxPointsPerRoute,
              ))
                {'lat': w.lat, 'lng': w.lng},
            ],
          },
    ];
  }
}
