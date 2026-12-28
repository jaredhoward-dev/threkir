import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_sync_store.dart' show parseServerTimestamp;

/// Unfinished gym sessions discarded while the account they are on was not
/// signed in, so the server could not be asked to delete them (decisions
/// § 3540). Kept per account, as ids and times only, until it is back:
/// `LocalGymStore.carryOutDiscards`. Never throws.
class GymDiscardsOwed {
  static const String keyPrefix = 'gym_discards_owed.';

  static String keyFor(String userId) => '$keyPrefix$userId';

  /// The sessions [userId] discarded, each with the version of the account's
  /// copy that was thrown away: a later one is not what the runner saw.
  static Future<Map<String, DateTime>> load(String userId) async {
    try {
      return _read(await SharedPreferences.getInstance(), userId);
    } catch (e) {
      debugPrint('Gym discards owed not read: $e');
      return const {};
    }
  }

  static Future<void> add(String userId, String workoutId, DateTime asOf) =>
      _change(userId, (owed) => owed[workoutId] = asOf);

  static Future<void> forget(String userId, String workoutId) =>
      _change(userId, (owed) => owed.remove(workoutId));

  static Future<void> _change(
    String userId,
    void Function(Map<String, DateTime> owed) change,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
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
              key: value.toUtc().toIso8601String(),
          }),
        );
      }
    } catch (e) {
      debugPrint('Gym discards owed not written: $e');
    }
  }

  static Map<String, DateTime> _read(SharedPreferences prefs, String userId) {
    final raw = prefs.getString(keyFor(userId));
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      return {
        if (decoded is Map)
          for (final MapEntry(:key, :value) in decoded.entries)
            if (key is String) key: ?parseServerTimestamp(value),
      };
    } on FormatException {
      return {};
    }
  }
}
