import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_erasure_markers.dart';
import 'active_plan_cache.dart';
import 'gym_compose_draft.dart';
import 'last_browse_fix.dart';
import 'local_route_store.dart';
import 'local_run_store.dart';
import 'map_view_memory.dart';
import 'offline_store_wipe.dart';
import 'offline_sync_store.dart';
import 'offline_tile_pack.dart';
import 'screens/roadbook_screen.dart' show forgetRoadbookPlans;
import 'settings_sync.dart';
import 'strava_import_service.dart';
import 'today_widget.dart';
import 'watch_ingest_queue.dart';
import 'watch_park_courses.dart';
import 'watch_sent_routes.dart';
import 'water_days.dart';

/// Removes a deleted account from this phone (decisions § 3177).
///
/// Sign-out keeps an account's runs and routes on the phone, hidden behind
/// their owner tag, for when it signs in again. A deleted account never does,
/// so what sign-out keeps has to go as well. Another account's data, and what
/// was recorded signed out and never reached the deleted account, stays.
///
/// The user id is taken before the deletion is asked for and passed in
/// everywhere: nobody is signed in by the end. Every step is on its own, so
/// one that fails stops no other; the marker then stays, and the next start
/// tries again.
class AccountErasure {
  AccountErasure({
    required this.markers,
    required this.api,
    required this.runStore,
    required this.routeStore,
    required this.watchQueue,
    required this.stravaImport,
    this.deviceWide = const {},
    this.settings = const {},
    Future<void> Function(String routeId)? deleteOfflineMap,
  }) : _deleteOfflineMap =
            deleteOfflineMap ?? OfflineTilePackStore.shared.deletePack;

  final AccountErasureMarkers markers;
  final ApiClient? api;
  final LocalRunStore runStore;
  final LocalRouteStore routeStore;
  final WatchIngestQueue watchQueue;
  final StravaImportService stravaImport;

  /// What sign-out empties whoever wrote it, by name. Run only while the
  /// deleted account is still the one signed in: later, what is there may be
  /// someone else's.
  final Map<String, Future<void> Function(String userId)> deviceWide;

  /// What the account left in the preferences and outside the app, by name.
  /// No file time says whose it is, so these also run when nobody is signed
  /// in: a kill after the sign-out would otherwise leave them. Not when the
  /// session had ended before the deletion was proven: the sign-out emptied
  /// them, and what is there now was put there since.
  final Map<String, Future<void> Function(String userId)> settings;

  final Future<void> Function(String routeId) _deleteOfflineMap;

  static const Duration _ownedRunsTimeout = Duration(seconds: 20);
  static const Duration _signOutTimeout = Duration(seconds: 10);
  static const Duration _ticketTimeout = Duration(seconds: 10);

  /// At launch, where the first screen waits for it.
  static const Duration _goneTimeout = Duration(seconds: 2);

  /// A deletion can still be running on the server this long after it was asked
  /// for, so until then "the account exists" does not settle it.
  static const Duration _deletionMayRun = Duration(minutes: 15);

  /// How long an unanswered ticket is asked about.
  static const Duration _ticketAskedFor = Duration(days: 90);

  /// Past this the access token that could prove a deletion has long expired.
  static const Duration _goneProvable = Duration(days: 1);

  final Map<String, Set<String>> _ownedRuns = {};

  /// Before the server is asked to delete [userId]: tag the runs here that
  /// carry no owner and that the account owns. A run pulled from the server is
  /// one, and afterwards nothing can say whose it was. Removes nothing, and a
  /// failure does not hold up the deletion.
  ///
  /// Also notes that the deletion was asked for, in case its answer is lost,
  /// with a ticket to ask about it later.
  Future<void> prepare(String userId) async {
    try {
      markers.writeUnconfirmed(userId);
    } catch (e) {
      debugPrint('Account erasure: request not noted: $e');
    }
    await Future.wait([_takeTicket(userId), _claimOwned(userId)]);
  }

  Future<void> _takeTicket(String userId) async {
    try {
      final ticket = await api!.deletionTicket().timeout(_ticketTimeout);
      markers.writeUnconfirmed(userId, ticket: ticket);
    } catch (e) {
      debugPrint('Account erasure: no ticket: ${safeErrorLabel(e)}');
    }
  }

