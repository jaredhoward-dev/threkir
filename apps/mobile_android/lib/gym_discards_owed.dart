import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' show isOpenGymSession;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'deleted_items.dart' show DeletePromise;
import 'offline_sync_store.dart' show SyncState, SyncStateWire, parseServerTimestamp;

/// One gym workout whose delete an account is still owed.
class GymDeleteOwed {
  /// An unfinished session thrown away while its account was not signed in.
  /// Only the version [asOf] is: a later one is not what the runner saw.
  const GymDeleteOwed.discard(DateTime this.asOf,
      {this.promise = DeletePromise.none})
      : open = true;

  /// A delete the runner made that a sign-out found unsent. It is carried out
  /// as it would have been, whatever the account's version is by then. [open]
  /// is whether it was of an unfinished session, which stays if it has been
  /// finished since.
  const GymDeleteOwed.delete(
      {required this.open, this.promise = DeletePromise.none})
      : asOf = null;

  final DateTime? asOf;
  final bool open;

  /// What the runner was told when they deleted it.
  final DeletePromise promise;

  Object toJson() => asOf != null && promise == DeletePromise.none
      ? _stamp
      : {
          if (asOf != null) 'as_of': _stamp else 'open': open,
          'promise': ?promise.wire,
        };

  String get _stamp => asOf!.toUtc().toIso8601String();

  /// A bare time is a discard, as an older app version wrote it.
  static GymDeleteOwed? fromJson(Object? json) {
    if (json is! Map) {
      final at = parseServerTimestamp(json);
      return at == null ? null : GymDeleteOwed.discard(at);
    }
    final promise = promiseFromWire(json['promise']);
    if (json['open'] case final bool open) {
      return GymDeleteOwed.delete(open: open, promise: promise);
    }
    final at = parseServerTimestamp(json['as_of']);
    return at == null ? null : GymDeleteOwed.discard(at, promise: promise);
  }

  /// One this version does not know is kept as the promise that deletes the
  /// least.
  static DeletePromise promiseFromWire(Object? wire) {
    final promise = DeletePromise.fromWire(wire);
    return wire != null && promise == DeletePromise.none
        ? DeletePromise.restorable
        : promise;
  }
}

/// How long a sign-out waits for [GymDiscardsOwed.rememberDeletes].
const Duration kGymDeletesNotedWithin = Duration(seconds: 3);

/// Gym deletes that an account has not been sent and that nothing else on the
/// phone remembers once it is signed out: a session discarded after the
/// sign-out (decisions § 3540) and a delete the sign-out found waiting
/// (§ 3684). Kept per account, as ids, times and flags only, until it is
/// back: `LocalGymStore.carryOutDiscards`. Never throws.
class GymDiscardsOwed {
  static const String keyPrefix = 'gym_discards_owed.';

  static String keyFor(String userId) => '$keyPrefix$userId';

  static final Set<String> _erasedOwners = {};

  /// [userId] has been deleted, so nothing is owed to it: a session left open
  /// over the deletion can still be discarded afterwards.
  static void refuseFor(String userId) => _erasedOwners.add(userId);

  static Future<Map<String, GymDeleteOwed>> load(String userId) async {
    try {
      return _read(await SharedPreferences.getInstance(), userId);
    } catch (e) {
      debugPrint('Gym discards owed not read: $e');
      return const {};
    }
  }

  static Future<void> add(String userId, String workoutId, DateTime asOf,
          {DeletePromise promise = DeletePromise.none}) =>
      _change(
          userId,
          (owed) =>
              owed[workoutId] = GymDeleteOwed.discard(asOf, promise: promise));

  static Future<void> forget(String userId, String workoutId) =>
      _change(userId, (owed) => owed.remove(workoutId));

  /// Remembers the deletes waiting in the gym folder [dir], which a sign-out
  /// is about to empty, for [owner]; with none known, for the account each
  /// workout names. From the files, because they are all there is when the app
  /// was closed before the sign-out was done, and because every open store's
  /// are among them. [writtenBy] leaves out a later one, which is somebody
  /// else's. [answered] are those the account has taken already, asked as the
  /// note is written: one can be taken while the files are read.
  static Future<void> rememberDeletes(
    Directory dir, {
    required String? owner,
    DateTime? writtenBy,
    Set<String> answered = const {},
  }) async {
    final found = <String, Map<String, ({GymDeleteOwed owed, DateTime? of})>>{};
    try {
      if (!dir.existsSync()) return;
      for (final file in dir.listSync().whereType<File>()) {
        if (!file.path.endsWith('.json')) continue;
        try {
          if (writtenBy != null &&
              file.lastModifiedSync().isAfter(writtenBy)) {
            continue;
          }
          final raw = await file.readAsString();
          if (!raw.contains(SyncState.pendingDelete.wire)) continue;
          final json = jsonDecode(raw);
          if (json is! Map ||
              json['sync_state'] != SyncState.pendingDelete.wire) {
            continue;
          }
          final row = json['row'] as Map;
          final id = row['id'] as String;
          final account = owner ?? row['user_id'];
          if (account is! String || account.isEmpty) continue;
          (found[account] ??= {})[id] = (
            owed: GymDeleteOwed.delete(
              open: isOpenGymSession(row['metadata']),
              promise: GymDeleteOwed.promiseFromWire(json['delete_promise']),
            ),
            of: parseServerTimestamp(row['last_modified_at']),
          );
        } catch (e) {
          debugPrint('Gym delete in ${file.path} not read: $e');
        }
      }
    } catch (e) {
      debugPrint('Gym deletes waiting not listed: $e');
    }
    for (final MapEntry(key: account, value: deletes) in found.entries) {
      await _change(account, (owed) {
        for (final MapEntry(key: id, value: waiting) in deletes.entries) {
          if (answered.contains(id)) continue;
          final was = owed[id];
          final asOf = was?.asOf;
          // Queued for a discard already owed, and not a delete the runner has
          // made since of a later version: still that discard, with what they
          // were told last.
          if (asOf != null && !(waiting.of?.isAfter(asOf) ?? false)) {
            if (waiting.owed.promise != DeletePromise.none) {
              owed[id] =
                  GymDeleteOwed.discard(asOf, promise: waiting.owed.promise);
            }
            continue;
          }
          owed[id] = GymDeleteOwed.delete(
            open: waiting.owed.open && (was?.open ?? true),
            promise: waiting.owed.promise,
          );
        }
      });
    }
  }

  static Future<void> _change(
    String userId,
    void Function(Map<String, GymDeleteOwed> owed) change,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_erasedOwners.contains(userId)) return;
      // No await between the read and the write, so two changes cannot cross.
      final owed = _read(prefs, userId);
      change(owed);
      if (owed.isEmpty) {
        if (!prefs.containsKey(keyFor(userId))) return;
        await prefs.remove(keyFor(userId));
      } else {
        await prefs.setString(
          keyFor(userId),
          jsonEncode({
            for (final MapEntry(:key, :value) in owed.entries)
              key: value.toJson(),
          }),
        );
      }
    } catch (e) {
      debugPrint('Gym discards owed not written: $e');
    }
  }

  static Map<String, GymDeleteOwed> _read(
      SharedPreferences prefs, String userId) {
    final raw = prefs.getString(keyFor(userId));
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      return {
        if (decoded is Map)
          for (final MapEntry(:key, :value) in decoded.entries)
            if (key is String) key: ?GymDeleteOwed.fromJson(value),
      };
    } on FormatException {
      return {};
    }
  }
}
