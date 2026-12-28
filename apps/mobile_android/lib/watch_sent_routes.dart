import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The route ids this phone has put on the paired Apple Watch: the starred
/// list it offers the wrist's picker and each route armed from a route page.
///
/// A run recorded on the watch names the route it followed, and the phone
/// links the run to it (`runs.route_id`) only when the id is in this list.
/// The watch is not trusted to name a route: an id the phone never sent it,
/// or one that is not a uuid, is dropped and the run is saved without a link
/// (issue #1636). Park course arms are not recorded, since a course line is
/// not one of the runner's routes.
class WatchSentRoutes {
  @visibleForTesting
  static const String prefsKey = 'apple_watch_sent_route_ids_v1';

  /// Ids kept, newest first. The picker list holds twelve and one more can
  /// be armed, so this covers several changes of the list made while the
  /// watch, out of range, still offers an older one.
  @visibleForTesting
  static const int maxIds = 64;

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// `LocalRouteStore.currentRouteId`: the watch still has a route under the id
  /// it was sent with, and on the server that id can be another account's.
  static String Function(String routeId)? currentRouteId;

  static Future<void> _last = Future<void>.value();

  /// Runs [body] after every call made before it. [record] reads the list and
  /// then writes it, so a [clear] landing between the two would be undone;
  /// and a sign-out's [clear] must land before the re-push that follows it
  /// records what the watch now holds.
  static Future<T> _inOrder<T>(Future<T> Function() body) {
    final run = _last.then((_) => body());
    _last = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  static int _clears = 0;

  /// How many times the list has been cleared. A push takes it before it is
  /// sent, for [record] and for its own next step: the watch side can answer
  /// after a sign-out (decisions § 3540).
  static int get clears => _clears;

  /// Remembers [ids] as sent, unless the list was cleared after [since], the
  /// [clears] of when the push began: they are then the departed account's.
  /// Never throws: a failed write costs a later run its link, not the push
  /// that called this.
  static Future<void> record(Iterable<String> ids, {int? since}) =>
      _inOrder(() async {
        if (since != null && since != _clears) return;
        try {
          final prefs = await SharedPreferences.getInstance();
          final fresh = [
            for (final id in ids)
              if (_uuid.hasMatch(id)) id.toLowerCase(),
          ];
          if (fresh.isEmpty) return;
          final kept = <String>{...fresh, ...await _read(prefs)};
          await prefs.setString(
            prefsKey,
            jsonEncode(kept.take(maxIds).toList()),
          );
        } catch (e) {
          debugPrint('Watch sent-route ids not recorded: $e');
        }
      });

  /// The ids sent so far, empty when none or when the list cannot be read.
  /// An unreadable list is replaced by the next [record].
  static Future<Set<String>> load() => _inOrder(() async {
        try {
          return (await _read(await SharedPreferences.getInstance())).toSet();
        } catch (e) {
          debugPrint('Watch sent-route ids not read: $e');
          return const <String>{};
        }
      });

  /// Forgets every id, so a run the watch delivers under the next account is
  /// not linked to a route the departing one sent. Takes its place in line
  /// the moment it is called, and a push begun before then records nothing
  /// after it. Throws when the write fails: the wipe that calls it reports
  /// that.
  static Future<void> clear() {
    _clears++;
    return _inOrder(() async {
      await (await SharedPreferences.getInstance()).remove(prefsKey);
    });
  }

  static Future<List<String>> _read(SharedPreferences prefs) async {
    final raw = prefs.getString(prefsKey);
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded.whereType<String>().toList() : const [];
    } on FormatException {
      return const [];
    }
  }

  /// [raw] as a route id a watch run may be linked to, or null: a uuid that
  /// is in [sent], or the one that route has been given since.
  static String? accepted(Object? raw, Set<String> sent) {
    if (raw is! String || !_uuid.hasMatch(raw)) return null;
    final id = raw.toLowerCase();
    if (!sent.contains(id)) return null;
    return currentRouteId?.call(id) ?? id;
  }
}