  Future<void> _claimOwned(String userId) async {
    try {
      final owned = await api!.fetchOwnedRunIds().timeout(_ownedRunsTimeout);
      // Asked again after a lost answer, the server lists none.
      _ownedRuns[userId] = {...?_ownedRuns[userId], ...owned};
      await runStore.claimOwned(userId, owned);
    } catch (e) {
      debugPrint('Account erasure: owned runs not read: ${safeErrorLabel(e)}');
    }
  }

  /// The server has confirmed that [userId] is deleted: sign out and remove
  /// everything of the account's from this phone. Never throws. False when
  /// something is left for the next start.
  Future<bool> eraseConfirmed(String userId) async {
    try {
      markers.write(userId);
      markers.clearUnconfirmed(userId);
    } catch (e) {
      debugPrint('Account erasure: marker not written: $e');
    }
    return _erase(userId);
  }

  /// Finish what an earlier launch did not. Never throws.
  Future<void> resume() async {
    for (final userId in markers.pending) {
      await _erase(userId);
    }
    await settleUnconfirmed(timeout: _goneTimeout);
  }

  Future<void>? _settling;

  /// Ask about every deletion that was requested and never answered. Never
  /// throws. Erases only what the server says is gone.
  Future<void> settleUnconfirmed({
    Duration timeout = const Duration(seconds: 20),
  }) =>
      _settling ??= () async {
        try {
          for (final userId in markers.unconfirmed) {
            await _settleUnconfirmed(userId, timeout);
          }
        } finally {
          _settling = null;
        }
      }();

  /// Two things prove an account is gone: Auth accepting the account's own
  /// unexpired token and finding no user (§ 3186), and the server answering
  /// the ticket taken before the request (§ 3421). A session that expired, was
  /// revoked or was refused is neither, and erases nothing.
  Future<void> _settleUnconfirmed(String userId, Duration timeout) async {
    final api = this.api;
    if (api == null) return;
    try {
      final askedAt = markers.askedAt(userId);
      final age = DateTime.now().difference(askedAt);
      final ticket = markers.ticketFor(userId);
      if (ticket == null) {
        if (api.userId == userId &&
            age < _goneProvable &&
            await api.accountIsGone(userId).timeout(timeout)) {
          await eraseConfirmed(userId);
          return;
        }
        markers.clearUnconfirmed(userId);
        return;
      }
      final bool gone;
      try {
        gone = await api.accountIsGoneByTicket(userId, ticket).timeout(timeout);
      } catch (_) {
        if (age > _ticketAskedFor) markers.clearUnconfirmed(userId);
        rethrow;
      }
      if (gone) {
        if (api.userId != userId) markers.write(userId, endedBy: askedAt);
        await eraseConfirmed(userId);
      } else if (age > _deletionMayRun) {
        markers.clearUnconfirmed(userId);
      }
    } catch (e) {
      debugPrint('Account erasure: deletion not settled: ${safeErrorLabel(e)}');
    }
  }

  Future<bool> _erase(String userId) async {
    var complete = true;
    Future<void> step(String name, FutureOr<bool> Function() body) async {
      try {
        if (await body()) return;
        debugPrint('Account erasure: $name not finished');
      } catch (e) {
        debugPrint('Account erasure: $name failed: ${safeErrorLabel(e)}');
      }
      complete = false;
    }

    // Before the sign-out: an import still reading would save its next runs
    // with no owner.
    await step('strava import', () => stravaImport.eraseOwner(userId));
    final signedIn = api?.userId;
    final theirs = signedIn == userId;
    for (final MapEntry(key: name, value: body) in {
      if (theirs ||
          (api != null &&
              signedIn == null &&
              !markers.sessionHadEnded(userId)))
        ...settings,
      if (theirs) ...deviceWide,
    }.entries) {
      await step(name, () async {
        await body(userId);
        return true;
      });
    }
    await step('map positions', _eraseMapPositions);
    await step(
        'device-wide files',
        () => markers.sweepDeviceWide(markers.confirmedAt(userId)));
    await step('sign-out', () => _endSession(userId));
    await step('offline maps', () => _eraseRouteExtras(userId));
    await step('routes', () => routeStore.eraseOwner(userId));
    await step(
        'runs',
        () => runStore.eraseOwner(userId,
            alsoOwned: _ownedRuns[userId] ?? const {}));
    await step(
        'watch runs',
        () => watchQueue.eraseOwner(userId,
            confirmedAt: markers.confirmedAt(userId)));
    await step('preferences', () => eraseAccountPrefs(userId));
    if (!complete) return false;
    try {
      markers.clear(userId);
      _ownedRuns.remove(userId);
    } catch (e) {
      debugPrint('Account erasure: marker not cleared: $e');
      return false;
    }
    return true;
  }

  /// The session is dropped from the phone before the server hears of it, so
  /// a request that fails still leaves nobody signed in.
  Future<bool> _endSession(String userId) async {
    final api = this.api;
    // The client did not start, so a stored session cannot be ruled out.
    if (api == null) return false;
    if (api.userId != userId) return true;
    try {
      await api.signOut().timeout(_signOutTimeout);
    } catch (e) {
      debugPrint('Account erasure: sign-out: ${safeErrorLabel(e)}');
    }
    return api.userId != userId;
  }

  /// Whoever is signed in: losing where a map last stood costs them nothing,
  /// and it may still be the deleted account's home.
  Future<bool> _eraseMapPositions() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kLastBrowseFixKey);
    await prefs.remove(kExploreViewKey);
    return true;
  }

  /// What is kept beside a route rather than in its store. Before the routes:
  /// they are what says which.
  Future<bool> _eraseRouteExtras(String userId) async {
    final ids = routeStore.routeIdsOwnedBy(userId);
    await forgetRoadbookPlans(routeIds: ids);
    for (final id in ids) {
      await _deleteOfflineMap(id);
    }
    return true;
  }
}

AccountErasure? _active;

/// The one `main` built, for the screen that deletes an account.
AccountErasure? get activeAccountErasure => _active;

void registerActiveAccountErasure(AccountErasure? erasure) =>
    _active = erasure;

/// What the signed-out listener in `main.dart` empties, done here in order and
/// waited for. The rest is in [settingsErasureSteps].
Map<String, Future<void> Function(String userId)> deviceWideErasureSteps({
  required LocalRunStore runStore,
  required List<OfflineSyncStore> singletonStores,
}) =>
    {
      for (final store in singletonStores)
        store.debugLabel: (_) => store.clear(),
      'screen-owned stores': (_) => wipeScreenOwnedOfflineStores(),
      'gym form': (_) => GymComposeDraftStore.shared.clear(),
      'run in progress': (userId) =>
          wipeInProgressRecording(runStore, userId: userId),
    };

/// The settings half of what the signed-out listener empties.
Map<String, Future<void> Function(String userId)> settingsErasureSteps({
  required ApiClient? api,
  required SettingsSyncService? settingsSync,
}) =>
    {
      'settings': (userId) async =>
          settingsSync?.onSignedOut(priorUserId: userId),
      'water': (_) => WaterDays.of(api).clear(),
      'active plan': (_) => clearActivePlanCache(),
      'home-screen widget': (_) => TodayWidgetBridge().clear(),
      'watch park courses': (_) => WatchParkCourses().clear(),
      'watch sent routes': (_) => WatchSentRoutes.clear(),
    };

/// Remove [userId] from the preferences: every key that names the account or
/// holds only its id, and from the shared keys the values and list entries
/// tagged `user_id` with it.
/// By rule rather than by a list of keys, so a key added later is covered.
Future<bool> eraseAccountPrefs(String userId) async {
  if (userId.isEmpty) return true;
  final prefs = await SharedPreferences.getInstance();
  final named = RegExp(
      '(^|[^0-9A-Za-z-])${RegExp.escape(userId)}(\$|[^0-9A-Za-z-])');
  for (final key in prefs.getKeys().toList()) {
    final value = prefs.get(key);
    if (named.hasMatch(key) || value == userId) {
      await prefs.remove(key);
      continue;
    }
    if (value is List) {
      if (!value.contains(userId)) continue;
      await prefs.setStringList(key, [
        for (final v in value)
          if (v is String && v != userId) v,
      ]);
    } else if (value is String && named.hasMatch(value)) {
      final Object? json;
      try {
        json = jsonDecode(value);
      } on FormatException {
        continue;
      }
      bool theirs(Object? v) => v is Map && v['user_id'] == userId;
      if (theirs(json)) {
        await prefs.remove(key);
      } else if (json is List && json.any(theirs)) {
        final kept = [
          for (final v in json)
            if (!theirs(v)) v,
        ];
        if (kept.isEmpty) {
          await prefs.remove(key);
        } else {
          await prefs.setString(key, jsonEncode(kept));
        }
      }
    }
  }
  return true;
}
